/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock sys/sysctl.h for portable meminfo-writer.c fuzzing. */
#ifndef FUZZ_MOCK_SYSCTL_H
#define FUZZ_MOCK_SYSCTL_H

#include <stddef.h>

int fuzz_sysctlbyname(const char *name, void *oldp, size_t *oldlenp,
    const void *newp, size_t newlen);

#define sysctlbyname fuzz_sysctlbyname

#endif /* FUZZ_MOCK_SYSCTL_H */
