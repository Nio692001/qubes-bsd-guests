/* SPDX-License-Identifier: ISC */
/*
 * kmock.h: just enough of the OpenBSD kernel's names for the series' own
 * drivers to compile as a host program, unchanged, inside one test.
 *
 * The test runner writes the driver's source out of the patch series
 * (kseries.py), gives it this header for every kernel header it includes,
 * and the test includes that source.  What is tested is therefore the code
 * the patches carry, not a copy of it.  The stubs record what the driver
 * does to the outside (xenstore, event channels, grant copies, mbufs,
 * tasks, timeouts) so that a test can script the outside and count.
 *
 * This is not the kernel API: types and constants are the smallest that fit
 * these drivers.  A driver compiling here says nothing certain about the
 * real headers; the native build stays the check for that.
 */
#ifndef KMOCK_H
#define KMOCK_H

#include <assert.h>
#include <errno.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------------------------------------------------------------- types */
typedef unsigned char	u_char;
typedef unsigned int	u_int;
typedef unsigned long	u_long;
typedef unsigned short	u_short;
typedef uint8_t		u_int8_t;
typedef uint16_t	u_int16_t;
typedef uint32_t	u_int32_t;
typedef uintptr_t	vaddr_t;
typedef uintptr_t	paddr_t;
typedef char *		caddr_t;
typedef uint16_t	domid_t;
typedef uint32_t	evtchn_port_t;
typedef uint32_t	grant_ref_t;
typedef unsigned long	xen_intr_handle_t;
typedef int		kdev_t;
#define dev_t		kdev_t

#define __packed	__attribute__((__packed__))
#define __unused	__attribute__((__unused__))
#define CTASSERT(x)	_Static_assert(x, #x)
#define nitems(a)	(sizeof(a) / sizeof((a)[0]))
#undef MIN
#undef MAX
#define MIN(a, b)	((a) < (b) ? (a) : (b))
#define MAX(a, b)	((a) > (b) ? (a) : (b))
#define min(a, b)	MIN(a, b)
#define SET(t, f)	((t) |= (f))
#define CLR(t, f)	((t) &= ~(f))
#define ISSET(t, f)	((t) & (f))
#define PAGE_SIZE	4096
#define PAGE_MASK	(PAGE_SIZE - 1)
#define PAGE_SHIFT	12
#define atop(x)		((x) >> PAGE_SHIFT)
#define ptoa(x)		((paddr_t)(x) << PAGE_SHIFT)
#ifndef UINT32_MAX
#define UINT32_MAX	0xffffffffU
#endif
#define INFSLP		UINT64_MAX
#define PCATCH		0x100
#define PRIBIO		16
#define ENETRESET_K	52
#undef ENETRESET
#define ENETRESET	ENETRESET_K
#define IPL_NET		4
#define IPL_USB		5
#define IPL_HIGH	9
#define IPL_NONE	0

/* ---------------------------------------------------------------- queues */
#define TAILQ_HEAD(name, type)						\
struct name { struct type *tqh_first; struct type **tqh_last; }
#define TAILQ_HEAD_INITIALIZER(head)	{ NULL, &(head).tqh_first }
#define TAILQ_ENTRY(type)						\
struct { struct type *tqe_next; struct type **tqe_prev; }
#define TAILQ_FIRST(head)	((head)->tqh_first)
#define TAILQ_NEXT(elm, field)	((elm)->field.tqe_next)
#define TAILQ_EMPTY(head)	(TAILQ_FIRST(head) == NULL)
#define TAILQ_INIT(head) do {						\
	(head)->tqh_first = NULL; (head)->tqh_last = &(head)->tqh_first;	\
} while (0)
#define TAILQ_FOREACH(var, head, field)					\
	for ((var) = TAILQ_FIRST(head); (var) != NULL;			\
	    (var) = TAILQ_NEXT(var, field))
#define TAILQ_FOREACH_SAFE(var, head, field, tvar)			\
	for ((var) = TAILQ_FIRST(head);					\
	    (var) != NULL && ((tvar) = TAILQ_NEXT(var, field), 1);	\
	    (var) = (tvar))
#define TAILQ_INSERT_TAIL(head, elm, field) do {			\
	(elm)->field.tqe_next = NULL;					\
	(elm)->field.tqe_prev = (head)->tqh_last;			\
	*(head)->tqh_last = (elm);					\
	(head)->tqh_last = &(elm)->field.tqe_next;			\
} while (0)
#define TAILQ_REMOVE(head, elm, field) do {				\
	if (((elm)->field.tqe_next) != NULL)				\
		(elm)->field.tqe_next->field.tqe_prev =			\
		    (elm)->field.tqe_prev;				\
	else								\
		(head)->tqh_last = (elm)->field.tqe_prev;		\
	*(elm)->field.tqe_prev = (elm)->field.tqe_next;			\
} while (0)
#define TAILQ_CONCAT(head1, head2, field) do {				\
	if (!TAILQ_EMPTY(head2)) {					\
		*(head1)->tqh_last = (head2)->tqh_first;		\
		(head2)->tqh_first->field.tqe_prev = (head1)->tqh_last;	\
		(head1)->tqh_last = (head2)->tqh_last;			\
		TAILQ_INIT((head2));					\
	}								\
} while (0)

#define LIST_HEAD(name, type)	struct name { struct type *lh_first; }
#define LIST_HEAD_INITIALIZER(head)	{ NULL }
#define LIST_ENTRY(type)						\
struct { struct type *le_next; struct type **le_prev; }
#define LIST_FIRST(head)	((head)->lh_first)
#define LIST_INIT(head)		((head)->lh_first = NULL)
#define LIST_FOREACH(var, head, field)					\
	for ((var) = LIST_FIRST(head); (var) != NULL;			\
	    (var) = (var)->field.le_next)
#define LIST_INSERT_HEAD(head, elm, field) do {				\
	if (((elm)->field.le_next = (head)->lh_first) != NULL)		\
		(head)->lh_first->field.le_prev = &(elm)->field.le_next;	\
	(head)->lh_first = (elm);					\
	(elm)->field.le_prev = &(head)->lh_first;			\
} while (0)
#define LIST_REMOVE(elm, field) do {					\
	if ((elm)->field.le_next != NULL)				\
		(elm)->field.le_next->field.le_prev =			\
		    (elm)->field.le_prev;				\
	*(elm)->field.le_prev = (elm)->field.le_next;			\
} while (0)

#define SIMPLEQ_HEAD(name, type)					\
struct name { struct type *sqh_first; struct type **sqh_last; }
#define SIMPLEQ_ENTRY(type)	struct { struct type *sqe_next; }
#define SIMPLEQ_FIRST(head)	((head)->sqh_first)
#define SIMPLEQ_EMPTY(head)	(SIMPLEQ_FIRST(head) == NULL)
#define SIMPLEQ_INIT(head) do {						\
	(head)->sqh_first = NULL; (head)->sqh_last = &(head)->sqh_first;	\
} while (0)
#define SIMPLEQ_INSERT_TAIL(head, elm, field) do {			\
	(elm)->field.sqe_next = NULL;					\
	*(head)->sqh_last = (elm);					\
	(head)->sqh_last = &(elm)->field.sqe_next;			\
} while (0)
#define SIMPLEQ_REMOVE_HEAD(head, field) do {				\
	if (((head)->sqh_first = (head)->sqh_first->field.sqe_next) == NULL) \
		(head)->sqh_last = &(head)->sqh_first;			\
} while (0)

/* ---------------------------------------------------------------- memory */
#define M_DEVBUF	1
#define M_USB		2
#define M_TEMP		3
#define M_WAITOK	0x1
#define M_NOWAIT	0x2
#define M_ZERO		0x8
extern long	kmock_allocs;		/* live kernel malloc()s; freed memory is poisoned (0xdd) and kept */
void	*kmock_malloc(size_t, int);
void	 kmock_free(void *, size_t);
#define malloc(sz, type, fl)	kmock_malloc((sz), (fl))
#define free(p, type, sz)	kmock_free((p), (sz))
size_t	kmock_strlcpy(char *, const char *, size_t);
#define strlcpy		kmock_strlcpy

/* ---------------------------------------------------------------- locks */
struct mutex { int held; int ipl; };
#define MUTEX_INITIALIZER(ipl)	{ 0, (ipl) }
#define mtx_init(m, i)		((m)->held = 0, (m)->ipl = (i))
#define mtx_enter(m)		do { assert(!(m)->held); (m)->held = 1; } while (0)
#define mtx_leave(m)		do { assert((m)->held); (m)->held = 0; } while (0)
#define mtx_enter_try(m)	((m)->held ? 0 : ((m)->held = 1))
#define MUTEX_ASSERT_LOCKED(m)	assert((m)->held)
struct rwlock { int held; const char *name; };
#define RWLOCK_INITIALIZER(n)	{ 0, (n) }
#define RW_WRITE	1
#define RW_INTR		0x10
#define rw_init(l, n)		((l)->held = 0, (l)->name = (n))
#define rw_enter_write(l)	do { assert(!(l)->held); (l)->held = 1; } while (0)
#define rw_exit_write(l)	do { assert((l)->held); (l)->held = 0; } while (0)
#define rw_enter_read(l)	rw_enter_write(l)
#define rw_exit_read(l)		rw_exit_write(l)
int	kmock_rw_enter(struct rwlock *, int);
#define rw_enter(l, f)		kmock_rw_enter((l), (f))
extern int	kmock_spl;
#define splusb()		(kmock_spl++, kmock_spl - 1)
#define spltty()		splusb()
#define splbio()		splusb()
void	kmock_splx(int);
#define splx(s)			kmock_splx(s)
#define splassert(ipl)		assert(kmock_spl > 0)
#define membar_producer()	((void)0)
#define membar_consumer()	((void)0)
extern unsigned	kmock_fullbarriers;
#define virtio_membar_sync()	((void)kmock_fullbarriers++)
extern unsigned	kmock_weakbarriers;	/* membar_sync(): nothing on a single-processor kernel */
#define membar_sync()		((void)kmock_weakbarriers++)
unsigned	atomic_cas_uint(volatile unsigned *, unsigned, unsigned);

/* ---------------------------------------------------------------- tasks, timeouts */
struct taskq { const char *name; };
extern struct taskq *const systq;
struct task {
	void (*fn)(void *); void *arg; struct taskq *onq; int runs;
	struct task *next;
};
void	task_set(struct task *, void (*)(void *), void *);
int	task_add(struct taskq *, struct task *);
int	task_del(struct taskq *, struct task *);
void	taskq_del_barrier(struct taskq *, struct task *);
int	kmock_run_tasks(struct taskq *);	/* run what is queued; returns how many ran */
int	kmock_task_queued(struct task *);
struct timeout { void (*fn)(void *); void *arg; int armed; int msec; };
void	timeout_set(struct timeout *, void (*)(void *), void *);
#define timeout_set_proc	timeout_set
void	timeout_add_msec(struct timeout *, int);
#define timeout_add_sec(t, s)	timeout_add_msec((t), (s) * 1000)
int	timeout_del(struct timeout *);
#define timeout_del_barrier	timeout_del
#define timeout_pending(t)	((t)->armed)
int	kmock_fire(struct timeout *);		/* run it if armed */
extern unsigned	kmock_timeouts_armed;	/* timeout_add calls so far */

/* ---------------------------------------------------------------- autoconf */
struct device { char dv_xname[16]; int dv_unit; };
void	config_mountroot(struct device *, void (*)(struct device *));

/* ---------------------------------------------------------------- uio */
/* buf: the caller's memory; towrite: write(2), bytes go from buf to the driver; fail: uiomove() returns this */
struct uio { char *buf; size_t uio_resid; size_t done; int fail; int towrite; };
int	uiomove(void *, size_t, struct uio *);
#define IO_NDELAY	0x10
struct proc { int p_uid; };
int	suser(struct proc *);
int	kmock_tsleep(const void *, const char *);
#define tsleep_nsec(id, pri, wm, ns)		kmock_tsleep((id), (wm))
int	kmock_msleep(const void *, struct mutex *, const char *);
#define msleep_nsec(id, mtx, pri, wm, ns)	kmock_msleep((id), (mtx), (wm))
void	wakeup(const void *);
extern unsigned	kmock_wakeups;
/* A test sets this to act while a driver "sleeps"; returning nonzero ends the sleep with that error. */
extern int	(*kmock_sleep_hook)(const void *, const char *);

/* ---------------------------------------------------------------- xenstore */
struct iovec { void *iov_base; size_t iov_len; };
struct xs_softc;
struct xs_transaction { uint32_t xst_id; void *xst_cookie; };
struct xen_softc { struct device sc_dev; struct xs_softc *sc_xs; };
extern struct xen_softc *xen_sc;
#define XS_LIST		0x01
#define XS_READ		0x02
#define XS_WATCH	0x04
#define XS_UNWATCH	0x05
#define XS_RM		0x0d
#define XS_ERROR	0x10
#define XS_EVENT	0x0f
#define XS_MAX		0x16
#define XEN_STATE_INITWAIT	"2"
#define XEN_STATE_CONNECTED	"4"
#define XEN_STATE_CLOSING	"5"
#define XEN_STATE_CLOSED	"6"
#define XS_RAW_TOKPFX		"xendev/"
int	xs_cmd(struct xs_transaction *, int, const char *, struct iovec **, int *);
void	xs_resfree(struct xs_transaction *, struct iovec *, int);
int	xs_getnum(void *, const char *, const char *, unsigned long long *);
int	xs_getprop(void *, const char *, const char *, char *, int);
int	xs_setprop(void *, const char *, const char *, char *, int);
int	xs_watch(void *, const char *, const char *, struct task *, void (*)(void *), void *);
int	xs_unwatch(void *, struct task *);
void	xs_task_add(void *, struct task *);
void	xs_task_del(void *, struct task *);
int	xs_raw(struct xs_transaction *, uint32_t, void *, uint32_t, void *, uint32_t *, uint32_t *);
extern void (*xs_raw_event)(const char *, u_int);
extern struct taskq *const kmock_watchtq;
/* The scripted store: "key" -> value; a key set to error E answers E; an absent key answers ENOENT. */
void	kmock_xs_reset(void);
void	kmock_xs_set(const char *key, const char *val);
void	kmock_xs_err(const char *key, int error);	/* 0 removes the error */
void	kmock_xs_del(const char *key);
const char *kmock_xs_get(const char *key);
void	kmock_xs_dir(const char *path, const char *names);	/* "a b c"; NULL: no such directory */
extern unsigned	kmock_xs_rm;		/* XS_RM calls that succeeded */
extern unsigned	kmock_watches;		/* live watches */

/* ---------------------------------------------------------------- event channels, grants */
#define DOMID_SELF	0x7ff0
#define XC_EVTCHN	32
#define XC_GNTTAB	20
#define EVTCHNOP_bind_interdomain	0
#define EVTCHNOP_close			3
#define EVTCHNOP_send			4
#define EVTCHNOP_status			5
#define GNTTABOP_copy			5
#define GNTCOPY_source_gref	(1 << 0)
#define GNTCOPY_dest_gref	(1 << 1)
#define GNTST_okay	0
struct evtchn_close { evtchn_port_t port; };
struct evtchn_send { evtchn_port_t port; };
struct gnttab_copy {
	struct { union { grant_ref_t ref; unsigned long gmfn; } u; domid_t domid; uint16_t offset; } source, dest;
	uint16_t len;
	uint16_t flags;
	int16_t status;
};
struct xengnt_obj;
struct xengnt_obj *xengnt_kmap(domid_t, grant_ref_t, int, vaddr_t *);
void	xengnt_kunmap(struct xengnt_obj *);
int	xen_hypercall(struct xen_softc *, int, int, ...);
int	xen_intr_establish(evtchn_port_t, xen_intr_handle_t *, int, void (*)(void *), void *, char *);
int	xen_intr_disestablish(xen_intr_handle_t);
void	xen_intr_mask(xen_intr_handle_t);
int	xen_intr_unmask(xen_intr_handle_t);
void	xen_intr_barrier(xen_intr_handle_t);
void	xen_intr_schedule(xen_intr_handle_t);
void	xen_intr_signal(xen_intr_handle_t);
/* What the driver did to its event channel. */
extern unsigned	kmock_ev_signals, kmock_ev_schedules;
extern unsigned	kmock_ev_after_close;	/* signals or schedules on a port that was closed or never opened */
extern unsigned	kmock_ev_closes;
extern unsigned	kmock_gcopy_calls, kmock_gcopy_ops;
extern void	*kmock_ring_page[2];	/* what xengnt_kmap hands out, by grant ref 0 and 1 */
extern unsigned	kmock_ring_unmapped;	/* xengnt_kunmap calls */
int	kmock_port_open(void);
#define EVTCHNSTAT_closed	0
#define EVTCHNSTAT_unbound	1
#define EVTCHNSTAT_interdomain	2
extern int	kmock_evstatus;		/* what EVTCHNOP_status says of any port: EVTCHNSTAT_*, or -1: the call fails */
extern domid_t	kmock_evstatus_dom;	/* and its peer */
extern unsigned	kmock_ev_sends;		/* EVTCHNOP_send calls */

/* ---------------------------------------------------------------- network */
#define ETHER_ADDR_LEN		6
#define ETHER_HDR_LEN		14
#define ETHER_VLAN_ENCAP_LEN	4
#define ETHER_ALIGN		2
#define ETHERMTU		1500
#define ETHERMIN		46
#define ETHERTYPE_IP		0x0800
#define ETHERTYPE_IPV6		0x86dd
#define ETHERTYPE_VLAN		0x8100
#define IP_MF			0x2000
#define IP_OFFMASK		0x1fff
#define IPVERSION		4
#define IPV6_VERSION		0x60
#define IPV6_VERSION_MASK	0xf0
#define IPPROTO_TCP		6
#define IPPROTO_UDP		17
#define IFNAMSIZ		16
#define IFF_UP			0x1
#define IFF_BROADCAST		0x2
#define IFF_RUNNING		0x40
#define IFF_SIMPLEX		0x800
#define IFF_MULTICAST		0x8000
#define IFXF_MPSAFE		0x1
#define LINK_STATE_DOWN		2
#define LINK_STATE_UP		4
#define SIOCSIFADDR		1
#define SIOCSIFFLAGS		2
#define SIOCSIFMTU		3
#define SIOCADDMULTI		4
#define SIOCDELMULTI		5
#define BPF_DIRECTION_OUT	2
#define NBPFILTER		0
#define M_DONTWAIT		M_NOWAIT
uint16_t	kmock_swap16(uint16_t);
#undef ntohs
#undef htons
#define ntohs(x)	kmock_swap16(x)
#define htons(x)	kmock_swap16(x)
struct ether_header { uint8_t ether_dhost[6], ether_shost[6]; uint16_t ether_type; } __packed;
struct ip {
	uint8_t ip_hl:4, ip_v:4;	/* little-endian hosts only */
	uint8_t ip_tos; uint16_t ip_len, ip_id, ip_off; uint8_t ip_ttl, ip_p; uint16_t ip_sum;
	uint32_t ip_src, ip_dst;
} __packed;
struct ip6_hdr { uint8_t ip6_vfc; uint8_t ip6_fl[3]; uint16_t ip6_plen; uint8_t ip6_nxt, ip6_hlim; uint8_t ip6_src[16], ip6_dst[16]; } __packed;
struct tcphdr { uint16_t th_sport, th_dport; uint32_t th_seq, th_ack; uint8_t th_off, th_flags; uint16_t th_win, th_sum, th_urp; } __packed;
struct udphdr { uint16_t uh_sport, uh_dport, uh_ulen, uh_sum; } __packed;
struct mbuf {
	struct mbuf *m_next, *m_nextpkt;
	char *m_data; int m_len;
	struct { int len; } m_pkthdr;
	char *m_ext; int m_extsize;
};
#define mtod(m, t)	((t)((m)->m_data))
struct mbuf_list { struct mbuf *head, *tail; int n; };
#define MBUF_LIST_INITIALIZER()	{ NULL, NULL, 0 }
extern long	kmock_mbufs;		/* live mbufs */
extern int	kmock_mbuf_fail;	/* MCLGETL fails while set */
struct mbuf *kmock_mclgetl(int);
#define MCLGETL(m, how, len)	kmock_mclgetl(len)
void	m_freem(struct mbuf *);
void	ml_enqueue(struct mbuf_list *, struct mbuf *);
#define ml_empty(ml)	((ml)->n == 0)
struct ifnet;
struct ifqueue { struct ifnet *ifq_if; struct taskq *ifq_softnet; struct mbuf_list q; unsigned barriers, purges; };
struct ifnet {
	char if_xname[IFNAMSIZ]; void *if_softc; int if_flags, if_xflags;
	int (*if_ioctl)(struct ifnet *, u_long, caddr_t);
	void (*if_qstart)(struct ifqueue *);
	int if_hardmtu, if_mtu, if_link_state;
	unsigned long if_ierrors, if_iqdrops, if_oerrors, if_opackets;
	void *if_bpf;
	struct ifqueue if_snd;
	int attached;
};
struct arpcom { struct ifnet ac_if; uint8_t ac_enaddr[ETHER_ADDR_LEN]; };
struct ifreq { int ifr_mtu; };
extern struct taskq *const kmock_softnet;
void	if_attach(struct ifnet *);
void	if_detach(struct ifnet *);
void	ether_ifattach(struct ifnet *);
void	ether_ifdetach(struct ifnet *);
void	if_link_state_change(struct ifnet *);
int	ether_ioctl(struct ifnet *, struct arpcom *, u_long, caddr_t);
void	ifq_barrier(struct ifqueue *);
void	ifq_purge(struct ifqueue *);
int	ifq_empty(struct ifqueue *);
struct mbuf *ifq_dequeue(struct ifqueue *);
void	ifq_start(struct ifqueue *);
void	kmock_ifq_put(struct ifqueue *, struct mbuf *);
void	if_input(struct ifnet *, struct mbuf_list *);
extern unsigned	kmock_input_pkts;	/* packets handed to the stack */
extern void	(*kmock_barrier_hook)(struct ifqueue *);	/* runs inside ifq_barrier(): a sender on another CPU */
extern void	(*kmock_dequeue_hook)(struct ifqueue *);	/* runs in ifq_dequeue(): the frontend, meanwhile */
extern void	(*kmock_splx_hook)(void);	/* runs once when the level is back at 0: a timeout that came due */
extern int	kmock_watch_fail;	/* xs_watch() fails this many times */
int	in4_cksum(struct mbuf *, uint8_t, int, int);
int	in6_cksum(struct mbuf *, uint8_t, uint32_t, uint32_t);
struct pmap;
struct pmap *pmap_kernel(void);
int	pmap_extract(struct pmap *, vaddr_t, paddr_t *);
#define bpf_mtap_ether(b, m, d)	((void)0)

/* ---------------------------------------------------------------- character devices */
#define CLONE_SHIFT	8
#define minor(d)	((d) & 0xffff)
#define major(d)	((d) >> 16)
#define makedev(ma, mi)	(((ma) << 16) | (mi))
#define _IO(g, n)	(0x20000000UL | ((g) << 8) | (n))
#define _IOW(g, n, t)	(0x80000000UL | ((unsigned long)sizeof(t) << 16) | ((g) << 8) | (n))
#define _IOWR(g, n, t)	(0xc0000000UL | ((unsigned long)sizeof(t) << 16) | ((g) << 8) | (n))
struct knote; struct kevent;
struct klist { int n; };
struct filterops { int f_flags; void *f_attach; void (*f_detach)(struct knote *); int (*f_event)(struct knote *, long);
	int (*f_modify)(struct kevent *, struct knote *); int (*f_process)(struct knote *, struct kevent *); };
struct knote { int kn_filter; const struct filterops *kn_fop; void *kn_hook; long kn_data; };
#define FILTEROP_ISFD	1
#define FILTEROP_MPSAFE	2
#define EVFILT_READ	(-1)
#define klist_init_mutex(k, m)	((k)->n = 0)
#define klist_insert(k, kn)	((k)->n++)
#define klist_remove(k, kn)	((k)->n--)
#define klist_invalidate(k)	((void)0)
#define klist_free(k)		((void)0)
#define knote_locked(k, h)	((void)0)
#define knote_modify(kev, kn)	0
#define knote_process(kn, kev)	0
#define cdev_decl(n)							\
	int n##open(dev_t, int, int, struct proc *);			\
	int n##close(dev_t, int, int, struct proc *);			\
	int n##read(dev_t, struct uio *, int);				\
	int n##write(dev_t, struct uio *, int);				\
	int n##ioctl(dev_t, u_long, caddr_t, int, struct proc *);	\
	int n##kqfilter(dev_t, struct knote *)
struct evtchn_status { domid_t dom; evtchn_port_t port; uint32_t status; uint32_t vcpu; union { struct { domid_t dom; } unbound; struct { domid_t dom; evtchn_port_t port; } interdomain; } u; };
/* A reference a thread holds while it is inside a driver for an object. */
struct refcnt { int refs; };
#define refcnt_init(r)		((r)->refs = 1)
#define refcnt_take(r)		((r)->refs++)
#define refcnt_rele_wake(r)	do { assert((r)->refs > 0); (r)->refs--; } while (0)
void	refcnt_finalize(struct refcnt *, const char *);
/* refcnt_finalize() met an object somebody is still inside: called instead of waiting (which never ends here) */
extern void	(*kmock_finalize_hook)(void);
extern unsigned	kmock_finalize_waits;

void	kmock_reset(void);

#endif /* KMOCK_H */
