/*
 * qubes-fstrim DISK PART [-n]  (Development disk discard, 2026-12-13; OpenBSD series 0036)
 *
 * Gives the free space of an unmounted (or read-only) FFS partition back to the Xen backend, so a thin-provisioned
 * Qubes volume shrinks in dom0 after files were deleted. OpenBSD's FFS issues no TRIM, so this walks the cylinder
 * groups' free-fragment maps offline and sends each free run as a SCSI WRITE SAME(16) with the UNMAP bit through
 * SCIOCCOMMAND on the raw disk; xbf (series 0036) turns that into a blkif discard when the backend offers
 * feature-discard. Run at boot after fsck and before mount (qubes-rw-setup does it for sd1a = /rw).
 *   qubes-fstrim sd1 a        trim the free space of /dev/sd1a
 *   qubes-fstrim sd1 a -n     only count it
 * Refuses a file system that is not clean or is mounted read-write. Free runs shorter than 64 KiB are left alone
 * (below the thin pool's chunk size they free nothing). Last line: "QUBES-FSTRIM ok <dev> runs=N bytes=B" or
 * "QUBES-FSTRIM FAIL <why>"; exit 0 / 1, and 2 when the disk refused the first discard (no 0036 or no backend support).
 */
#include <sys/param.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/disklabel.h>
#include <sys/dkio.h>
#include <sys/mount.h>
#include <sys/scsiio.h>
#include <sys/stat.h>
#include <ufs/ufs/dinode.h>
#include <ufs/ffs/fs.h>
#include <err.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MINRUN		(64 * 1024)		/* bytes */
#define MAXCMD		(1024ULL * 1024 * 1024)	/* bytes per WRITE SAME */

static int dfd, nflag;
static uint32_t secsize;

static void
fail(const char *why)
{
	printf("QUBES-FSTRIM FAIL %s\n", why);
	exit(1);
}

static int
unmap(uint64_t lba, uint32_t nsec)
{
	scsireq_t r;
	int i;

	memset(&r, 0, sizeof(r));
	r.cmd[0] = 0x93;		/* WRITE SAME(16) */
	r.cmd[1] = 0x08;		/* UNMAP */
	for (i = 0; i < 8; i++)
		r.cmd[2 + i] = (lba >> (56 - 8 * i)) & 0xff;
	for (i = 0; i < 4; i++)
		r.cmd[10 + i] = (nsec >> (24 - 8 * i)) & 0xff;
	r.cmdlen = 16;
	r.flags = SCCMD_WRITE;
	r.timeout = 60000;
	if (ioctl(dfd, SCIOCCOMMAND, &r) == -1)
		return (-1);
	return (r.retsts == SCCMD_OK ? 0 : -1);
}

int
main(int argc, char *argv[])
{
	static const int sbsearch[] = SBLOCKSEARCH;
	char path[64], why[128];
	struct disklabel dl;
	struct statfs *mt;
	struct fs *fs = NULL;
	struct cg *cgp;
	char *sbuf, *cbuf;
	uint64_t poff, runs = 0, bytes = 0, tot = 0;
	int pfd, i, n, c, pi, first = 1;

	if (argc < 3 || strlen(argv[2]) != 1 || argv[2][0] < 'a' || argv[2][0] > 'p')
		fail("usage: qubes-fstrim DISK PART [-n]");
	nflag = argc > 3 && strcmp(argv[3], "-n") == 0;
	pi = argv[2][0] - 'a';

	/* refuse a read-write mount of the partition */
	snprintf(path, sizeof(path), "/dev/%s%c", argv[1], argv[2][0]);
	n = getmntinfo(&mt, MNT_NOWAIT);
	for (i = 0; i < n; i++)
		if (strcmp(mt[i].f_mntfromname, path) == 0 && !(mt[i].f_flags & MNT_RDONLY))
			fail("mounted read-write");

	snprintf(path, sizeof(path), "/dev/r%sc", argv[1]);
	if ((dfd = open(path, nflag ? O_RDONLY : O_RDWR)) == -1)
		fail("open raw disk");
	if (ioctl(dfd, DIOCGDINFO, &dl) == -1)
		fail("DIOCGDINFO");
	if (pi >= dl.d_npartitions || DL_GETPSIZE(&dl.d_partitions[pi]) == 0)
		fail("no such partition");
	secsize = dl.d_secsize;
	poff = DL_GETPOFFSET(&dl.d_partitions[pi]);

	snprintf(path, sizeof(path), "/dev/r%s%c", argv[1], argv[2][0]);
	if ((pfd = open(path, O_RDONLY)) == -1)
		fail("open raw partition");
	if ((sbuf = malloc(SBLOCKSIZE)) == NULL)
		fail("malloc");
	for (i = 0; sbsearch[i] != -1; i++) {
		if (pread(pfd, sbuf, SBLOCKSIZE, sbsearch[i]) != SBLOCKSIZE)
			continue;
		fs = (struct fs *)sbuf;
		if ((fs->fs_magic == FS_UFS1_MAGIC && sbsearch[i] != SBLOCK_UFS2) ||
		    (fs->fs_magic == FS_UFS2_MAGIC && fs->fs_sblockloc == sbsearch[i]))
			break;
		fs = NULL;
	}
	if (fs == NULL)
		fail("no FFS superblock");
	if (fs->fs_clean == 0)
		fail("file system not clean (run fsck first)");
	if ((cbuf = malloc(fs->fs_cgsize)) == NULL)
		fail("malloc cg");

	for (c = 0; c < fs->fs_ncg; c++) {
		int64_t base = cgbase(fs, c), f, start = -1;
		if (pread(pfd, cbuf, fs->fs_cgsize, (off_t)fsbtodb(fs, cgtod(fs, c)) * DEV_BSIZE) != fs->fs_cgsize) {
			snprintf(why, sizeof(why), "read cg %d", c);
			fail(why);
		}
		cgp = (struct cg *)cbuf;
		if (!cg_chkmagic(cgp)) {
			snprintf(why, sizeof(why), "bad cg magic %d", c);
			fail(why);
		}
		for (f = 0; f <= cgp->cg_ndblk; f++) {
			int isfree = f < cgp->cg_ndblk && isset(cg_blksfree(cgp), f);
			if (isfree && start < 0)
				start = f;
			if (!isfree && start >= 0) {
				uint64_t len = (uint64_t)(f - start) * fs->fs_fsize;
				tot += len;
				if (len >= MINRUN) {
					/* partition-relative DEV_BSIZE units -> disk sectors */
					uint64_t b0 = (uint64_t)fsbtodb(fs, base + start) * DEV_BSIZE, done = 0;
					while (done < len) {
						uint64_t l = len - done > MAXCMD ? MAXCMD : len - done;
						if (!nflag && unmap(poff + (b0 + done) / secsize, l / secsize) == -1) {
							printf("QUBES-FSTRIM FAIL discard refused at byte %llu%s\n",
							    (unsigned long long)(b0 + done),
							    first ? " (no xbf discard: kernel without 0036 or backend without feature-discard)" : "");
							exit(first ? 2 : 1);
						}
						first = 0; done += l;
					}
					runs++; bytes += len;
				}
				start = -1;
			}
		}
	}
	printf("free %llu bytes in %d cgs\n", (unsigned long long)tot, fs->fs_ncg);
	printf("QUBES-FSTRIM ok %s%s runs=%llu bytes=%llu%s\n", argv[1], argv[2], (unsigned long long)runs,
	    (unsigned long long)bytes, nflag ? " (counted only)" : "");
	return (0);
}
