/* SPDX-License-Identifier: ISC */
/*
 * test_xengnt.c: the page pools and the teardown notification of the grant
 * device (xengnt.c, patch 0011), as text out of the series
 * (test_xengnt_gen.py).  Review items T-024 and T-042 of 2026-12-23.
 */
#include "kmock.h"

struct xengnt_obj {
	TAILQ_ENTRY(xengnt_obj)	 go_entry;
	int			 go_kind;
	int			 go_flags;
	domid_t			 go_domid;
	u_int			 go_count;
	uint32_t		 go_notify_off;
	uint32_t		 go_notify_port;
	void			**go_pages;
	uint8_t			*go_state;
};
TAILQ_HEAD(xengnt_list, xengnt_obj);
struct mutex		xengnt_mtx = MUTEX_INITIALIZER(IPL_NONE);
struct xengnt_list	xengnt_held = TAILQ_HEAD_INITIALIZER(xengnt_held);
u_int			xengnt_nmap, xengnt_nalloc;
#define VM_PAGE_TO_PHYS(pg)	((paddr_t)(pg))
#define PMAP_DIRECT_MAP(pa)	(pa)
int	xengnt_check_port(struct xengnt_obj *);
int	xengnt_check_notify(struct xengnt_obj *);

#include "xengnt_cut.h"
#include "kmock.c"
#include "ktest.h"

static int
reserve(u_int *counter, u_int n, domid_t peer)
{
#if XENGNT_RESERVE_HAS_PEER
	return (xengnt_reserve(counter, n, peer));
#else
	(void)peer;
	return (xengnt_reserve(counter, n));
#endif
}

/* T-024: the port to signal at teardown is looked at again then; it may be someone else's by now. */
static void
t024_notify_port_is_checked_at_teardown(void)
{
	struct xengnt_obj go;

	kmock_reset();
	memset(&go, 0, sizeof(go));
	go.go_kind = XENGNT_KIND_ALLOC;
	go.go_domid = 3;
	go.go_count = 1;
	go.go_notify_off = XENGNT_NONOTIFY;
	go.go_notify_port = 9;
	kmock_evstatus = EVTCHNSTAT_interdomain;
	kmock_evstatus_dom = 3;
	CHECK(xengnt_check_notify(&go) == 0, "a channel to the peer is refused as notify port");
	xengnt_notify(&go);
	CHECK(kmock_ev_sends == 1, "the peer was not notified (%u)", kmock_ev_sends);

	/* the process closed the port; Xen gave the number to a channel to domain 8 */
	kmock_evstatus_dom = 8;
	xengnt_notify(&go);
	CHECK(kmock_ev_sends == 1, "teardown signalled a port that is now a channel to another domain");
	kmock_evstatus = EVTCHNSTAT_closed;
	xengnt_notify(&go);
	CHECK(kmock_ev_sends == 1, "teardown signalled a closed port");
}

/* T-042: neither a large request nor a peer that never lets go can take every page from the others. */
static void
t042_pools_are_shared(void)
{
	struct xengnt_obj held;
	u_int big = XENGNT_MAXTOTAL / 64;

	kmock_reset();
	/* large requests have filled the pool as far as they may */
	xengnt_nalloc = XENGNT_MAXTOTAL - big;
	(void)reserve(&xengnt_nalloc, big, 1);		/* one more window for domain 1 */
	CHECK(reserve(&xengnt_nalloc, 1, 2) == 0,
	    "a one-page request for another domain gets ENOMEM: large requests took the whole pool");
	CHECK(xengnt_nalloc <= XENGNT_MAXTOTAL, "the pool is over its limit (%u)", xengnt_nalloc);

	/* domain 1 still maps an eighth of the pool in objects we have released */
	xengnt_nalloc = XENGNT_MAXTOTAL / 2;
	memset(&held, 0, sizeof(held));
	held.go_domid = 1;
	held.go_count = XENGNT_MAXTOTAL / 8;
	TAILQ_INSERT_TAIL(&xengnt_held, &held, go_entry);
	CHECK(reserve(&xengnt_nalloc, 1, 1) == ENOMEM, "the peer that holds on to released pages gets more");
	CHECK(reserve(&xengnt_nalloc, 1, 2) == 0, "another peer is refused because of it");
	CHECK(reserve(&xengnt_nmap, 1, 1) == 0, "mapping the holding peer's own pages is refused");
	TAILQ_REMOVE(&xengnt_held, &held, go_entry);
	CHECK(reserve(&xengnt_nalloc, 1, 1) == 0, "the peer let go and is still refused");

	/* the limits themselves */
	xengnt_nalloc = 0;
	CHECK(reserve(&xengnt_nalloc, XENGNT_MAXPAGES, 1) == 0, "the largest request does not fit an empty pool");
	xengnt_nalloc = XENGNT_MAXTOTAL;
	CHECK(reserve(&xengnt_nalloc, 1, 1) == ENOMEM, "a full pool gives pages");
}

int
main(void)
{
	RUN(t024_notify_port_is_checked_at_teardown);
	RUN(t042_pools_are_shared);
	KTEST_END();
}
