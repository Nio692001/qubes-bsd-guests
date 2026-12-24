/* SPDX-License-Identifier: BSD-3-Clause */
#ifndef FUZZ_MOCK_QUBESDB_CLIENT_H
#define FUZZ_MOCK_QUBESDB_CLIENT_H

#include <stddef.h>

typedef struct qdb_handle *qdb_handle_t;

qdb_handle_t qdb_open(const char *vmname);
void qdb_close(qdb_handle_t h);
char *qdb_read(qdb_handle_t h, const char *path, unsigned int *value_len);

#endif /* FUZZ_MOCK_QUBESDB_CLIENT_H */
