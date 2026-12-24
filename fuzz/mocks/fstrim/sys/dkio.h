/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD sys/dkio.h for portable qubes-fstrim.c fuzzing. */
#ifndef FUZZ_MOCK_DKIO_H
#define FUZZ_MOCK_DKIO_H

#ifndef DIOCGDINFO
#define DIOCGDINFO 0x40006465UL
#endif

#endif /* FUZZ_MOCK_DKIO_H */
