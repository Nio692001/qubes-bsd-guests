/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD ufs/ffs/fs.h for portable qubes-fstrim.c fuzzing. */
#ifndef FUZZ_MOCK_FFS_FS_H
#define FUZZ_MOCK_FFS_FS_H

#include <stdint.h>

#ifndef DEV_BSIZE
#define DEV_BSIZE 512
#endif

#define SBLOCK_UFS1   8192
#define SBLOCK_UFS2   65536
#define SBLOCK_PIGGY  262144
#define SBLOCKSIZE    8192
#define SBLOCKSEARCH  { SBLOCK_UFS2, SBLOCK_UFS1, 0, SBLOCK_PIGGY, -1 }

#define FS_UFS1_MAGIC 0x011954
#define FS_UFS2_MAGIC 0x19540119
#define CG_MAGIC      0x090255

struct fs {
	int32_t  fs_magic;
	int64_t  fs_sblockloc;
	int8_t   fs_clean;
	int32_t  fs_cgsize;
	int32_t  fs_ncg;
	int32_t  fs_fpg;
	int32_t  fs_cblkno;
	int32_t  fs_fsbtodb;
	int32_t  fs_fsize;
};

struct cg {
	int32_t  cg_magic;
	int32_t  cg_ndblk;
	int32_t  cg_freeoff;
};

static inline int64_t cgbase(const struct fs *fs, int c)
{
	return (int64_t)fs->fs_fpg * (int64_t)c;
}

static inline int64_t cgtod(const struct fs *fs, int c)
{
	return cgbase(fs, c) + (int64_t)fs->fs_cblkno;
}

static inline int64_t fsbtodb(const struct fs *fs, int64_t b)
{
	return b << fs->fs_fsbtodb;
}

static inline int cg_chkmagic(const struct cg *cgp)
{
	return cgp->cg_magic == CG_MAGIC;
}

static inline unsigned char *cg_blksfree(struct cg *cgp)
{
	return (unsigned char *)cgp + cgp->cg_freeoff;
}

#ifndef isset
#define isset(a, i) (((const unsigned char *)(a))[(i) / 8] & (1U << ((i) % 8)))
#endif

#endif /* FUZZ_MOCK_FFS_FS_H */
