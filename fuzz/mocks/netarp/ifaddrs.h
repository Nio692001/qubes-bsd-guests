/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock ifaddrs.h for portable xnb-proxyarp.c fuzzing. */
#ifndef FUZZ_MOCK_IFADDRS_H
#define FUZZ_MOCK_IFADDRS_H

#include <sys/socket.h>

struct fuzz_ifaddrs {
	struct fuzz_ifaddrs *ifa_next;
	char                *ifa_name;
	unsigned int         ifa_flags;
	struct sockaddr     *ifa_addr;
	struct sockaddr     *ifa_netmask;
	struct sockaddr     *ifa_dstaddr;
	void                *ifa_data;
};

#define ifaddrs fuzz_ifaddrs

int fuzz_getifaddrs(struct fuzz_ifaddrs **ifap);
void fuzz_freeifaddrs(struct fuzz_ifaddrs *ifa);

#define getifaddrs  fuzz_getifaddrs
#define freeifaddrs fuzz_freeifaddrs

#endif /* FUZZ_MOCK_IFADDRS_H */
