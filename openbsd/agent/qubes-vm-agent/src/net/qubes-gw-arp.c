/* qubes-gw-arp (Development, 2026-12-14): pin a Qubes client's IPv4 gateway as a permanent ARP entry on its
 * uplink, as upstream setup-ip does with "ip neigh ... nud permanent" (the netvm side of a Qubes vif uses
 * the fixed Xen backend link address). OpenBSD's arp(8) cannot do this next to a /32 address: "arp -s" needs a route to the
 * gateway, and on the static host route that "route add -link -iface" makes it fails with "File exists"
 * (qubes-setup-network v1-v7 left the gateway (incomplete) and so depended on the netvm answering ARP; an
 * OpenBSD net qube whose own netvm did not answer forwarded nothing: packaging's 0.1.6.15 gate v3.1).
 * One routing-socket RTM_ADD: dst = the gateway, gateway = a link address with the interface index and MAC,
 * flags UP|HOST|LLINFO|STATIC|PERMANENT_ARP, expire 0 (never aged, never re-resolved by arpresolve).
 * The caller deletes an existing host route to the gateway first. Runs in the caller's routing table.
 * usage: qubes-gw-arp <ipv4> <ifname> <mac>   exit 0 and one line on success, 1 on failure, 2 on bad usage */
#include <sys/types.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/if_types.h>
#include <net/route.h>
#include <netinet/in.h>
#include <netinet/if_ether.h>
#include <arpa/inet.h>
#include <err.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#ifndef ROUNDUP
#define ROUNDUP(a) \
	((a) > 0 ? (1 + (((a) - 1) | (sizeof(long) - 1))) : sizeof(long))
#endif

int
main(int argc, char **argv)
{
	struct { struct rt_msghdr h; char buf[512]; } m;
	struct sockaddr_in dst;
	struct sockaddr_dl sdl;
	struct ether_addr *ea;
	unsigned int idx;
	size_t dst_step, sdl_step, total;
	int s;
	char *p;

	if (argc != 4)
		errx(2, "usage: qubes-gw-arp <ipv4> <ifname> <mac>");
	memset(&dst, 0, sizeof(dst));
	dst.sin_len = sizeof(dst);
	dst.sin_family = AF_INET;
	if (inet_pton(AF_INET, argv[1], &dst.sin_addr) != 1)
		errx(2, "bad address %s", argv[1]);
	if ((idx = if_nametoindex(argv[2])) == 0 || idx > UINT16_MAX)
		errx(1, "no interface %s", argv[2]);
	if ((ea = ether_aton(argv[3])) == NULL)
		errx(2, "bad MAC %s", argv[3]);
	memset(&sdl, 0, sizeof(sdl));
	sdl.sdl_len = sizeof(sdl);
	sdl.sdl_family = AF_LINK;
	sdl.sdl_index = (uint16_t)idx;
	sdl.sdl_type = IFT_ETHER;
	sdl.sdl_alen = ETHER_ADDR_LEN;
	memcpy(LLADDR(&sdl), ea, ETHER_ADDR_LEN);

	dst_step = ROUNDUP(sizeof(dst));
	sdl_step = ROUNDUP(sizeof(sdl));
	if (dst_step + sdl_step > sizeof(m.buf))
		errx(1, "routing message too large");
	memset(&m, 0, sizeof(m));
	m.h.rtm_version = RTM_VERSION;
	m.h.rtm_type = RTM_ADD;
	m.h.rtm_flags = RTF_UP | RTF_HOST | RTF_LLINFO | RTF_STATIC | RTF_PERMANENT_ARP;
	m.h.rtm_inits = RTV_EXPIRE;
	m.h.rtm_rmx.rmx_expire = 0;
	m.h.rtm_addrs = RTA_DST | RTA_GATEWAY;
	m.h.rtm_index = (uint16_t)idx;
	m.h.rtm_tableid = (uint16_t)getrtable();
	m.h.rtm_seq = 1;
	m.h.rtm_hdrlen = sizeof(m.h);
	p = m.buf;
	memcpy(p, &dst, sizeof(dst)); p += dst_step;
	memcpy(p, &sdl, sizeof(sdl)); p += sdl_step;
	total = (size_t)(p - (char *)&m);
	if (total > UINT16_MAX)
		errx(1, "routing message too large");
	m.h.rtm_msglen = (uint16_t)total;
	if ((s = socket(AF_ROUTE, SOCK_RAW, 0)) == -1)
		err(1, "socket");
	if (write(s, &m, total) != (ssize_t)total) {
		int e = errno;
		close(s);
		errno = e;
		err(1, "add %s on %s", argv[1], argv[2]);
	}
	close(s);
	printf("gateway %s on %s at %s, permanent\n", argv[1], argv[2], argv[3]);
	return 0;
}
