/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD sys/disklabel.h for portable qubes-fstrim.c fuzzing. */
#ifndef FUZZ_MOCK_DISKLABEL_H
#define FUZZ_MOCK_DISKLABEL_H

#include <stdint.h>

#define MAXPARTITIONS 16
#define FS_BSDFFS     7

struct partition {
	uint64_t p_size;
	uint64_t p_offset;
	uint8_t  p_fstype;
};

struct disklabel {
	uint32_t d_secsize;
	uint16_t d_npartitions;
	struct partition d_partitions[MAXPARTITIONS];
};

#define DL_GETPSIZE(p)   ((p)->p_size)
#define DL_GETPOFFSET(p) ((p)->p_offset)

#endif /* FUZZ_MOCK_DISKLABEL_H */
