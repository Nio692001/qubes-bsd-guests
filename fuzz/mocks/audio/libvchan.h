/* SPDX-License-Identifier: BSD-3-Clause */
#ifndef FUZZ_MOCK_LIBVCHAN_H
#define FUZZ_MOCK_LIBVCHAN_H

#include <stddef.h>

typedef struct libvchan libvchan_t;

#ifndef VCHAN_DISCONNECTED
#define VCHAN_DISCONNECTED 0
#define VCHAN_CONNECTED    1
#define VCHAN_WAITING      2
#endif

libvchan_t *libvchan_server_init(int domain, int port, size_t read_min,
    size_t write_min);
void libvchan_close(libvchan_t *ctrl);
int libvchan_is_open(libvchan_t *ctrl);
int libvchan_buffer_space(libvchan_t *ctrl);
int libvchan_data_ready(libvchan_t *ctrl);
int libvchan_fd_for_select(libvchan_t *ctrl);
int libvchan_wait(libvchan_t *ctrl);
int libvchan_send(libvchan_t *ctrl, const void *data, size_t size);
int libvchan_write(libvchan_t *ctrl, const void *data, size_t size);
int libvchan_read(libvchan_t *ctrl, void *data, size_t size);

#endif /* FUZZ_MOCK_LIBVCHAN_H */
