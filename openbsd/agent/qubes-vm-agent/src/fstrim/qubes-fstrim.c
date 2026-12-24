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
#include <ctype.h>
#include <err.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MINRUN		(64 * 1024)		/* bytes */
#define MAXCMD		(1024ULL * 1024 * 1024)	/* bytes per WRITE SAME */
#define MAX_SECSIZE	65536U
#define MAX_CGSIZE	65536

static int dfd, nflag;
static uint32_t secsize;

static void
fail(const char *why)
{
	printf("QUBES-FSTRIM FAIL %s\n", why);
	exit(1);
}

static int
valid_disk_name(const char *s)
{
	size_t i, len;

	if (s == NULL || s[0] == '\0')
		return (0);
	len = strlen(s);
	if (len > 32)
		return (0);
	for (i = 0; i < len; i++) {
		unsigned char c = (unsigned char)s[i];
		if (!isalnum(c))
			return (0);
	}
	return (1);
}

static int
is_pow2_u32(uint32_t v)
{
	return (v != 0 && (v & (v - 1U)) == 0);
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
	struct statfs *mt = NULL;
	struct fs *fs = NULL;
	struct cg *cgp;
	char *sbuf, *cbuf;
	uint64_t poff, psize, part_bytes, max_sec, runs = 0, bytes = 0, tot = 0;
	int pfd, i, n, c, pi, plen, first = 1;

	if ((argc != 3 && !(argc == 4 && strcmp(argv[3], "-n") == 0)) ||
	    !valid_disk_name(argv[1]) ||
	    strlen(argv[2]) != 1 || argv[2][0] < 'a' || argv[2][0] > 'p')
		fail("usage: qubes-fstrim DISK PART [-n]");
	nflag = (argc == 4);
	pi = argv[2][0] - 'a';

	/* refuse a read-write mount of the partition (fail closed if getmntinfo fails) */
	plen = snprintf(path, sizeof(path), "/dev/%s%c", argv[1], argv[2][0]);
	if (plen < 0 || (size_t)plen >= sizeof(path))
		fail("device path too long");
	n = getmntinfo(&mt, MNT_NOWAIT);
	if (n <= 0 || mt == NULL)
		fail("getmntinfo");
	for (i = 0; i < n; i++)
		if (strcmp(mt[i].f_mntfromname, path) == 0 && !(mt[i].f_flags & MNT_RDONLY))
			fail("mounted read-write");

	plen = snprintf(path, sizeof(path), "/dev/r%sc", argv[1]);
	if (plen < 0 || (size_t)plen >= sizeof(path))
		fail("raw disk path too long");
	if ((dfd = open(path, nflag ? O_RDONLY : O_RDWR)) == -1)
		fail("open raw disk");
	if (ioctl(dfd, DIOCGDINFO, &dl) == -1)
		fail("DIOCGDINFO");
	if (pi < 0 || pi >= MAXPARTITIONS || pi >= dl.d_npartitions)
		fail("no such partition");
	psize = DL_GETPSIZE(&dl.d_partitions[pi]);
	if (psize == 0)
		fail("no such partition");
#ifdef FS_BSDFFS
	if (dl.d_partitions[pi].p_fstype != FS_BSDFFS)
		fail("partition is not FFS");
#endif
	secsize = dl.d_secsize;
	if (!is_pow2_u32(secsize) || secsize < DEV_BSIZE || secsize > MAX_SECSIZE)
		fail("invalid disk sector size");
	poff = DL_GETPOFFSET(&dl.d_partitions[pi]);
	if (poff > UINT64_MAX - psize || psize > UINT64_MAX / (uint64_t)secsize)
		fail("partition geometry overflow");
	part_bytes = psize * (uint64_t)secsize;
	max_sec = MAXCMD / (uint64_t)secsize;
	if (max_sec == 0)
		fail("invalid max discard size");
	if (max_sec > UINT32_MAX)
		max_sec = UINT32_MAX;

	plen = snprintf(path, sizeof(path), "/dev/r%s%c", argv[1], argv[2][0]);
	if (plen < 0 || (size_t)plen >= sizeof(path))
		fail("raw partition path too long");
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
	if (fs->fs_fsize < DEV_BSIZE || fs->fs_fsize > MAX_CGSIZE ||
	    !is_pow2_u32((uint32_t)fs->fs_fsize))
		fail("invalid fs_fsize");
	if (fs->fs_fsbtodb < 0 || fs->fs_fsbtodb > 16 ||
	    ((uint64_t)DEV_BSIZE << fs->fs_fsbtodb) != (uint64_t)fs->fs_fsize)
		fail("invalid fs_fsbtodb");
	if (fs->fs_cgsize < (int32_t)sizeof(struct cg) || fs->fs_cgsize > MAX_CGSIZE)
		fail("invalid fs_cgsize");
	if ((int64_t)fs->fs_ncg <= 0 || (int64_t)fs->fs_ncg > INT32_MAX ||
	    fs->fs_fpg <= 0 || fs->fs_cblkno < 0 || fs->fs_cblkno >= fs->fs_fpg)
		fail("invalid superblock cg geometry");
	if ((cbuf = malloc((size_t)fs->fs_cgsize)) == NULL)
		fail("malloc cg");

	for (c = 0; (int64_t)c < (int64_t)fs->fs_ncg; c++) {
		int64_t base, cg_blk, f, start = -1;
		uint64_t cg_off, cg_end_frags;
		size_t bm_bytes;

		if ((int64_t)c > INT64_MAX / fs->fs_fpg)
			fail("cg index overflow");
		base = cgbase(fs, c);
		if (base < 0 || base > INT64_MAX - fs->fs_cblkno)
			fail("cg offset overflow");
		cg_blk = cgtod(fs, c);
		if (cg_blk < 0 || (uint64_t)cg_blk > part_bytes / (uint64_t)fs->fs_fsize)
			fail("cg outside partition");
		cg_off = (uint64_t)cg_blk * (uint64_t)fs->fs_fsize;
		if (cg_off > (uint64_t)INT64_MAX ||
		    cg_off > part_bytes || (uint64_t)fs->fs_cgsize > part_bytes - cg_off)
			fail("cg outside partition");
		if (pread(pfd, cbuf, (size_t)fs->fs_cgsize, (off_t)cg_off) != fs->fs_cgsize) {
			snprintf(why, sizeof(why), "read cg %d", c);
			fail(why);
		}
		cgp = (struct cg *)cbuf;
		if (!cg_chkmagic(cgp)) {
			snprintf(why, sizeof(why), "bad cg magic %d", c);
			fail(why);
		}
		if ((int64_t)cgp->cg_ndblk <= 0 || (int64_t)cgp->cg_ndblk > (int64_t)fs->fs_fpg ||
		    (int64_t)cgp->cg_freeoff < (int64_t)sizeof(struct cg) ||
		    (int64_t)cgp->cg_freeoff > (int64_t)fs->fs_cgsize) {
			snprintf(why, sizeof(why), "bad cg bounds %d", c);
			fail(why);
		}
		bm_bytes = ((size_t)cgp->cg_ndblk + 7U) / 8U;
		if (bm_bytes > (size_t)((int64_t)fs->fs_cgsize - (int64_t)cgp->cg_freeoff)) {
			snprintf(why, sizeof(why), "bad cg bitmap bounds %d", c);
			fail(why);
		}
		cg_end_frags = (uint64_t)base + (uint64_t)cgp->cg_ndblk;
		if (cg_end_frags < (uint64_t)base ||
		    cg_end_frags > part_bytes / (uint64_t)fs->fs_fsize) {
			snprintf(why, sizeof(why), "cg %d exceeds partition size", c);
			fail(why);
		}
		for (f = 0; f <= (int64_t)cgp->cg_ndblk; f++) {
			int isfree = f < (int64_t)cgp->cg_ndblk && isset(cg_blksfree(cgp), f);
			if (isfree && start < 0)
				start = f;
			if (!isfree && start >= 0) {
				uint64_t b0 = ((uint64_t)base + (uint64_t)start) * (uint64_t)fs->fs_fsize;
				uint64_t len = (uint64_t)(f - start) * (uint64_t)fs->fs_fsize;
				uint64_t b1, start_sec, end_sec, aligned_bytes;

				if (len > part_bytes || b0 > part_bytes - len)
					fail("free run outside partition");
				b1 = b0 + len;
				tot += len;
				/*
				 * Conservative sector rounding for 4Kn disks with 2 KiB fragments:
				 * ceiling on start, floor on end, so no live fragment byte is ever
				 * overlapped by an unmap.
				 */
				start_sec = (b0 + (uint64_t)secsize - 1U) / (uint64_t)secsize;
				end_sec = b1 / (uint64_t)secsize;
				if (end_sec > psize)
					fail("discard exceeds partition end");
				if (end_sec > start_sec) {
					aligned_bytes = (end_sec - start_sec) * (uint64_t)secsize;
					if (aligned_bytes >= MINRUN) {
						uint64_t cur_sec = start_sec;
						uint64_t rem_sec = end_sec - start_sec;

						while (rem_sec > 0) {
							uint64_t chunk_sec = rem_sec > max_sec ? max_sec : rem_sec;

							if (cur_sec > psize || chunk_sec > psize - cur_sec)
								fail("discard exceeds partition end");
							if (!nflag && unmap(poff + cur_sec, (uint32_t)chunk_sec) == -1) {
								printf("QUBES-FSTRIM FAIL discard refused at byte %llu%s\n",
								    (unsigned long long)(cur_sec * (uint64_t)secsize),
								    first ? " (no xbf discard: kernel without 0036 or backend without feature-discard)" : "");
								exit(first ? 2 : 1);
							}
							first = 0;
							cur_sec += chunk_sec;
							rem_sec -= chunk_sec;
						}
						runs++;
						bytes += aligned_bytes;
					}
				}
				start = -1;
			}
		}
	}
	close(pfd);
	close(dfd);
	printf("free %llu bytes in %d cgs\n", (unsigned long long)tot, fs->fs_ncg);
	printf("QUBES-FSTRIM ok %s%s runs=%llu bytes=%llu%s\n", argv[1], argv[2], (unsigned long long)runs,
	    (unsigned long long)bytes, nflag ? " (counted only)" : "");
	return (0);
}
