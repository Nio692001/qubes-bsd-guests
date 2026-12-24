/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD sys/mount.h for portable qubes-fstrim.c fuzzing. */
#ifndef FUZZ_MOCK_MOUNT_H
#define FUZZ_MOCK_MOUNT_H

#include <stdint.h>

#ifndef MNT_NOWAIT
#define MNT_NOWAIT 2
#endif
#ifndef MNT_RDONLY
#define MNT_RDONLY 0x00000001U
#endif

struct fuzz_statfs {
	uint32_t f_flags;
	char     f_mntfromname[128];
};

#define statfs fuzz_statfs

int fuzz_fstrim_getmntinfo(struct fuzz_statfs **mntbufp, int flags);
#define getmntinfo fuzz_fstrim_getmntinfo

#endif /* FUZZ_MOCK_MOUNT_H */
