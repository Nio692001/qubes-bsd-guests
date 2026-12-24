/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock netinet/if_ether.h for portable ARP and Wi-Fi fuzzing. */
#ifndef FUZZ_MOCK_IF_ETHER_H
#define FUZZ_MOCK_IF_ETHER_H

#include <stdint.h>

#ifndef ETHER_ADDR_LEN
#define ETHER_ADDR_LEN 6
#endif

struct fuzz_ether_addr {
	uint8_t ether_addr_octet[ETHER_ADDR_LEN];
};

#define ether_addr fuzz_ether_addr

struct fuzz_ether_addr *fuzz_ether_aton(const char *s);
#define ether_aton fuzz_ether_aton

#endif /* FUZZ_MOCK_IF_ETHER_H */
