/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD net/route.h for portable qubes-gw-arp.c and xnb-proxyarp.c fuzzing. */
#ifndef FUZZ_MOCK_NET_ROUTE_H
#define FUZZ_MOCK_NET_ROUTE_H

#include <stdint.h>

#define RTM_VERSION       5
#define RTM_ADD           0x1
#define RTM_DELETE        0x2

#define RTF_UP            0x00001
#define RTF_HOST          0x00004
#define RTF_STATIC        0x00800
#define RTF_LLINFO        0x00400
#define RTF_ANNOUNCE      0x20000
#define RTF_MPATH         0x40000
#define RTF_PERMANENT_ARP 0x80000

#define RTV_EXPIRE        0x04
#define RTA_DST           0x01
#define RTA_GATEWAY       0x02

struct rt_metrics {
	uint64_t rmx_expire;
};

struct rt_msghdr {
	uint16_t rtm_msglen;
	uint8_t  rtm_version;
	uint8_t  rtm_type;
	uint16_t rtm_hdrlen;
	uint16_t rtm_index;
	uint16_t rtm_tableid;
	uint8_t  rtm_priority;
	uint8_t  rtm_mpls;
	int      rtm_addrs;
	int      rtm_flags;
	int      rtm_fmask;
	int      rtm_pid;
	int      rtm_seq;
	int      rtm_errno;
	uint32_t rtm_inits;
	struct rt_metrics rtm_rmx;
};

int fuzz_getrtable(void);
#define getrtable fuzz_getrtable

#endif /* FUZZ_MOCK_NET_ROUTE_H */
