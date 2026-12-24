/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD sys/scsiio.h for portable qubes-fstrim.c fuzzing. */
#ifndef FUZZ_MOCK_SCSIIO_H
#define FUZZ_MOCK_SCSIIO_H

#include <stdint.h>

#ifndef SCIOCCOMMAND
#define SCIOCCOMMAND 0xc0005101UL
#endif

#define SCCMD_WRITE 0x00000002UL
#define SCCMD_OK    0x00

typedef struct scsireq {
	unsigned long flags;
	unsigned long timeout;
	unsigned char cmd[16];
	unsigned char cmdlen;
	unsigned char retsts;
} scsireq_t;

#endif /* FUZZ_MOCK_SCSIIO_H */
