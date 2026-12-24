/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock xenstore.h for portable meminfo-writer.c fuzzing. */
#ifndef FUZZ_MOCK_XENSTORE_H
#define FUZZ_MOCK_XENSTORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef uint32_t xs_transaction_t;
#define XBT_NULL ((xs_transaction_t)0)

struct xs_handle {
	int dummy;
};

struct xs_handle *fuzz_xs_open(unsigned long flags);
bool fuzz_xs_write(struct xs_handle *h, xs_transaction_t t,
    const char *path, const void *data, unsigned int len);
void fuzz_xs_close(struct xs_handle *h);

#define xs_open  fuzz_xs_open
#define xs_write fuzz_xs_write
#define xs_close fuzz_xs_close

#endif /* FUZZ_MOCK_XENSTORE_H */
