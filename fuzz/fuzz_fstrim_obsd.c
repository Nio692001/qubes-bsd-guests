/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 7: OpenBSD qubes-fstrim.c fuzzer.
 *
 * Compiles the real openbsd/agent/qubes-vm-agent/src/fstrim/qubes-fstrim.c
 * against portable host mocks for disklabel, pread, SCIOCCOMMAND unmap
 * recording, and getmntinfo.
 *
 * Verifies:
 *  - partition boundary clamping on every SCIOCCOMMAND WRITE SAME(16) UNMAP
 *  - 4Kn sector round-down never overlapping allocated (live) FFS fragments
 *  - cg_freeoff / cg_ndblk / fs_cgsize buffer bounds (ASan)
 *  - secsize == 0 divide-by-zero refusal (UBSan)
 *  - getmntinfo() <= 0 fail-closed refusal
 *  - invalid 4th argument refusal (must not silently run live trim)
 *  - read-write mounted partition refusal and dry-run (-n) zero-unmap invariant
 */
#include <errno.h>
#include <fcntl.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "fuzz_util.h"

/* ---- Tracked heap allocator so longjmp from exit() never leaks ---- */
#define FSTRIM_MAX_TRACK 256
static void *fstrim_track_ptrs[FSTRIM_MAX_TRACK];
static size_t fstrim_track_n;

static void *fstrim_track_malloc(size_t sz)
{
	/* Cap pathological allocations in host mock while letting real
	 * small/bad sizes pass through to ASan. */
	if (sz > (16U * 1024U * 1024U))
		return NULL;
	void *p = malloc(sz);
	if (p && fstrim_track_n < FSTRIM_MAX_TRACK)
		fstrim_track_ptrs[fstrim_track_n++] = p;
	return p;
}

static void fstrim_track_release_all(void)
{
	for (size_t i = 0; i < fstrim_track_n; i++)
		free(fstrim_track_ptrs[i]);
	fstrim_track_n = 0;
}

/* ---- Mock state ---- */
#include <sys/disklabel.h>
#include <sys/dkio.h>
#include <sys/mount.h>
#include <sys/scsiio.h>
#include <ufs/ufs/dinode.h>
#include <ufs/ffs/fs.h>

#define FSTRIM_MAX_UNMAPS 512
struct fstrim_unmap_rec {
	uint64_t lba;
	uint32_t nsec;
};

static jmp_buf fstrim_jmp;
static int fstrim_exit_code;

static struct disklabel mock_dl;
static struct fuzz_statfs mock_mounts[4];
static int mock_nmnt;
static int mock_sb_offset;
static uint8_t mock_sb_buf[SBLOCKSIZE];
static uint8_t mock_cg_buf[4096];
static size_t mock_cg_len;
static int mock_unmap_fail_at;

static struct fstrim_unmap_rec mock_unmaps[FSTRIM_MAX_UNMAPS];
static size_t mock_unmap_count;
static size_t mock_unmap_total;

static _Noreturn void fstrim_mock_exit(int code)
{
	fstrim_exit_code = code;
	longjmp(fstrim_jmp, 1);
}

static int fstrim_quiet_printf(const char *fmt, ...)
{
	(void)fmt;
	return 0;
}

int fuzz_fstrim_getmntinfo(struct fuzz_statfs **mntbufp, int flags)
{
	(void)flags;
	*mntbufp = mock_nmnt > 0 ? mock_mounts : NULL;
	return mock_nmnt;
}

static int fstrim_mock_open(const char *path, int oflag, ...)
{
	(void)oflag;
	if (!path) {
		errno = EINVAL;
		return -1;
	}
	/* Raw whole disk (/dev/rsd1c) -> fd 10, raw partition (/dev/rsd1a) -> fd 11 */
	size_t n = strlen(path);
	if (n > 0 && path[n - 1] == 'c')
		return 10;
	return 11;
}

static int fstrim_mock_ioctl(int fd, unsigned long req, ...)
{
	va_list ap;
	void *arg;

	va_start(ap, req);
	arg = va_arg(ap, void *);
	va_end(ap);

	if (fd != 10) {
		errno = EBADF;
		return -1;
	}
	if (req == DIOCGDINFO) {
		memcpy(arg, &mock_dl, sizeof(mock_dl));
		return 0;
	}
	if (req == SCIOCCOMMAND) {
		scsireq_t *r = (scsireq_t *)arg;
		if (r->cmdlen != 16 || r->cmd[0] != 0x93 || r->cmd[1] != 0x08)
			FUZZ_BUG("fstrim_bad_scsi_cdb",
			    "unexpected SCSI CDB cmd[0]=0x%02x cmd[1]=0x%02x len=%u",
			    r->cmd[0], r->cmd[1], r->cmdlen);
		uint64_t lba = 0;
		uint32_t nsec = 0;
		for (int i = 0; i < 8; i++)
			lba = (lba << 8) | r->cmd[2 + i];
		for (int i = 0; i < 4; i++)
			nsec = (nsec << 8) | r->cmd[10 + i];
		mock_unmap_total++;
		if (mock_unmap_count < FSTRIM_MAX_UNMAPS) {
			mock_unmaps[mock_unmap_count].lba = lba;
			mock_unmaps[mock_unmap_count].nsec = nsec;
			mock_unmap_count++;
		}
		if (mock_unmap_fail_at >= 0 &&
		    (int)mock_unmap_total - 1 == mock_unmap_fail_at) {
			r->retsts = 1;
			return 0;
		}
		r->retsts = SCCMD_OK;
		return 0;
	}
	errno = ENOTTY;
	return -1;
}

static ssize_t fstrim_mock_pread(int fd, void *buf, size_t nbytes, off_t offset)
{
	if (fd != 11) {
		errno = EBADF;
		return -1;
	}
	if (nbytes == SBLOCKSIZE && (int)offset == mock_sb_offset) {
		memcpy(buf, mock_sb_buf, SBLOCKSIZE);
		return (ssize_t)nbytes;
	}
	/* Cylinder group reads */
	if (nbytes <= sizeof(mock_cg_buf)) {
		size_t copy = nbytes < mock_cg_len ? nbytes : mock_cg_len;
		memset(buf, 0, nbytes);
		if (copy > 0)
			memcpy(buf, mock_cg_buf, copy);
		return (ssize_t)nbytes;
	}
	return -1;
}

/* Include the real OpenBSD qubes-fstrim.c unmodified. */
#define main   fstrim_real_main
#define exit   fstrim_mock_exit
#define open   fstrim_mock_open
#define ioctl  fstrim_mock_ioctl
#define pread  fstrim_mock_pread
#define printf fstrim_quiet_printf
#define malloc fstrim_track_malloc

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wsign-compare"
#pragma clang diagnostic ignored "-Wunused-parameter"
#endif
#include "qubes-fstrim.c"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

#undef main
#undef exit
#undef open
#undef ioctl
#undef pread
#undef printf
#undef malloc

static int run_fstrim(int argc, char **argv)
{
	dfd = -1;
	nflag = 0;
	secsize = 0;
	fstrim_exit_code = 0;
	mock_unmap_count = 0;
	mock_unmap_total = 0;
	if (setjmp(fstrim_jmp) == 0)
		fstrim_exit_code = fstrim_real_main(argc, argv);
	fstrim_track_release_all();
	return fstrim_exit_code;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t flags = fuzz_u8(&c);
	uint8_t mnt_mode = fuzz_u8(&c) & 7;
	uint8_t arg_mode = fuzz_u8(&c) & 7;
	uint8_t sec_mode = fuzz_u8(&c) & 3;
	uint8_t cg_mode = fuzz_u8(&c) & 3;

	memset(&mock_dl, 0, sizeof(mock_dl));
	memset(mock_mounts, 0, sizeof(mock_mounts));
	memset(mock_sb_buf, 0, sizeof(mock_sb_buf));
	memset(mock_cg_buf, 0, sizeof(mock_cg_buf));

	/* Configure disklabel */
	mock_dl.d_npartitions = 16;
	uint32_t chosen_secsize = 512;
	if (sec_mode == 1)
		chosen_secsize = 4096;
	else if (sec_mode == 2)
		chosen_secsize = 2048;
	else if (sec_mode == 3)
		chosen_secsize = 0;

#ifdef FUZZ_CHECK_CLEAN_PATH
	chosen_secsize = 512;
#endif
	mock_dl.d_secsize = chosen_secsize;

	uint64_t poff = 64ULL + (uint64_t)(fuzz_u16(&c) % 4096U);
	uint64_t psize = 2048ULL + (uint64_t)(fuzz_u16(&c) % 8192U);
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (flags & 1)
		psize = 128ULL; /* intentionally smaller than FFS free run */
#endif
	mock_dl.d_partitions[0].p_offset = poff;
	mock_dl.d_partitions[0].p_size = psize;
	mock_dl.d_partitions[0].p_fstype = FS_BSDFFS;
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (flags & 64)
		mock_dl.d_partitions[0].p_fstype = 0;
#endif

	/* Configure mount table */
	int is_rw_mounted = 0;
	int is_mnt_fail = 0;
	if (mnt_mode == 0) {
		/* Partition mounted read-write */
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd1a");
		mock_mounts[0].f_flags = 0;
		is_rw_mounted = 1;
	} else if (mnt_mode == 1) {
		/* Partition mounted read-only (allowed) */
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd1a");
		mock_mounts[0].f_flags = MNT_RDONLY;
	} else if (mnt_mode == 2) {
		/* Different partition mounted read-write */
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd0a");
		mock_mounts[0].f_flags = 0;
	} else if (mnt_mode == 3) {
#ifdef FUZZ_CHECK_CLEAN_PATH
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd0a");
		mock_mounts[0].f_flags = MNT_RDONLY;
#else
		mock_nmnt = -1; /* getmntinfo error */
		is_mnt_fail = 1;
#endif
	} else if (mnt_mode == 4) {
#ifdef FUZZ_CHECK_CLEAN_PATH
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd0a");
		mock_mounts[0].f_flags = MNT_RDONLY;
#else
		mock_nmnt = 0; /* getmntinfo returned 0 */
		is_mnt_fail = 1;
#endif
	} else {
		mock_nmnt = 1;
		snprintf(mock_mounts[0].f_mntfromname, sizeof(mock_mounts[0].f_mntfromname),
		    "/dev/sd0a");
		mock_mounts[0].f_flags = 0;
	}

	/* Configure FFS superblock */
	struct fs *fs = (struct fs *)mock_sb_buf;
	if (flags & 2) {
		mock_sb_offset = SBLOCK_UFS2;
		fs->fs_magic = FS_UFS2_MAGIC;
		fs->fs_sblockloc = SBLOCK_UFS2;
	} else {
		mock_sb_offset = SBLOCK_UFS1;
		fs->fs_magic = FS_UFS1_MAGIC;
		fs->fs_sblockloc = SBLOCK_UFS1;
	}
	fs->fs_clean = (flags & 4) ? 0 : 1;
	fs->fs_fsize = 2048;  /* 2 KiB fragments -> 4 * DEV_BSIZE */
	fs->fs_fsbtodb = 2;   /* 2048 / 512 == 1 << 2 */
	fs->fs_fpg = 256;     /* 256 fragments = 512 KiB per CG */
	fs->fs_cblkno = 8;
	fs->fs_ncg = 1;
	fs->fs_cgsize = 1024;

	/* Configure cylinder group */
	struct cg *cgp = (struct cg *)mock_cg_buf;
	cgp->cg_magic = CG_MAGIC;
	cgp->cg_freeoff = (int32_t)sizeof(struct cg);
	cgp->cg_ndblk = 256; /* 256 fragments -> 32 bitmap bytes */
	mock_cg_len = 1024;

	/* Fill fragment bitmap from fuzz input. Bit = 1 means FREE, bit = 0 means LIVE. */
	uint8_t *bm = mock_cg_buf + cgp->cg_freeoff;
	uint8_t saved_bm[32];
	memset(saved_bm, 0, sizeof(saved_bm));
	fuzz_bytes(&c, saved_bm, sizeof(saved_bm));
	/* Encourage at least one >=64 KiB run (32 contiguous free fragments) to
	 * exercise unmap paths quickly, including odd-fragment starts for 4Kn. */
	if (flags & 8) {
		int start_frag = (flags & 16) ? 1 : 0; /* odd frag tests 4Kn round-down! */
		int run_frags = 34; /* 68 KiB >= MINRUN */
		for (int f = 0; f < 256; f++) {
			int is_free = (f >= start_frag && f < start_frag + run_frags);
			if (is_free)
				saved_bm[f / 8] |= (uint8_t)(1U << (f % 8));
			else
				saved_bm[f / 8] &= (uint8_t)~(1U << (f % 8));
		}
	}
	memcpy(bm, saved_bm, sizeof(saved_bm));

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Malformed CG bounds cases */
	if (cg_mode == 1) {
		/* cg_freeoff + bitmap exceeds fs_cgsize -> heap OOB in isset() */
		cgp->cg_freeoff = fs->fs_cgsize - 2;
		cgp->cg_ndblk = 256;
	} else if (cg_mode == 2) {
		/* huge cg_ndblk beyond fs_cgsize */
		cgp->cg_ndblk = 20000;
	}
#else
	(void)cg_mode;
#endif

	mock_unmap_fail_at = (flags & 32) ? 0 : -1;

	/* Configure argv */
	char p0[] = "qubes-fstrim";
	char p1[] = "sd1";
	char p2[] = "a";
	char p3_dry[] = "-n";
	char p3_bad[] = "--dry-run";
	char *argv_buf[5] = { p0, p1, p2, NULL, NULL };
	int argc = 3;
	int is_dry = 0;
	int is_bad_4th = 0;

	if (arg_mode == 1) {
		argv_buf[3] = p3_dry;
		argc = 4;
		is_dry = 1;
	} else if (arg_mode == 2) {
#ifdef FUZZ_CHECK_CLEAN_PATH
		(void)p3_bad;
		argv_buf[3] = p3_dry;
		argc = 4;
		is_dry = 1;
#else
		argv_buf[3] = p3_bad;
		argc = 4;
		is_bad_4th = 1;
#endif
	} else {
		(void)p3_bad;
	}

	int rc = run_fstrim(argc, argv_buf);

	/* ---- Invariants (always active, including clean-path) ---- */
	if (is_rw_mounted && (rc == 0 || mock_unmap_total > 0))
		FUZZ_BUG("fstrim_rw_mount_trimmed",
		    "mounted read-write partition was not refused (rc=%d unmaps=%zu)",
		    rc, mock_unmap_total);

	if (is_dry && mock_unmap_total > 0)
		FUZZ_BUG("fstrim_dryrun_issued_unmap",
		    "-n dry-run issued %zu SCIOCCOMMAND UNMAPs", mock_unmap_total);

	if (fs->fs_clean == 0 && (rc == 0 || mock_unmap_total > 0))
		FUZZ_BUG("fstrim_dirty_fs_trimmed",
		    "unclean filesystem was trimmed (rc=%d unmaps=%zu)",
		    rc, mock_unmap_total);

	/* ---- Full-fuzz baseline invariants ---- */
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (is_mnt_fail && (rc == 0 || mock_unmap_total > 0))
		FUZZ_BUG("fstrim_getmntinfo_fail_open",
		    "getmntinfo()=%d failed open (rc=%d unmaps=%zu)",
		    mock_nmnt, rc, mock_unmap_total);

	if (is_bad_4th && (rc == 0 || mock_unmap_total > 0))
		FUZZ_BUG("fstrim_invalid_4th_arg_accepted",
		    "invalid 4th arg '%s' silently ran trim (rc=%d unmaps=%zu)",
		    argv_buf[3], rc, mock_unmap_total);

	if (mock_dl.d_partitions[0].p_fstype != FS_BSDFFS && (rc == 0 || mock_unmap_total > 0))
		FUZZ_BUG("fstrim_nonffs_trimmed",
		    "non-FFS partition (p_fstype=%u) was trimmed (rc=%d unmaps=%zu)",
		    mock_dl.d_partitions[0].p_fstype, rc, mock_unmap_total);

	if (chosen_secsize > 0) {
		for (size_t i = 0; i < mock_unmap_count; i++) {
			uint64_t lba = mock_unmaps[i].lba;
			uint32_t nsec = mock_unmaps[i].nsec;

			/* 1. Partition boundary clamping */
			if (lba < poff || nsec == 0 || lba > poff + psize ||
			    (uint64_t)nsec > (poff + psize) - lba)
				FUZZ_BUG("fstrim_unmap_outside_partition",
				    "unmap [lba=%llu, nsec=%u] outside partition [poff=%llu, psize=%llu]",
				    (unsigned long long)lba, nsec,
				    (unsigned long long)poff, (unsigned long long)psize);

			/* 2. Never discard any byte of a live (allocated) fragment! */
			uint64_t u_start = (lba - poff) * (uint64_t)chosen_secsize;
			uint64_t u_end = u_start + (uint64_t)nsec * (uint64_t)chosen_secsize;
			for (int f = 0; f < 256; f++) {
				int is_live = !(saved_bm[f / 8] & (1U << (f % 8)));
				if (!is_live)
					continue;
				uint64_t f_start = (uint64_t)f * (uint64_t)fs->fs_fsize;
				uint64_t f_end = f_start + (uint64_t)fs->fs_fsize;
				if (u_start < f_end && f_start < u_end)
					FUZZ_BUG("fstrim_unmap_hits_live_fragment",
					    "unmap bytes [%llu,%llu) (secsize=%u) overlaps live frag %d [%llu,%llu)",
					    (unsigned long long)u_start, (unsigned long long)u_end,
					    chosen_secsize, f,
					    (unsigned long long)f_start, (unsigned long long)f_end);
			}
		}
	}
#else
	(void)is_mnt_fail;
	(void)is_bad_4th;
	(void)rc;
#endif

	return 0;
}
