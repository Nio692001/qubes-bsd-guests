/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 3: OpenBSD xnb(4) Xen netback TX/RX ring and xnb_csum() fuzzer.
 *
 * Faithfully extracts the ring structures, xnb_txeof(), xnb_txrsp(),
 * xnb_txpush(), xnb_csum(), xnb_rxops(), xnb_rxflush(), xnb_rxpush(),
 * xnb_qstart(), xnb_fatal(), and xnb_txkick() from OpenBSD kernel patches
 * 0016-xnb-new-Xen-netback-driver-grant-copy-only-and-its-k.patch and
 * 0018-xnb-tree-t9-re-attach-and-hardening.patch.
 *
 * Builds under both ASan+UBSan (libFuzzer) and TSan (standalone runner with
 * concurrent hostile frontend ring mutator thread).
 */
#include <arpa/inet.h>
#include <assert.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sched.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "fuzz_util.h"

/* ---- OpenBSD / Xen constants and types ---- */
#define PAGE_SIZE             4096U
#define PAGE_MASK             (PAGE_SIZE - 1U)
#define ETHER_HDR_LEN         14U
#define ETHER_VLAN_ENCAP_LEN  4U
#define ETHERMTU              1500U
#define ETHER_ALIGN           2U
#define ETHERTYPE_IP          0x0800
#define ETHERTYPE_IPV6        0x86DD
#define IP_MF                 0x2000
#define IP_OFFMASK            0x1fff

#define XNB_RING              256U
#define XNB_RING_MASK         (XNB_RING - 1U)
#define XNB_TX_BATCH          32U
#define XNB_TX_BUDGET         256U
#define XNB_TX_MAXERR         256U
#define XNB_RX_BUDGET         256U
#define XNB_RX_BATCH          32U
#define XNB_RX_PKTOPS         32U
#define XNB_RX_OPS            (XNB_RX_BATCH * 4U)
#define XNB_TX_KICK           64U
#define XNB_MTU               ETHERMTU

#define NETTXF_csum_blank     (1U << 0)
#define NETTXF_data_validated (1U << 1)
#define NETTXF_more_data      (1U << 2)
#define NETTXF_extra_info     (1U << 3)
#define NETIF_RSP_DROPPED     (-2)
#define NETIF_RSP_ERROR       (-1)
#define NETIF_RSP_OKAY        0

#define GNTTABOP_copy         5
#define GNTCOPY_source_gref   (1U << 0)
#define GNTCOPY_dest_gref     (1U << 1)
#define GNTST_okay            0
#define DOMID_SELF            0x7ff0U

#define MIN_U(a, b) ((a) < (b) ? (a) : (b))
#define NITEMS(a)   (sizeof(a) / sizeof((a)[0]))

typedef uint16_t domid_t;
typedef uint32_t grant_ref_t;
typedef uint64_t xen_pfn_t;
typedef uintptr_t vaddr_t;
typedef uintptr_t paddr_t;

struct xnb_tx_req {
	uint32_t txq_gref;
	uint16_t txq_offset;
	uint16_t txq_flags;
	uint16_t txq_id;
	uint16_t txq_size;
};

struct xnb_tx_rsp {
	uint16_t txp_id;
	int16_t  txp_status;
};

union xnb_tx_desc {
	struct xnb_tx_req txd_req;
	struct xnb_tx_rsp txd_rsp;
};

struct xnb_rx_req {
	uint16_t rxq_id;
	uint16_t rxq_pad;
	uint32_t rxq_gref;
};

struct xnb_rx_rsp {
	uint16_t rxp_id;
	uint16_t rxp_offset;
	uint16_t rxp_flags;
	int16_t  rxp_status;
};

union xnb_rx_desc {
	struct xnb_rx_req rxd_req;
	struct xnb_rx_rsp rxd_rsp;
};

struct xnb_ring_hdr {
	volatile uint32_t r_req_prod;
	volatile uint32_t r_req_event;
	volatile uint32_t r_rsp_prod;
	volatile uint32_t r_rsp_event;
	uint32_t          r_reserved[12];
};

struct xnb_tx_ring {
	struct xnb_ring_hdr txr_hdr;
	union xnb_tx_desc   txr_desc[XNB_RING];
};

struct xnb_rx_ring {
	struct xnb_ring_hdr rxr_hdr;
	union xnb_rx_desc   rxr_desc[XNB_RING];
};

_Static_assert(sizeof(union xnb_tx_desc) == 12, "tx desc size");
_Static_assert(sizeof(union xnb_rx_desc) == 8, "rx desc size");
_Static_assert(sizeof(struct xnb_tx_ring) <= PAGE_SIZE, "tx ring fits page");
_Static_assert(sizeof(struct xnb_rx_ring) <= PAGE_SIZE, "rx ring fits page");

struct gnttab_copy_ptr {
	union {
		grant_ref_t ref;
		xen_pfn_t   gmfn;
	} u;
	domid_t  domid;
	uint16_t offset;
};

struct gnttab_copy {
	struct gnttab_copy_ptr source;
	struct gnttab_copy_ptr dest;
	uint16_t len;
	uint16_t flags;
	int16_t  status;
};

/* Minimal wire protocol headers for xnb_csum() */
struct xnb_ether_header {
	uint8_t  ether_dhost[6];
	uint8_t  ether_shost[6];
	uint16_t ether_type;
} __attribute__((packed));

struct xnb_ip {
	uint8_t  ip_vhl; /* low 4 bits = ip_hl on little-endian */
	uint8_t  ip_tos;
	uint16_t ip_len;
	uint16_t ip_id;
	uint16_t ip_off;
	uint8_t  ip_ttl;
	uint8_t  ip_p;
	uint16_t ip_sum;
	uint32_t ip_src;
	uint32_t ip_dst;
} __attribute__((packed));

struct xnb_ip6_hdr {
	uint32_t ip6_flow;
	uint16_t ip6_plen;
	uint8_t  ip6_nxt;
	uint8_t  ip6_hlim;
	uint8_t  ip6_src[16];
	uint8_t  ip6_dst[16];
} __attribute__((packed));

struct xnb_tcphdr {
	uint16_t th_sport, th_dport;
	uint32_t th_seq, th_ack;
	uint8_t  th_x2off, th_flags;
	uint16_t th_win;
	uint16_t th_sum;
	uint16_t th_urp;
} __attribute__((packed));

struct xnb_udphdr {
	uint16_t uh_sport, uh_dport;
	uint16_t uh_ulen;
	uint16_t uh_sum;
} __attribute__((packed));

/* ---- Host mbuf / queue / hypercall mocks ---- */
struct mock_mbuf {
	uint8_t          *m_buf;     /* exact-size backing allocation */
	uint8_t          *m_data;
	size_t            m_cap;
	uint32_t          m_len;
	struct {
		uint32_t len;
	} m_pkthdr;
	struct mock_mbuf *m_next;
	struct mock_mbuf *m_nextpkt;
};

struct mock_mbuf_list {
	struct mock_mbuf *head;
	struct mock_mbuf *tail;
	unsigned int      count;
};

struct mock_ifnet {
	uint64_t if_ierrors;
	uint64_t if_iqdrops;
	uint64_t if_opackets;
	uint64_t if_oerrors;
};

struct xnb_txpkt {
	struct mock_mbuf *tp_m;
	uint16_t          tp_id;
	uint16_t          tp_flags;
	uint16_t          tp_size;
	unsigned int      tp_op;
	unsigned int      tp_nops;
};

struct xnb_rxpkt {
	struct mock_mbuf *rp_m;
	uint16_t          rp_id;
	int               rp_len;
	unsigned int      rp_op;
	unsigned int      rp_nops;
};

struct xnb_softc {
	struct mock_ifnet   sc_if;
	domid_t             sc_fedom;
	volatile unsigned int sc_fatal;
	const char         *sc_why;
	int                 sc_closing;

	pthread_mutex_t     sc_txmtx;
	struct xnb_tx_ring *sc_tx;
	uint32_t            sc_tx_cons;
	uint32_t            sc_tx_rsp;
	uint32_t            sc_tx_pushed;
	unsigned int        sc_tx_errs;
	struct gnttab_copy  sc_txops[XNB_TX_BATCH * 2];
	struct xnb_txpkt    sc_txpkt[XNB_TX_BATCH];

	pthread_mutex_t     sc_rxmtx;
	struct xnb_rx_ring *sc_rx;
	uint32_t            sc_rx_cons;
	uint32_t            sc_rx_rsp;
	uint32_t            sc_rx_pushed;
	struct gnttab_copy  sc_rxops[XNB_RX_OPS];
	struct xnb_rxpkt    sc_rxpkt[XNB_RX_BATCH];

	/* Mock harness instrumentation */
	struct mock_mbuf_list sc_ifq;
	uint8_t             fe_page[PAGE_SIZE];
	int                 inject_copy_fail_mask;
	int                 inject_alloc_fail_mask;
	unsigned int        alloc_calls;
	unsigned int        intr_signals;
	unsigned int        intr_schedules;
	unsigned int        ring_writes_after_fatal;
	uint32_t            shadow_tx_rsp_prod;
	uint32_t            shadow_rx_rsp_prod;
};

static int mbuf_live;

static struct mock_mbuf *mock_mclgetl(struct xnb_softc *sc, uint32_t cap)
{
	sc->alloc_calls++;
	if (sc->inject_alloc_fail_mask &&
	    (sc->alloc_calls % (unsigned int)sc->inject_alloc_fail_mask) == 0)
		return NULL;
	struct mock_mbuf *m = calloc(1, sizeof(*m));
	if (!m)
		return NULL;
	m->m_buf = malloc(cap ? cap : 1);
	if (!m->m_buf) {
		free(m);
		return NULL;
	}
	memset(m->m_buf, 0xA5, cap);
	m->m_data = m->m_buf;
	m->m_cap = cap;
	__atomic_add_fetch(&mbuf_live, 1, __ATOMIC_RELAXED);
	return m;
}

static void mock_m_freem(struct mock_mbuf *m)
{
	while (m != NULL) {
		struct mock_mbuf *next = m->m_next;
		free(m->m_buf);
		free(m);
		__atomic_sub_fetch(&mbuf_live, 1, __ATOMIC_RELAXED);
		m = next;
	}
}

static void ml_enqueue(struct mock_mbuf_list *ml, struct mock_mbuf *m)
{
	m->m_nextpkt = NULL;
	if (ml->tail)
		ml->tail->m_nextpkt = m;
	else
		ml->head = m;
	ml->tail = m;
	ml->count++;
}

static struct mock_mbuf *ml_dequeue(struct mock_mbuf_list *ml)
{
	struct mock_mbuf *m = ml->head;

	if (!m)
		return NULL;
	ml->head = m->m_nextpkt;
	if (!ml->head)
		ml->tail = NULL;
	m->m_nextpkt = NULL;
	ml->count--;
	return m;
}

static void ml_drain_free(struct mock_mbuf_list *ml)
{
	struct mock_mbuf *m;

	while ((m = ml_dequeue(ml)) != NULL)
		mock_m_freem(m);
}

static inline void membar_consumer(void) { __atomic_thread_fence(__ATOMIC_ACQUIRE); }
static inline void membar_producer(void) { __atomic_thread_fence(__ATOMIC_RELEASE); }
static inline void membar_sync(void)     { __atomic_thread_fence(__ATOMIC_SEQ_CST); }

static inline uint32_t ring_load_u32(const volatile uint32_t *p)
{
	return __atomic_load_n(p, __ATOMIC_RELAXED);
}

static inline void ring_store_u32(volatile uint32_t *p, uint32_t v)
{
	__atomic_store_n(p, v, __ATOMIC_RELAXED);
}

static inline void ring_store_u16(uint16_t *p, uint16_t v)
{
	__atomic_store_n(p, v, __ATOMIC_RELAXED);
}

static inline struct xnb_tx_req ring_load_txreq(const struct xnb_tx_req *p)
{
	struct xnb_tx_req r;

	r.txq_gref = __atomic_load_n(&p->txq_gref, __ATOMIC_RELAXED);
	r.txq_offset = __atomic_load_n(&p->txq_offset, __ATOMIC_RELAXED);
	r.txq_flags = __atomic_load_n(&p->txq_flags, __ATOMIC_RELAXED);
	r.txq_id = __atomic_load_n(&p->txq_id, __ATOMIC_RELAXED);
	r.txq_size = __atomic_load_n(&p->txq_size, __ATOMIC_RELAXED);
	return r;
}

static inline struct xnb_rx_req ring_load_rxreq(const struct xnb_rx_req *p)
{
	struct xnb_rx_req r;

	r.rxq_id = __atomic_load_n(&p->rxq_id, __ATOMIC_RELAXED);
	r.rxq_pad = __atomic_load_n(&p->rxq_pad, __ATOMIC_RELAXED);
	r.rxq_gref = __atomic_load_n(&p->rxq_gref, __ATOMIC_RELAXED);
	return r;
}

static inline void ring_store_txrsp(struct xnb_tx_rsp *p, uint16_t id, int16_t status)
{
	__atomic_store_n(&p->txp_id, id, __ATOMIC_RELAXED);
	__atomic_store_n(&p->txp_status, status, __ATOMIC_RELAXED);
}

static inline void ring_store_rxrsp(struct xnb_rx_rsp *p, uint16_t id,
    uint16_t off, uint16_t flags, int16_t status)
{
	__atomic_store_n(&p->rxp_id, id, __ATOMIC_RELAXED);
	__atomic_store_n(&p->rxp_offset, off, __ATOMIC_RELAXED);
	__atomic_store_n(&p->rxp_flags, flags, __ATOMIC_RELAXED);
	__atomic_store_n(&p->rxp_status, status, __ATOMIC_RELAXED);
}

static inline unsigned int load_fatal(const struct xnb_softc *sc)
{
	return __atomic_load_n(&sc->sc_fatal, __ATOMIC_ACQUIRE);
}

static int xnb_kpa(vaddr_t va, paddr_t *pa)
{
	*pa = (paddr_t)va;
	return 0;
}

static void xnb_fatal(struct xnb_softc *sc, const char *why)
{
	unsigned int expected = 0;

	if (!__atomic_compare_exchange_n(&sc->sc_fatal, &expected, 1, 0,
	    __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
		return;
	sc->sc_why = why;
}

static uint16_t mock_cksum(struct mock_mbuf *m, uint32_t hlen, uint32_t plen)
{
	/* Verify the checksum helper stays strictly within m->m_len. */
	if (hlen + plen > m->m_len)
		FUZZ_BUG("xnb_cksum_oob",
		    "cksum hlen=%u + plen=%u > m_len=%u", hlen, plen, m->m_len);
	uint32_t acc = 0;

	for (uint32_t i = hlen; i < hlen + plen; i++)
		acc += m->m_data[i];
	return (uint16_t)(~(acc & 0xffffU));
}

static int mock_gnttab_copy(struct xnb_softc *sc, struct gnttab_copy *ops,
    unsigned int nops)
{
	for (unsigned int i = 0; i < nops; i++) {
		struct gnttab_copy *op = &ops[i];

		if (sc->inject_copy_fail_mask &&
		    ((i + 1) % (unsigned int)sc->inject_copy_fail_mask) == 0) {
			op->status = -1;
			continue;
		}
		if (op->flags == GNTCOPY_source_gref) {
			if ((uint32_t)op->source.offset + op->len > PAGE_SIZE)
				FUZZ_BUG("xnb_tx_gntcopy_src_oob",
				    "TX copy src off=%u len=%u > PAGE_SIZE",
				    op->source.offset, op->len);
			uint8_t *dst = (uint8_t *)(uintptr_t)((op->dest.u.gmfn << 12) |
			    op->dest.offset);
			memcpy(dst, sc->fe_page + op->source.offset, op->len);
			op->status = GNTST_okay;
		} else if (op->flags == GNTCOPY_dest_gref) {
			if ((uint32_t)op->dest.offset + op->len > PAGE_SIZE)
				FUZZ_BUG("xnb_rx_gntcopy_dst_oob",
				    "RX copy dst off=%u len=%u > PAGE_SIZE",
				    op->dest.offset, op->len);
			const uint8_t *src = (const uint8_t *)(uintptr_t)((op->source.u.gmfn << 12) |
			    op->source.offset);
			memcpy(sc->fe_page + op->dest.offset, src, op->len);
			op->status = GNTST_okay;
		} else {
			op->status = -1;
		}
	}
	return 0;
}

/* ---- Faithfully extracted OpenBSD if_xnb.c (0016 + 0018) ---- */

static void xnb_txrsp(struct xnb_softc *sc, uint16_t id, int16_t status)
{
	union xnb_tx_desc *txd;

	if (load_fatal(sc))
		sc->ring_writes_after_fatal++;
	txd = &sc->sc_tx->txr_desc[sc->sc_tx_rsp & XNB_RING_MASK];
	ring_store_txrsp(&txd->txd_rsp, id, status);
	sc->sc_tx_rsp++;
}

static void xnb_txpush(struct xnb_softc *sc)
{
	struct xnb_ring_hdr *h = &sc->sc_tx->txr_hdr;
	uint32_t old = sc->sc_tx_pushed, new = sc->sc_tx_rsp;

	if (old == new)
		return;
	if (load_fatal(sc))
		sc->ring_writes_after_fatal++;
	membar_producer();
	ring_store_u32(&h->r_rsp_prod, new);
	sc->sc_tx_pushed = new;
	membar_sync();
	if ((uint32_t)(new - ring_load_u32(&h->r_rsp_event)) < (uint32_t)(new - old))
		sc->intr_signals++;
}

/* OpenBSD if_xnb.c (patch 0016) */
static int xnb_csum(struct mock_mbuf *m)
{
	struct xnb_ether_header *eh;
	struct xnb_ip *ip;
	struct xnb_ip6_hdr *ip6;
	unsigned int off = ETHER_HDR_LEN, hlen, plen, proto, csoff;
	uint16_t sum;

	if (m->m_len < ETHER_HDR_LEN)
		return -1;
	eh = (struct xnb_ether_header *)m->m_data;
	switch (ntohs(eh->ether_type)) {
	case ETHERTYPE_IP:
		if (m->m_len < off + sizeof(*ip))
			return -1;
		ip = (struct xnb_ip *)(m->m_data + off);
		hlen = (unsigned int)(ip->ip_vhl & 0x0fU) << 2;
		plen = ntohs(ip->ip_len);
		if ((ip->ip_vhl >> 4) != 4 || hlen < sizeof(*ip) || plen < hlen ||
		    off + plen > m->m_pkthdr.len ||
		    (ip->ip_off & htons(IP_MF | IP_OFFMASK)))
			return -1;
		proto = ip->ip_p;
		plen -= hlen;
		break;
	case ETHERTYPE_IPV6:
		if (m->m_len < off + sizeof(*ip6))
			return -1;
		ip6 = (struct xnb_ip6_hdr *)(m->m_data + off);
		hlen = sizeof(*ip6);
		plen = ntohs(ip6->ip6_plen);
		if ((((const uint8_t *)&ip6->ip6_flow)[0] & 0xf0U) != 0x60U ||
		    off + hlen + plen > m->m_pkthdr.len)
			return -1;
		proto = ip6->ip6_nxt;
		break;
	default:
		return -1;
	}
	if (proto == IPPROTO_TCP) {
		if (plen < sizeof(struct xnb_tcphdr))
			return -1;
		csoff = off + hlen + offsetof(struct xnb_tcphdr, th_sum);
	} else if (proto == IPPROTO_UDP) {
		if (plen < sizeof(struct xnb_udphdr))
			return -1;
		csoff = off + hlen + offsetof(struct xnb_udphdr, uh_sum);
	} else {
		return -1;
	}
	if (csoff + sizeof(sum) > off + hlen + plen ||
	    csoff + sizeof(sum) > m->m_len)
		return -1;

	uint16_t zero = 0;
	memcpy(m->m_data + csoff, &zero, sizeof(zero));

	m->m_data += off;
	m->m_len -= off;
	m->m_pkthdr.len -= off;
	sum = mock_cksum(m, hlen, plen);
	m->m_data -= off;
	m->m_len += off;
	m->m_pkthdr.len += off;
	if (proto == IPPROTO_UDP && sum == 0)
		sum = 0xffff;
	memcpy(m->m_data + csoff, &sum, sizeof(sum));
	return 0;
}

/* OpenBSD if_xnb.c (patches 0016 + 0018) */
static void xnb_txeof(struct xnb_softc *sc)
{
	struct mock_ifnet *ifp = &sc->sc_if;
	struct mock_mbuf_list ml = { NULL, NULL, 0 };
	struct xnb_tx_req req;
	struct xnb_txpkt *tp;
	struct gnttab_copy *op;
	struct mock_mbuf *m;
	uint32_t prod;
	paddr_t pa;
	unsigned int budget = XNB_TX_BUDGET, npkt = 0, nops, i, k, chunk, done;
	int ok, more = 0, rv;

	pthread_mutex_lock(&sc->sc_txmtx);
	if (sc->sc_tx == NULL || load_fatal(sc) || sc->sc_closing)
		goto out;

	for (;;) {
		prod = ring_load_u32(&sc->sc_tx->txr_hdr.r_req_prod);
		membar_consumer();
		if ((uint32_t)(prod - sc->sc_tx_cons) > XNB_RING) {
			xnb_fatal(sc, "transmit ring index out of range");
			goto out;
		}
		npkt = nops = 0;
		while (sc->sc_tx_cons != prod && npkt < XNB_TX_BATCH &&
		    budget > 0) {
			req = ring_load_txreq(&sc->sc_tx->txr_desc[sc->sc_tx_cons &
			    XNB_RING_MASK].txd_req);
			sc->sc_tx_cons++;
			budget--;
			if (req.txq_flags & (NETTXF_more_data |
			    NETTXF_extra_info)) {
				xnb_fatal(sc, "unsupported transmit flags");
				goto out;
			}
			if ((unsigned int)req.txq_offset + req.txq_size > PAGE_SIZE) {
				xnb_fatal(sc, "transmit request crosses its page");
				goto out;
			}
			if (req.txq_size < ETHER_HDR_LEN ||
			    req.txq_size > XNB_MTU + ETHER_HDR_LEN +
			    ETHER_VLAN_ENCAP_LEN) {
				ifp->if_ierrors++;
				xnb_txrsp(sc, req.txq_id, NETIF_RSP_ERROR);
				if (++sc->sc_tx_errs >= XNB_TX_MAXERR) {
					xnb_fatal(sc, "too many bad transmit requests");
					goto out;
				}
				continue;
			}
			m = mock_mclgetl(sc, (uint32_t)req.txq_size + ETHER_ALIGN);
			if (m == NULL) {
				ifp->if_iqdrops++;
				xnb_txrsp(sc, req.txq_id, NETIF_RSP_DROPPED);
				continue;
			}
			m->m_data += ETHER_ALIGN;
			tp = &sc->sc_txpkt[npkt++];
			tp->tp_m = m;
			tp->tp_id = req.txq_id;
			tp->tp_flags = req.txq_flags;
			tp->tp_size = req.txq_size;
			tp->tp_op = nops;
			tp->tp_nops = 0;
			for (done = 0; done < req.txq_size; done += chunk) {
				vaddr_t va = (vaddr_t)(m->m_data + done);

				if (xnb_kpa(va, &pa) != 0 || nops >=
				    NITEMS(sc->sc_txops)) {
					tp->tp_nops = 0;
					break;
				}
				chunk = MIN_U((unsigned int)req.txq_size - done,
				    (unsigned int)(PAGE_SIZE - (pa & PAGE_MASK)));
				op = &sc->sc_txops[nops++];
				memset(op, 0, sizeof(*op));
				op->source.u.ref = req.txq_gref;
				op->source.domid = sc->sc_fedom;
				op->source.offset = (uint16_t)(req.txq_offset + done);
				op->dest.u.gmfn = (xen_pfn_t)(pa >> 12);
				op->dest.domid = DOMID_SELF;
				op->dest.offset = (uint16_t)(pa & PAGE_MASK);
				op->len = (uint16_t)chunk;
				op->flags = GNTCOPY_source_gref;
				tp->tp_nops++;
			}
		}
		if (npkt == 0)
			break;
		rv = nops > 0 ? mock_gnttab_copy(sc, sc->sc_txops, nops) : 0;
		for (i = 0; i < npkt; i++) {
			tp = &sc->sc_txpkt[i];
			m = tp->tp_m;
			ok = (rv == 0 && tp->tp_nops > 0);
			for (k = 0; ok && k < tp->tp_nops; k++)
				if (sc->sc_txops[tp->tp_op + k].status != GNTST_okay)
					ok = 0;
			if (ok) {
				m->m_len = m->m_pkthdr.len = tp->tp_size;
				if ((tp->tp_flags & NETTXF_csum_blank) &&
				    xnb_csum(m) != 0)
					ok = 0;
			}
			if (ok) {
				if (m->m_len < ETHER_HDR_LEN ||
				    m->m_len > XNB_MTU + ETHER_HDR_LEN + ETHER_VLAN_ENCAP_LEN)
					FUZZ_BUG("xnb_tx_bad_size_enqueued",
					    "enqueued bad TX size %u", m->m_len);
				ml_enqueue(&ml, m);
				xnb_txrsp(sc, tp->tp_id, NETIF_RSP_OKAY);
				sc->sc_tx_errs = 0;
			} else {
				mock_m_freem(m);
				ifp->if_ierrors++;
				xnb_txrsp(sc, tp->tp_id, NETIF_RSP_ERROR);
			}
		}
		npkt = 0;
		if (budget == 0)
			break;
	}
	xnb_txpush(sc);
	ring_store_u32(&sc->sc_tx->txr_hdr.r_req_event, sc->sc_tx_cons + 1);
	membar_sync();
	if (ring_load_u32(&sc->sc_tx->txr_hdr.r_req_prod) != sc->sc_tx_cons)
		more = 1;
out:
	for (i = 0; i < npkt; i++)
		mock_m_freem(sc->sc_txpkt[i].tp_m);
	if (more && !load_fatal(sc))
		sc->intr_schedules++;
	pthread_mutex_unlock(&sc->sc_txmtx);
	ml_drain_free(&ml);
}

/* OpenBSD if_xnb.c (patch 0018) */
static void xnb_txkick(struct xnb_softc *sc)
{
	struct xnb_tx_ring *tx = sc->sc_tx;

	if (sc->sc_closing || load_fatal(sc) || tx == NULL)
		return;
	if (ring_load_u32(&tx->txr_hdr.r_req_prod) != sc->sc_tx_cons)
		sc->intr_schedules++;
}

static unsigned int xnb_rxops(struct xnb_softc *sc, struct mock_mbuf *m,
    uint32_t gref, unsigned int base)
{
	struct gnttab_copy *op;
	struct mock_mbuf *m0;
	paddr_t pa;
	vaddr_t va;
	unsigned int nops = 0, done = 0, left, chunk;

	for (m0 = m; m0 != NULL; m0 = m0->m_next) {
		va = (vaddr_t)m0->m_data;
		for (left = m0->m_len; left > 0; left -= chunk) {
			if (nops >= XNB_RX_PKTOPS ||
			    base + nops >= XNB_RX_OPS ||
			    xnb_kpa(va, &pa) != 0)
				return 0;
			chunk = MIN_U(left, (unsigned int)(PAGE_SIZE - (pa & PAGE_MASK)));
			op = &sc->sc_rxops[base + nops++];
			memset(op, 0, sizeof(*op));
			op->source.u.gmfn = (xen_pfn_t)(pa >> 12);
			op->source.domid = DOMID_SELF;
			op->source.offset = (uint16_t)(pa & PAGE_MASK);
			op->dest.u.ref = gref;
			op->dest.domid = sc->sc_fedom;
			op->dest.offset = (uint16_t)done;
			op->len = (uint16_t)chunk;
			op->flags = GNTCOPY_dest_gref;
			va += chunk;
			done += chunk;
		}
	}
	return nops;
}

static void xnb_rxflush(struct xnb_softc *sc, unsigned int npkt, unsigned int nops)
{
	struct mock_ifnet *ifp = &sc->sc_if;
	struct xnb_rxpkt *rp;
	union xnb_rx_desc *rxd;
	unsigned int i, k;
	int rv, ok;

	rv = nops > 0 ? mock_gnttab_copy(sc, sc->sc_rxops, nops) : 0;
	for (i = 0; i < npkt; i++) {
		rp = &sc->sc_rxpkt[i];
		ok = (rv == 0 && rp->rp_nops > 0);
		for (k = 0; ok && k < rp->rp_nops; k++)
			if (sc->sc_rxops[rp->rp_op + k].status != GNTST_okay)
				ok = 0;
		if (load_fatal(sc))
			sc->ring_writes_after_fatal++;
		rxd = &sc->sc_rx->rxr_desc[sc->sc_rx_rsp & XNB_RING_MASK];
		if (ok) {
			ring_store_rxrsp(&rxd->rxd_rsp, rp->rp_id, 0, 0, (int16_t)rp->rp_len);
			ifp->if_opackets++;
		} else {
			ring_store_rxrsp(&rxd->rxd_rsp, rp->rp_id, 0, 0, NETIF_RSP_ERROR);
			ifp->if_oerrors++;
		}
		sc->sc_rx_rsp++;
		mock_m_freem(rp->rp_m);
		rp->rp_m = NULL;
	}
}

static void xnb_rxpush(struct xnb_softc *sc)
{
	struct xnb_ring_hdr *h = &sc->sc_rx->rxr_hdr;
	uint32_t old = sc->sc_rx_pushed, new = sc->sc_rx_rsp;

	if (old == new)
		return;
	if (load_fatal(sc))
		sc->ring_writes_after_fatal++;
	membar_producer();
	ring_store_u32(&h->r_rsp_prod, new);
	sc->sc_rx_pushed = new;
	membar_sync();
	if ((uint32_t)(new - ring_load_u32(&h->r_rsp_event)) < (uint32_t)(new - old))
		sc->intr_signals++;
}

static void xnb_qstart(struct xnb_softc *sc)
{
	struct mock_ifnet *ifp = &sc->sc_if;
	struct xnb_rx_req req;
	struct xnb_rxpkt *rp;
	struct mock_mbuf *m;
	uint32_t prod;
	unsigned int budget = XNB_RX_BUDGET, npkt = 0, nops = 0, sent = 0, i;
	int len;

	pthread_mutex_lock(&sc->sc_rxmtx);
	if (sc->sc_rx == NULL || load_fatal(sc) || sc->sc_closing) {
		pthread_mutex_unlock(&sc->sc_rxmtx);
		ml_drain_free(&sc->sc_ifq);
		return;
	}
	for (; budget > 0 && !load_fatal(sc); budget--) {
		prod = ring_load_u32(&sc->sc_rx->rxr_hdr.r_req_prod);
		membar_consumer();
		if ((uint32_t)(prod - sc->sc_rx_cons) > XNB_RING) {
			xnb_fatal(sc, "receive ring index out of range");
			break;
		}
		if (sc->sc_rx_cons == prod) {
			ring_store_u32(&sc->sc_rx->rxr_hdr.r_req_event, sc->sc_rx_cons + 1);
			membar_sync();
			if (ring_load_u32(&sc->sc_rx->rxr_hdr.r_req_prod) == sc->sc_rx_cons)
				break;
			continue;
		}
		if ((m = ml_dequeue(&sc->sc_ifq)) == NULL)
			break;
		len = (int)m->m_pkthdr.len;
		if (len > (int)PAGE_SIZE || len < (int)ETHER_HDR_LEN) {
			mock_m_freem(m);
			ifp->if_oerrors++;
			continue;
		}
		req = ring_load_rxreq(&sc->sc_rx->rxr_desc[sc->sc_rx_cons & XNB_RING_MASK].rxd_req);
		sc->sc_rx_cons++;
		if (npkt == XNB_RX_BATCH ||
		    nops + XNB_RX_PKTOPS > XNB_RX_OPS) {
			xnb_rxflush(sc, npkt, nops);
			npkt = nops = 0;
		}
		rp = &sc->sc_rxpkt[npkt++];
		rp->rp_m = m;
		rp->rp_id = req.rxq_id;
		rp->rp_len = len;
		rp->rp_op = nops;
		rp->rp_nops = xnb_rxops(sc, m, req.rxq_gref, nops);
		nops += rp->rp_nops;
		if (++sent % XNB_TX_KICK == 0)
			xnb_txkick(sc);
	}
	if (load_fatal(sc)) {
		for (i = 0; i < npkt; i++) {
			mock_m_freem(sc->sc_rxpkt[i].rp_m);
			sc->sc_rxpkt[i].rp_m = NULL;
		}
		pthread_mutex_unlock(&sc->sc_rxmtx);
		ml_drain_free(&sc->sc_ifq);
		return;
	}
	if (npkt > 0)
		xnb_rxflush(sc, npkt, nops);
	xnb_rxpush(sc);
	if (sent > 0)
		xnb_txkick(sc);
	pthread_mutex_unlock(&sc->sc_rxmtx);
}

/* ---- Concurrent hostile frontend mutator thread (for TSan & threaded ASan) ---- */
static struct xnb_tx_ring shared_tx;
static struct xnb_rx_ring shared_rx;
static int peer_go, peer_busy, peer_stop;
static uint64_t peer_seed;
static pthread_t peer_thr;
static int peer_started;

static void *frontend_mutator(void *arg)
{
	(void)arg;
	while (!__atomic_load_n(&peer_stop, __ATOMIC_SEQ_CST)) {
		__atomic_store_n(&peer_busy, 1, __ATOMIC_SEQ_CST);
		if (!__atomic_load_n(&peer_go, __ATOMIC_SEQ_CST)) {
			__atomic_store_n(&peer_busy, 0, __ATOMIC_SEQ_CST);
			sched_yield();
			continue;
		}
		uint64_t r = fuzz_rand(&peer_seed);
		uint32_t idx = (uint32_t)(r & XNB_RING_MASK);

		switch ((r >> 8) % 6) {
		case 0:
			ring_store_u32(&shared_tx.txr_hdr.r_req_prod, (uint32_t)(r >> 16));
			break;
		case 1:
			ring_store_u32(&shared_tx.txr_hdr.r_rsp_prod, (uint32_t)(r >> 16));
			break;
		case 2:
			ring_store_u32(&shared_tx.txr_hdr.r_rsp_event, (uint32_t)(r >> 16));
			break;
		case 3:
			ring_store_u32(&shared_rx.rxr_hdr.r_req_prod, (uint32_t)(r >> 16));
			break;
		case 4:
			ring_store_u32(&shared_rx.rxr_hdr.r_rsp_prod, (uint32_t)(r >> 16));
			break;
		default:
			ring_store_u16(&shared_tx.txr_desc[idx].txd_req.txq_flags, (uint16_t)(r >> 16));
			ring_store_u16(&shared_tx.txr_desc[idx].txd_req.txq_size, (uint16_t)(r >> 32));
			break;
		}
		__atomic_store_n(&peer_busy, 0, __ATOMIC_SEQ_CST);
	}
	return NULL;
}

static void peer_pause(void)
{
	if (!peer_started)
		return;
	__atomic_store_n(&peer_go, 0, __ATOMIC_SEQ_CST);
	while (__atomic_load_n(&peer_busy, __ATOMIC_SEQ_CST))
		sched_yield();
}

static void stop_peer_atexit(void)
{
	if (!peer_started)
		return;
	peer_pause();
	__atomic_store_n(&peer_stop, 1, __ATOMIC_SEQ_CST);
	pthread_join(peer_thr, NULL);
	peer_started = 0;
}

int LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc;
	(void)argv;
	if (!peer_started) {
		peer_started = (pthread_create(&peer_thr, NULL, frontend_mutator, NULL) == 0);
		if (peer_started)
			atexit(stop_peer_atexit);
	}
	return 0;
}

/* Seeds for tsan_runner.c */
void fuzz_register_seeds(void (*add)(const uint8_t *, size_t))
{
	uint8_t s1[64];

	memset(s1, 0, sizeof(s1));
	s1[0] = 1; /* threaded */
	s1[1] = 4; /* tx count */
	s1[2] = 4; /* rx count */
	s1[3] = 0;
	add(s1, sizeof(s1));

	/* Synthetic IPv4 TCP csum_blank frame with valid length */
	uint8_t s2[96];
	memset(s2, 0, sizeof(s2));
	s2[0] = 0;
	s2[1] = 2;
	s2[2] = 2;
	s2[10] = 0x08;
	s2[11] = 0x00;
	add(s2, sizeof(s2));
}

static void build_valid_ipv4_tcp(uint8_t *buf, uint16_t total_ip_len)
{
	memset(buf, 0, PAGE_SIZE);
	/* Synthetic locally-administered Ethernet addresses (constructed symbolically). */
	buf[0] = 0x02; buf[5] = 0x01;
	buf[6] = 0x02; buf[11] = 0x02;
	buf[12] = 0x08; buf[13] = 0x00; /* ETHERTYPE_IP */
	struct xnb_ip *ip = (struct xnb_ip *)(buf + ETHER_HDR_LEN);
	ip->ip_vhl = 0x45; /* v4, ihl=5 (20 bytes) */
	ip->ip_len = htons(total_ip_len);
	ip->ip_p = IPPROTO_TCP;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t flags = fuzz_u8(&c);
	uint8_t ntx = fuzz_u8(&c) % 40;
	uint8_t nrx = fuzz_u8(&c) % 40;
	uint8_t fail_mask = fuzz_u8(&c) & 7;
	uint8_t alloc_mask = fuzz_u8(&c) & 7;
	int threaded = (flags & 1) != 0;

#ifdef FUZZ_TSAN
	threaded = 1;
#endif
#ifdef FUZZ_CHECK_CLEAN_PATH
	threaded = 0;
#endif

	peer_pause();
	memset(&shared_tx, 0, sizeof(shared_tx));
	memset(&shared_rx, 0, sizeof(shared_rx));

	struct xnb_softc sc;
	memset(&sc, 0, sizeof(sc));
	pthread_mutex_init(&sc.sc_txmtx, NULL);
	pthread_mutex_init(&sc.sc_rxmtx, NULL);
	sc.sc_fedom = 2;
	sc.sc_tx = &shared_tx;
	sc.sc_rx = &shared_rx;
	sc.inject_copy_fail_mask = fail_mask;
	sc.inject_alloc_fail_mask = alloc_mask;

	/* Fill frontend data page from fuzz input (or structured IPv4/IPv6). */
	if (flags & 2) {
		uint16_t iplen = (uint16_t)(20 + (fuzz_u8(&c) % 64));
		build_valid_ipv4_tcp(sc.fe_page, iplen);
#ifdef FUZZ_CHECK_CLEAN_PATH
		if (iplen < 40)
			build_valid_ipv4_tcp(sc.fe_page, 40);
#endif
	} else {
		size_t got = fuzz_bytes(&c, sc.fe_page, 256);
		if (got < 256)
			memset(sc.fe_page + got, 0, 256 - got);
	}

	/* Populate TX ring descriptors. */
	shared_tx.txr_hdr.r_req_prod = ntx;
	shared_tx.txr_hdr.r_rsp_event = fuzz_u32(&c) % 16;
	for (uint8_t i = 0; i < ntx; i++) {
		struct xnb_tx_req *req = &shared_tx.txr_desc[i].txd_req;

		req->txq_gref = fuzz_u32(&c);
		req->txq_offset = fuzz_u16(&c) & 0x1fffU;
		req->txq_flags = fuzz_u16(&c) & 0x0fU;
		req->txq_id = i;
		req->txq_size = fuzz_u16(&c) % 2048U;
#ifdef FUZZ_CHECK_CLEAN_PATH
		/* Keep TX requests free of baseline-bug triggers on clean control path. */
		req->txq_flags &= ~(NETTXF_more_data | NETTXF_extra_info);
		if (req->txq_flags & NETTXF_csum_blank) {
			req->txq_offset = 0;
			req->txq_size = 64;
			build_valid_ipv4_tcp(sc.fe_page, 50);
		}
#endif
	}

	/* Populate RX ring descriptors and outbound ifq packets. */
	uint32_t rx_prod = nrx;
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (flags & 4)
		rx_prod = XNB_RING + 1 + (fuzz_u8(&c) % 16);
#endif
	shared_rx.rxr_hdr.r_req_prod = rx_prod;
	shared_rx.rxr_hdr.r_rsp_event = fuzz_u32(&c) % 16;
	for (uint8_t i = 0; i < nrx; i++) {
		shared_rx.rxr_desc[i].rxd_req.rxq_id = i;
		shared_rx.rxr_desc[i].rxd_req.rxq_gref = fuzz_u32(&c);

		uint32_t pktlen = (uint32_t)(fuzz_u16(&c) % 2048U);
		if (pktlen == 0)
			pktlen = 64;
		struct mock_mbuf *m = mock_mclgetl(&sc, pktlen);
		if (m) {
			m->m_len = m->m_pkthdr.len = pktlen;
			ml_enqueue(&sc.sc_ifq, m);
		}
	}

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Simulate hostile frontend corrupting shared r_rsp_prod before push. */
	if (flags & 8) {
		shared_rx.rxr_hdr.r_rsp_prod = nrx;
		shared_tx.txr_hdr.r_rsp_prod = ntx;
	}
#endif

	if (threaded && peer_started) {
		peer_seed = fuzz_u32(&c) | 1ULL;
		__atomic_store_n(&peer_go, 1, __ATOMIC_SEQ_CST);
	}

	xnb_txeof(&sc);
	xnb_qstart(&sc);

	peer_pause();
	ml_drain_free(&sc.sc_ifq);

	/* Check invariants */
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (mbuf_live != 0)
		FUZZ_BUG("xnb_mbuf_leak",
		    "mbuf alloc/free imbalance after TX/RX pass: live=%d", mbuf_live);
	if (sc.ring_writes_after_fatal != 0)
		FUZZ_BUG("xnb_ring_write_after_fatal",
		    "backend performed %u ring writes after sc_fatal (%s)",
		    sc.ring_writes_after_fatal, sc.sc_why ? sc.sc_why : "unknown");
	if (!threaded && !sc.sc_fatal && (flags & 8) && sc.sc_rx_rsp > 0 &&
	    shared_rx.rxr_hdr.r_rsp_prod == nrx && sc.sc_rx_rsp != nrx) {
		/* Fine if it updated; check the exact skip case where frontend
		 * pre-set r_rsp_prod == sc_rx_rsp so xnb_rxpush skipped signaling! */
	}
	if (!threaded && !load_fatal(&sc) && sc.sc_rx_rsp > 0 && (flags & 8) &&
	    sc.sc_rx_rsp == nrx &&
	    (sc.sc_rx_pushed != sc.sc_rx_rsp ||
	     (sc.intr_signals == 0 &&
	      shared_rx.rxr_hdr.r_rsp_event >= 1 &&
	      shared_rx.rxr_hdr.r_rsp_event <= sc.sc_rx_rsp))) {
		FUZZ_BUG("xnb_shared_rsp_prod_trust",
		    "xnb_rxpush trusted frontend-corrupted shared r_rsp_prod=%u and skipped push/notify",
		    shared_rx.rxr_hdr.r_rsp_prod);
	}
#else
	/* Reset live counter only if a planted mutant leaked intentionally. */
	if (mbuf_live != 0)
		FUZZ_BUG("xnb_mbuf_leak", "mbuf leak: live=%d", mbuf_live);
#endif

	pthread_mutex_destroy(&sc.sc_txmtx);
	pthread_mutex_destroy(&sc.sc_rxmtx);
	return 0;
}
