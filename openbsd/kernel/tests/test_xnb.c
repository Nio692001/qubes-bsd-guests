/* SPDX-License-Identifier: ISC */
/*
 * test_xnb.c: xnb(4) as the patch series carries it (if_xnb.c out of 0016 and
 * 0018, written by the test runner), against a scripted xenstore and a
 * frontend that breaks the rules.  Review items T-003 to T-006, T-020 to
 * T-023 and T-037 of 2026-12-23.  Only names that the driver had before
 * those fixes are used, so the same test builds against the older series
 * and shows what was wrong there.
 */
#include "kmock.h"
#include KSRC
#include "kmock.c"
#include "ktest.h"

#define BE	"backend/vif/5/0"
#define FE	"/local/domain/5/device/vif/0"

static struct xnb_tx_ring	*txpage;
static struct xnb_rx_ring	*rxpage;

static void	gone(void);

static void
fresh(void)
{
	if (!TAILQ_EMPTY(&xnb_list)) {	/* a case before this one failed half way */
		kmock_xs_err("backend/vif", 0);
		kmock_xs_err("backend/vif/5", 0);
		gone();
	}
	kmock_reset();
	if (txpage == NULL) {
		assert(posix_memalign((void **)&txpage, PAGE_SIZE, PAGE_SIZE) == 0);
		assert(posix_memalign((void **)&rxpage, PAGE_SIZE, PAGE_SIZE) == 0);
	}
	memset(txpage, 0, PAGE_SIZE);
	memset(rxpage, 0, PAGE_SIZE);
	kmock_ring_page[0] = txpage;
	kmock_ring_page[1] = rxpage;
	assert(TAILQ_EMPTY(&xnb_list));
}

/* What dom0's toolstack writes for one vif of domain 5. */
static void
store_backend(int with_frontend)
{
	kmock_xs_dir("backend/vif", "5");
	kmock_xs_dir("backend/vif/5", "0");
	kmock_xs_set(BE "/online", "1");
	if (with_frontend) {
		kmock_xs_set(BE "/frontend", FE);
		kmock_xs_set(BE "/frontend-id", "5");
	}
	kmock_xs_set(FE "/state", "4");
	kmock_xs_set(FE "/tx-ring-ref", "0");
	kmock_xs_set(FE "/rx-ring-ref", "1");
	kmock_xs_set(FE "/event-channel", "9");
	kmock_xs_set(FE "/request-rx-copy", "1");
	kmock_xs_set(FE "/feature-rx-notify", "1");
}

static struct xnb_softc *
connected(void)
{
	struct xnb_softc *sc;

	fresh();
	store_backend(1);
	xnb_scan(NULL);
	sc = TAILQ_FIRST(&xnb_list);
	assert(sc != NULL);
	xnb_fe_changed(sc);
	assert(sc->sc_state == XNB_S_CONNECTED && sc->sc_tx != NULL && sc->sc_rx != NULL);
	kmock_run_tasks(NULL);		/* the first look at the rings */
	kmock_ev_signals = kmock_ev_schedules = 0;
	return (sc);
}

/* Take the backend away for good and let the driver notice. */
static void
gone(void)
{
	kmock_barrier_hook = NULL;
	kmock_dequeue_hook = NULL;
	kmock_xs_dir("backend/vif", "");
	kmock_xs_dir("backend/vif/5", NULL);
	xnb_scan(NULL);
	kmock_run_tasks(NULL);
}

static void
tx_post(struct xnb_softc *sc, uint16_t size, uint16_t offset, uint16_t flags)
{
	struct xnb_tx_req *q;

	q = &sc->sc_tx->txr_desc[sc->sc_tx->txr_hdr.r_req_prod & XNB_RING_MASK].txd_req;
	q->txq_gref = 100;
	q->txq_offset = offset;
	q->txq_flags = flags;
	q->txq_id = (uint16_t)sc->sc_tx->txr_hdr.r_req_prod;
	q->txq_size = size;
	sc->sc_tx->txr_hdr.r_req_prod++;
}

/* T-003: a xenstore listing that fails says nothing about who is gone. */
static void
t003_scan_keeps_instances_on_listing_errors(void)
{
	struct xnb_softc *sc = connected();
	unsigned armed;

	armed = kmock_timeouts_armed;
	kmock_xs_err("backend/vif", EIO);
	xnb_scan(NULL);
	CHECK(TAILQ_FIRST(&xnb_list) == sc && sc->sc_state == XNB_S_CONNECTED,
	    "a failed listing of backend/vif destroyed the live interface");
	CHECK(kmock_timeouts_armed > armed, "no scan was scheduled after the failed listing");
	kmock_xs_err("backend/vif", 0);
	if (TAILQ_EMPTY(&xnb_list)) {	/* destroyed above: nothing more to look at */
		return;
	}

	kmock_xs_err("backend/vif/5", EIO);
	xnb_scan(NULL);
	CHECK(TAILQ_FIRST(&xnb_list) == sc && sc->sc_state == XNB_S_CONNECTED,
	    "a failed listing of the domain's directory destroyed its interface");
	kmock_xs_err("backend/vif/5", 0);
	if (TAILQ_EMPTY(&xnb_list))
		return;

	/* A directory that is not there is an answer: the interface goes. */
	gone();
	CHECK(kmock_ev_closes == 1 && kmock_ring_unmapped == 2, "confirmed absence did not tear the interface down");
}

/* T-022: the frontend entry may be written after the directory is first seen. */
static void
t022_incomplete_backend_is_set_up_by_a_later_scan(void)
{
	struct xnb_softc *sc;

	fresh();
	store_backend(0);
	xnb_scan(NULL);
	sc = TAILQ_FIRST(&xnb_list);
	CHECK(sc != NULL && sc->sc_state != XNB_S_CONNECTED, "an instance without a frontend entry");
	/* now the toolstack writes the rest; that is a watch event, a scan */
	kmock_xs_set(BE "/frontend", FE);
	kmock_xs_set(BE "/frontend-id", "5");
	xnb_scan(NULL);
	sc = TAILQ_FIRST(&xnb_list);
	if (sc != NULL)
		xnb_fe_changed(sc);
	CHECK(sc != NULL && sc->sc_state == XNB_S_CONNECTED,
	    "the instance never connected once its frontend entry was there");
	CHECK(kmock_watches == 3, "watches: %u, want the scan's and the instance's two, once", kmock_watches);
	xnb_scan(NULL);
	CHECK(kmock_watches == 3, "a further scan registered watches again (%u)", kmock_watches);
	gone();
}

/* T-004: a removal armed by online=0 must not hit a backend that is online again. */
static void
t004_stale_removal_spares_a_reactivated_backend(void)
{
	struct xnb_softc *sc = connected();

	kmock_xs_set(BE "/online", "0");
	xnb_be_changed(sc);
	CHECK(sc->sc_rmtmo.armed, "online=0 did not arm the removal");
	kmock_xs_set(BE "/online", "1");
	xnb_be_changed(sc);
	/* the timer, if it still fires, and a task that was already on its way */
	kmock_fire(&sc->sc_rmtmo);
	kmock_run_tasks(systq);
	xnb_rm_task(sc);
	CHECK(kmock_xs_rm == 0 && kmock_xs_get(BE "/online") != NULL,
	    "the stale removal deleted the directory of a backend that is online again");

	/* and a removal that is still wanted does happen */
	kmock_xs_set(BE "/online", "0");
	xnb_be_changed(sc);
	kmock_fire(&sc->sc_rmtmo);
	kmock_run_tasks(systq);
	CHECK(kmock_xs_rm == 1, "an offline backend's directory was not removed (%u)", kmock_xs_rm);
	gone();
}

/* T-006: a fatal request in a batch must not leak the packets staged before it. */
static void
t006_fatal_request_frees_the_staged_batch(void)
{
	struct xnb_softc *sc = connected();
	long before = kmock_mbufs;
	int i;

	for (i = 0; i < 31; i++)
		tx_post(sc, 64, 0, 0);
	tx_post(sc, 64, 0, NETTXF_more_data);
	xnb_txeof(sc);
	CHECK(sc->sc_fatal, "an unsupported flag was not fatal");
	CHECK(kmock_mbufs == before, "%ld packet buffers leaked", kmock_mbufs - before);
	kmock_run_tasks(NULL);
	gone();
}

/* T-023: a ring of nothing but malformed requests ends, it is not answered for ever. */
static void
t023_flood_of_bad_sizes_is_cut_off(void)
{
	struct xnb_softc *sc = connected();
	int i, sent = 0;

	while (sent < 1000 && !sc->sc_fatal) {
		for (i = 0; i < 100; i++, sent++)
			tx_post(sc, 0, 0, 0);
		xnb_txeof(sc);
	}
	CHECK(sc->sc_fatal, "1000 requests of size 0 in a row and the frontend is still served");
	kmock_run_tasks(NULL);
	gone();

	sc = connected();
	tx_post(sc, 64, 0, 0);
	xnb_txeof(sc);
	CHECK(!sc->sc_fatal && kmock_input_pkts == 1, "a good packet was not taken");
	tx_post(sc, 64, PAGE_SIZE - 10, 0);
	xnb_txeof(sc);
	CHECK(sc->sc_fatal, "a request that crosses its page was not fatal");
	kmock_run_tasks(NULL);
	gone();
}

/* T-037: whether an event is due follows our own record, not what the frontend wrote to the ring. */
static void
t037_push_uses_private_response_producer(void)
{
	struct xnb_softc *sc = connected();

	sc->sc_tx->txr_hdr.r_rsp_event = 1;	/* the frontend asks for an event at response 1 */
	tx_post(sc, 64, 0, 0);
	sc->sc_tx->txr_hdr.r_rsp_prod = 1;	/* and claims that response was pushed already */
	xnb_txeof(sc);
	CHECK(kmock_ev_signals == 1, "the event for the first response was not sent (%u): the old producer was read back from the shared ring",
	    kmock_ev_signals);
	CHECK(kmock_weakbarriers == 0, "membar_sync() used: no barrier on a single-processor kernel (%u)", kmock_weakbarriers);
	gone();
}

static struct mbuf *
frame(int len, uint16_t ethertype)
{
	struct mbuf *m = kmock_mclgetl(len);
	struct ether_header *eh;

	memset(m->m_data, 0x5a, len);
	m->m_len = m->m_pkthdr.len = len;
	eh = mtod(m, struct ether_header *);
	eh->ether_type = htons(ethertype);
	return (m);
}

/* T-020: csum_blank is completed inside the IP payload of a real IP packet, or not at all. */
static void
t020_csum_blank_bounds(void)
{
	struct mbuf *m;
	struct ip *ip;
	struct ip6_hdr *ip6;
	unsigned char pad[46];

	fresh();
	/* 60-byte frame, IPv4, header only: the TCP checksum field would be in the padding */
	m = frame(60, ETHERTYPE_IP);
	ip = (struct ip *)(m->m_data + ETHER_HDR_LEN);
	memset(ip, 0, sizeof(*ip));
	ip->ip_v = 4; ip->ip_hl = 5; ip->ip_len = htons(20); ip->ip_p = IPPROTO_TCP;
	memcpy(pad, m->m_data + ETHER_HDR_LEN + 20, 26);
	CHECK(xnb_csum(m) == -1, "IPv4 with no payload: a checksum was completed in the frame's padding");
	CHECK(memcmp(pad, m->m_data + ETHER_HDR_LEN + 20, 26) == 0, "bytes after the IP packet were written");
	m_freem(m);

	m = frame(70, ETHERTYPE_IPV6);
	ip6 = (struct ip6_hdr *)(m->m_data + ETHER_HDR_LEN);
	memset(ip6, 0, sizeof(*ip6));
	ip6->ip6_vfc = 0x60; ip6->ip6_plen = htons(4); ip6->ip6_nxt = IPPROTO_UDP;
	CHECK(xnb_csum(m) == -1, "IPv6 with 4 payload bytes: shorter than a UDP header, yet completed");
	m_freem(m);

	m = frame(64, ETHERTYPE_VLAN);
	CHECK(xnb_csum(m) == -1, "csum_blank on a VLAN frame was passed on unchecked");
	m_freem(m);

	m = frame(60, ETHERTYPE_IP);
	ip = (struct ip *)(m->m_data + ETHER_HDR_LEN);
	memset(ip, 0, sizeof(*ip));
	ip->ip_v = 6; ip->ip_hl = 5; ip->ip_len = htons(40); ip->ip_p = IPPROTO_TCP;
	CHECK(xnb_csum(m) == -1, "an IPv4 ethertype with version 6 inside was accepted");
	m_freem(m);

	/* and a packet that is in order still gets its checksum */
	m = frame(60, ETHERTYPE_IP);
	ip = (struct ip *)(m->m_data + ETHER_HDR_LEN);
	memset(ip, 0, sizeof(*ip));
	ip->ip_v = 4; ip->ip_hl = 5; ip->ip_len = htons(40); ip->ip_p = IPPROTO_TCP;
	CHECK(xnb_csum(m) == 0, "a well-formed IPv4/TCP packet was refused");
	CHECK(*(uint16_t *)(m->m_data + ETHER_HDR_LEN + 20 + offsetof(struct tcphdr, th_sum)) == 0x1234,
	    "its checksum was not written");
	m_freem(m);
	CHECK(kmock_mbufs == 0, "test leak");
}

static void
corrupt_rx_ring(struct ifqueue *ifq)
{
	struct xnb_softc *sc = ifq->ifq_if->if_softc;

	sc->sc_rx->rxr_hdr.r_req_prod = sc->sc_rx_cons + 5000;
}

/* T-021: once the frontend broke the rules nothing more is copied to it or written to its ring. */
static void
t021_fatal_in_receive_path_flushes_nothing(void)
{
	struct xnb_softc *sc = connected();
	struct ifqueue *ifq = &sc->sc_ac.ac_if.if_snd;

	sc->sc_rx->rxr_hdr.r_req_prod = 8;
	kmock_ifq_put(ifq, frame(100, ETHERTYPE_IP));
	kmock_ifq_put(ifq, frame(100, ETHERTYPE_IP));
	kmock_dequeue_hook = corrupt_rx_ring;	/* after the first packet is taken */
	ifq_start(ifq);
	CHECK(sc->sc_fatal, "a wild receive ring index was not fatal");
	CHECK(kmock_gcopy_calls == 0, "packets were copied to the frontend after it broke the ring (%u calls)", kmock_gcopy_calls);
	CHECK(sc->sc_rx->rxr_hdr.r_rsp_prod == 0, "responses were pushed to the frontend after it broke the ring");
	CHECK(kmock_mbufs == 0, "%ld packets left behind", kmock_mbufs);
	kmock_run_tasks(NULL);
	gone();
}

static void
keep_rx_buffers(struct ifqueue *ifq)
{
	struct xnb_softc *sc = ifq->ifq_if->if_softc;

	sc->sc_rx->rxr_hdr.r_req_prod = sc->sc_rx_cons + 10;
}

/* T-021: a pass that ends on its budget with packets still queued must be continued. */
static void
t021_budget_end_restarts_the_queue(void)
{
	struct xnb_softc *sc = connected();
	struct ifqueue *ifq = &sc->sc_ac.ac_if.if_snd;
	int i;

	for (i = 0; i < 300; i++)
		kmock_ifq_put(ifq, frame(100, ETHERTYPE_IP));
	sc->sc_rx->rxr_hdr.r_req_prod = 10;
	kmock_dequeue_hook = keep_rx_buffers;	/* the frontend keeps posting buffers */
	ifq_start(ifq);
	CHECK(!ifq_empty(ifq), "the pass had no budget");
	CHECK(kmock_task_queued(&sc->sc_starttask),
	    "%d packets wait and nothing starts the queue again", ifq->q.n);
	kmock_dequeue_hook = NULL;
	gone();
	CHECK(kmock_mbufs == 0, "%ld packets left behind", kmock_mbufs);
}

static void
send_meanwhile(struct ifqueue *ifq)
{
	ifq_start(ifq);
}

/* T-005: nothing signals or schedules the event channel once it has been closed. */
static void
t005_no_event_channel_use_after_close(void)
{
	struct xnb_softc *sc = connected();
	struct ifqueue *ifq = &sc->sc_ac.ac_if.if_snd;

	sc->sc_rx->rxr_hdr.r_req_prod = 8;
	sc->sc_rx->rxr_hdr.r_rsp_event = 1;
	kmock_ifq_put(ifq, frame(100, ETHERTYPE_IP));
	/* the stack sends on another CPU while the disconnect waits in its barrier */
	kmock_barrier_hook = send_meanwhile;
	kmock_xs_set(FE "/state", "5");
	xnb_fe_changed(sc);
	CHECK(kmock_ev_closes == 1, "the frontend closing did not close the event channel");
	CHECK(kmock_ev_after_close == 0,
	    "%u signals or schedules on the event channel after it was closed", kmock_ev_after_close);
	/* and a sender that comes later still finds nothing to do */
	kmock_barrier_hook = NULL;
	kmock_ifq_put(ifq, frame(100, ETHERTYPE_IP));
	ifq_start(ifq);
	CHECK(kmock_ev_after_close == 0, "a later send used the closed event channel");
	gone();
	CHECK(kmock_mbufs == 0, "%ld packets left behind", kmock_mbufs);
}

/* The instance is freed whole, and a task queued for it is done before that. */
static void
t021_destroy_leaves_nothing(void)
{
	struct xnb_softc *sc = connected();
	long allocs = kmock_allocs;

	tx_post(sc, 64, 0, NETTXF_extra_info);
	xnb_txeof(sc);			/* queues the fatal task */
	kmock_xs_dir("backend/vif", "");
	kmock_xs_dir("backend/vif/5", NULL);
	xnb_scan(NULL);			/* destroys before the task ran */
	CHECK(TAILQ_EMPTY(&xnb_list) && kmock_allocs == allocs - 1, "the instance was not freed");
	CHECK(kmock_run_tasks(systq) == 0, "a task for the freed instance was still queued");
	CHECK(kmock_watches == 1, "watches left behind: %u", kmock_watches);
}

int
main(void)
{
	xnbattach(1);
	RUN(t003_scan_keeps_instances_on_listing_errors);
	RUN(t022_incomplete_backend_is_set_up_by_a_later_scan);
	RUN(t004_stale_removal_spares_a_reactivated_backend);
	RUN(t006_fatal_request_frees_the_staged_batch);
	RUN(t023_flood_of_bad_sizes_is_cut_off);
	RUN(t037_push_uses_private_response_producer);
	RUN(t020_csum_blank_bounds);
	RUN(t021_fatal_in_receive_path_flushes_nothing);
	RUN(t021_budget_end_restarts_the_queue);
	RUN(t005_no_event_channel_use_after_close);
	RUN(t021_destroy_leaves_nothing);
	KTEST_END();
}
