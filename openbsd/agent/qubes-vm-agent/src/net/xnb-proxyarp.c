/* xnb-proxyarp (2026-11-22; AI-written, not reviewed):
 * add or delete a proxy-ARP entry (RTF_ANNOUNCE) for one IPv4 address on one interface, so that the
 * interface answers ARP requests for it with its own MAC. OpenBSD's arp(8) 'pub' picks the interface
 * from the route to the address, which for the netvm's own address is the uplink, never the xnb.
 * v2 (Development, 2026-12-14, packaging's 0.1.6.15 gate v3.1, source v1 82ab085a):
 *  - the entry is permanent (expire 0, as "arp -s ... permanent"). v1's entry got expire = the time it was
 *    made, so the ARP timer counted it as expired at its next pass and arpinvalidate cleared its link
 *    address length; "arp -an" then shows it (incomplete).
 *  - it goes into the caller's routing table (rtm_tableid = getrtable()). v1 always wrote to table 0.
 *  - "add" over an existing entry for the address on that interface replaces it (delete, add again), so a
 *    stale, aged or v1 entry is renewed; every failure is printed with its reason (exit 1) for the caller
 *    to log.
 * usage: xnb-proxyarp add|delete <ipv4> <ifname>     prints one line, exit 0 on success */
#include <sys/types.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <netinet/if_ether.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <err.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int seq;

static int
rtmsg(int s, int type, struct sockaddr_in *dst, struct sockaddr_dl *sdl)
{
	struct { struct rt_msghdr h; char buf[512]; } m;
	char *p;
	int l;

	memset(&m, 0, sizeof(m));
	m.h.rtm_version = RTM_VERSION;
	m.h.rtm_type = type;
	m.h.rtm_flags = RTF_UP | RTF_HOST | RTF_LLINFO | RTF_STATIC | RTF_ANNOUNCE | RTF_MPATH;
	m.h.rtm_inits = RTV_EXPIRE;
	m.h.rtm_rmx.rmx_expire = 0;	/* permanent */
	m.h.rtm_addrs = RTA_DST | RTA_GATEWAY;
	m.h.rtm_index = sdl->sdl_index;
	m.h.rtm_tableid = getrtable();
	m.h.rtm_seq = ++seq;
	m.h.rtm_hdrlen = sizeof(m.h);
	p = m.buf;
	memcpy(p, dst, sizeof(*dst)); p += sizeof(*dst);
	memcpy(p, sdl, sizeof(*sdl)); p += sizeof(*sdl);
	l = p - (char *)&m;
	m.h.rtm_msglen = l;
	return (write(s, &m, l) == l ? 0 : -1);
}

int
main(int argc, char **argv)
{
	struct sockaddr_in dst;
	struct sockaddr_dl sdl, *ifsdl = NULL;
	struct ifaddrs *ifa, *i;
	int s, add, replaced = 0;

	if (argc != 4 || (strcmp(argv[1], "add") && strcmp(argv[1], "delete")))
		errx(2, "usage: xnb-proxyarp add|delete <ipv4> <ifname>");
	add = !strcmp(argv[1], "add");
	memset(&dst, 0, sizeof(dst));
	dst.sin_len = sizeof(dst);
	dst.sin_family = AF_INET;
	if (inet_pton(AF_INET, argv[2], &dst.sin_addr) != 1)
		errx(2, "bad address %s", argv[2]);
	if (getifaddrs(&ifa) == -1)
		err(1, "getifaddrs");
	for (i = ifa; i; i = i->ifa_next)
		if (i->ifa_addr && i->ifa_addr->sa_family == AF_LINK &&
		    !strcmp(i->ifa_name, argv[3]))
			ifsdl = (struct sockaddr_dl *)i->ifa_addr;
	if (ifsdl == NULL)
		errx(1, "no interface %s", argv[3]);
	memset(&sdl, 0, sizeof(sdl));
	sdl.sdl_len = sizeof(sdl);
	sdl.sdl_family = AF_LINK;
	sdl.sdl_index = ifsdl->sdl_index;
	sdl.sdl_type = ifsdl->sdl_type;
	sdl.sdl_alen = ifsdl->sdl_alen;
	memcpy(LLADDR(&sdl), LLADDR(ifsdl), ifsdl->sdl_alen);

	if ((s = socket(AF_ROUTE, SOCK_RAW, 0)) == -1)
		err(1, "socket");
	if (!add) {
		if (rtmsg(s, RTM_DELETE, &dst, &sdl) == -1)
			err(1, "delete %s on %s", argv[2], argv[3]);
	} else if (rtmsg(s, RTM_ADD, &dst, &sdl) == -1) {
		if (errno != EEXIST)
			err(1, "add %s on %s", argv[2], argv[3]);
		/* an entry is there already: replace it */
		if (rtmsg(s, RTM_DELETE, &dst, &sdl) == -1)
			err(1, "add %s on %s: an entry exists and deleting it failed", argv[2], argv[3]);
		if (rtmsg(s, RTM_ADD, &dst, &sdl) == -1)
			err(1, "add %s on %s after deleting the old entry", argv[2], argv[3]);
		replaced = 1;
	}
	printf("%s proxy ARP for %s on %s%s\n", add ? "added" : "deleted", argv[2], argv[3],
	    replaced ? " (replaced an existing entry)" : "");
	return 0;
}
