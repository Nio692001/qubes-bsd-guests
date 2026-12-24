/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD net/if_dl.h (12-byte sdl_data as on OpenBSD) for portable fuzzing. */
#ifndef FUZZ_MOCK_NET_IF_DL_H
#define FUZZ_MOCK_NET_IF_DL_H

#include <stdint.h>

struct fuzz_sockaddr_dl {
	uint8_t  sdl_len;
	uint8_t  sdl_family;
	uint16_t sdl_index;
	uint8_t  sdl_type;
	uint8_t  sdl_nlen;
	uint8_t  sdl_alen;
	uint8_t  sdl_slen;
	char     sdl_data[12];
};

#define sockaddr_dl fuzz_sockaddr_dl
#define LLADDR(s) ((char *)((s)->sdl_data + (s)->sdl_nlen))

#endif /* FUZZ_MOCK_NET_IF_DL_H */
