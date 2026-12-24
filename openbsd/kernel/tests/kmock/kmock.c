/* SPDX-License-Identifier: ISC */
/* kmock.c: the outside world of kmock.h (see there). Included by each test, after the driver. */
#include "kmock.h"

#undef malloc
#undef free

/* ---------------------------------------------------------------- memory */
long	kmock_allocs;

void *
kmock_malloc(size_t sz, int flags)
{
	void *p = (flags & M_ZERO) ? calloc(1, sz ? sz : 1) : malloc(sz ? sz : 1);

	assert(p != NULL);
	if (!(flags & M_ZERO))
		memset(p, 0xa5, sz);	/* fresh memory is not zero */
	kmock_allocs++;
	return (p);
}

void
kmock_free(void *p, size_t sz)
{
	if (p == NULL)
		return;
	/*
	 * Poisoned and kept: a use after free then reads 0xdd, the same in
	 * every run, with or without a sanitizer.  The tests are short.
	 */
	memset(p, 0xdd, sz);
	kmock_allocs--;
}

size_t
kmock_strlcpy(char *dst, const char *src, size_t n)
{
	size_t l = strlen(src);

	if (n > 0) {
		size_t c = l < n - 1 ? l : n - 1;

		memcpy(dst, src, c);
		dst[c] = '\0';
	}
	return (l);
}

uint16_t
kmock_swap16(uint16_t x)
{
	return ((uint16_t)((x << 8) | (x >> 8)));
}

/* ---------------------------------------------------------------- locks, sleep */
int	kmock_spl;
unsigned kmock_fullbarriers, kmock_weakbarriers, kmock_wakeups;
int	(*kmock_sleep_hook)(const void *, const char *);
/* Work that became due while the level was raised (a timeout) runs when it drops to 0. */
void	(*kmock_splx_hook)(void);

void
kmock_splx(int s)
{
	assert(kmock_spl > 0 && s == kmock_spl - 1);
	kmock_spl = s;
	if (kmock_spl == 0 && kmock_splx_hook != NULL) {
		void (*h)(void) = kmock_splx_hook;

		kmock_splx_hook = NULL;
		h();
	}
}

int
kmock_rw_enter(struct rwlock *l, int flags)
{
	(void)flags;
	assert(!l->held);
	l->held = 1;
	return (0);
}

unsigned
atomic_cas_uint(volatile unsigned *p, unsigned o, unsigned n)
{
	unsigned v = *p;

	if (v == o)
		*p = n;
	return (v);
}

int
kmock_tsleep(const void *id, const char *wmesg)
{
	/* Nobody else runs here: a sleep with no hook would never end. */
	if (kmock_sleep_hook == NULL) {
		fprintf(stderr, "kmock: sleep on \"%s\" with nothing to wake it\n", wmesg);
		abort();
	}
	return (kmock_sleep_hook(id, wmesg));
}

/* The mutex is given up for the time of the sleep, as msleep(9) does. */
int
kmock_msleep(const void *id, struct mutex *mtx, const char *wmesg)
{
	int error;

	assert(mtx->held);
	mtx->held = 0;
	error = kmock_tsleep(id, wmesg);
	mtx->held = 1;
	return (error);
}

void
wakeup(const void *id)
{
	(void)id;
	kmock_wakeups++;
}

int
suser(struct proc *p)
{
	return (p != NULL && p->p_uid != 0 ? EPERM : 0);
}

int
uiomove(void *buf, size_t n, struct uio *uio)
{
	if (uio->fail)
		return (uio->fail);
	assert(n <= uio->uio_resid);
	if (uio->buf != NULL && uio->towrite)
		memcpy(buf, uio->buf + uio->done, n);
	else if (uio->buf != NULL)
		memcpy(uio->buf + uio->done, buf, n);
	uio->done += n;
	uio->uio_resid -= n;
	return (0);
}

/* ---------------------------------------------------------------- tasks, timeouts */
static struct taskq kmock_systq = { "systq" }, kmock_softnetq = { "softnet" }, kmock_watchq = { "xenwatch" };
struct taskq *const systq = &kmock_systq;
struct taskq *const kmock_softnet = &kmock_softnetq;
struct taskq *const kmock_watchtq = &kmock_watchq;
static struct task *kmock_tasks;	/* queued, oldest first */

void
task_set(struct task *t, void (*fn)(void *), void *arg)
{
	t->fn = fn;
	t->arg = arg;
	t->onq = NULL;
}

int
kmock_task_queued(struct task *t)
{
	return (t->onq != NULL);
}

int
task_add(struct taskq *tq, struct task *t)
{
	struct task **pp;

	assert(t->fn != NULL);
	if (t->onq != NULL)
		return (0);
	t->onq = tq;
	t->next = NULL;
	for (pp = &kmock_tasks; *pp != NULL; pp = &(*pp)->next)
		;
	*pp = t;
	return (1);
}

int
task_del(struct taskq *tq, struct task *t)
{
	struct task **pp;

	(void)tq;
	if (t->onq == NULL)
		return (0);
	for (pp = &kmock_tasks; *pp != NULL; pp = &(*pp)->next)
		if (*pp == t) {
			*pp = t->next;
			break;
		}
	t->onq = NULL;
	return (1);
}

/* A barrier lets a queued task run to its end before it returns. */
void
taskq_del_barrier(struct taskq *tq, struct task *t)
{
	if (task_del(tq, t)) {
		t->runs++;
		t->fn(t->arg);
	}
}

int
kmock_run_tasks(struct taskq *tq)
{
	struct task *t, **pp;
	int n = 0;

	for (;;) {
		for (pp = &kmock_tasks; (t = *pp) != NULL; pp = &t->next)
			if (tq == NULL || t->onq == tq)
				break;
		if (t == NULL)
			return (n);
		*pp = t->next;
		t->onq = NULL;
		t->runs++;
		n++;
		t->fn(t->arg);
		if (n > 10000) {
			fprintf(stderr, "kmock: a task keeps queueing itself\n");
			abort();
		}
	}
}

void
timeout_set(struct timeout *to, void (*fn)(void *), void *arg)
{
	to->fn = fn;
	to->arg = arg;
	to->armed = 0;
}

unsigned kmock_timeouts_armed;

void
timeout_add_msec(struct timeout *to, int msec)
{
	assert(to->fn != NULL);
	kmock_timeouts_armed++;
	to->armed = 1;
	to->msec = msec;
}

int
timeout_del(struct timeout *to)
{
	int was = to->armed;

	to->armed = 0;
	return (was);
}

int
kmock_fire(struct timeout *to)
{
	if (!to->armed)
		return (0);
	to->armed = 0;
	to->fn(to->arg);
	return (1);
}

void
config_mountroot(struct device *dev, void (*fn)(struct device *))
{
	fn(dev);
}

/* ---------------------------------------------------------------- xenstore */
static struct xen_softc kmock_xen;
struct xen_softc *xen_sc = &kmock_xen;
void	(*xs_raw_event)(const char *, u_int);
unsigned kmock_xs_rm, kmock_watches;

#define KXS_MAX	128
static struct kxs { char key[160]; char val[160]; int err; int dir; int used; } kxs[KXS_MAX];

static struct kxs *
kxs_find(const char *key, int make)
{
	int i, spare = -1;

	for (i = 0; i < KXS_MAX; i++) {
		if (kxs[i].used && strcmp(kxs[i].key, key) == 0)
			return (&kxs[i]);
		if (!kxs[i].used && spare < 0)
			spare = i;
	}
	if (!make)
		return (NULL);
	assert(spare >= 0);
	memset(&kxs[spare], 0, sizeof(kxs[spare]));
	kxs[spare].used = 1;
	snprintf(kxs[spare].key, sizeof(kxs[spare].key), "%s", key);
	return (&kxs[spare]);
}

void	kmock_xs_reset(void) { memset(kxs, 0, sizeof(kxs)); kmock_xs_rm = 0; }
void	kmock_xs_set(const char *key, const char *val) { struct kxs *e = kxs_find(key, 1); e->dir = 0; snprintf(e->val, sizeof(e->val), "%s", val); }
void	kmock_xs_err(const char *key, int error) { kxs_find(key, 1)->err = error; }
void	kmock_xs_del(const char *key) { struct kxs *e = kxs_find(key, 0); if (e != NULL) e->used = 0; }
const char *kmock_xs_get(const char *key) { struct kxs *e = kxs_find(key, 0); return (e != NULL && !e->dir ? e->val : NULL); }

void
kmock_xs_dir(const char *path, const char *names)
{
	struct kxs *e;

	if (names == NULL) {
		kmock_xs_del(path);
		return;
	}
	e = kxs_find(path, 1);
	e->dir = 1;
	snprintf(e->val, sizeof(e->val), "%s", names);
}

static void
kxs_key(char *out, size_t n, const char *path, const char *prop)
{
	if (path != NULL && path[0] != '\0')
		snprintf(out, n, "%s/%s", path, prop);
	else
		snprintf(out, n, "%s", prop);
}

int
xs_cmd(struct xs_transaction *xst, int cmd, const char *path, struct iovec **iov, int *cnt)
{
	struct kxs *e = kxs_find(path, 0);
	char *copy, *tok;
	int n = 0, i;

	(void)xst;
	if (e != NULL && e->err != 0)
		return (e->err);
	if (cmd == XS_RM) {
		/* the directory and everything below it */
		for (i = 0; i < KXS_MAX; i++)
			if (kxs[i].used && strncmp(kxs[i].key, path, strlen(path)) == 0 &&
			    (kxs[i].key[strlen(path)] == '/' || kxs[i].key[strlen(path)] == '\0')) {
				kxs[i].used = 0;
				n++;
			}
		if (n == 0)
			return (ENOENT);
		kmock_xs_rm++;
		*iov = NULL;
		*cnt = 0;
		return (0);
	}
	assert(cmd == XS_LIST);
	if (e == NULL || !e->dir)
		return (ENOENT);
	*cnt = 0;
	*iov = NULL;
	if (e->val[0] == '\0')
		return (0);
	*iov = calloc(32, sizeof(**iov));
	copy = strdup(e->val);
	for (tok = strtok(copy, " "); tok != NULL && n < 32; tok = strtok(NULL, " ")) {
		(*iov)[n].iov_base = strdup(tok);
		(*iov)[n].iov_len = strlen(tok) + 1;
		n++;
	}
	free(copy);
	*cnt = n;
	return (0);
}

void
xs_resfree(struct xs_transaction *xst, struct iovec *iov, int cnt)
{
	int i;

	(void)xst;
	for (i = 0; i < cnt; i++)
		free(iov[i].iov_base);
	free(iov);
}

int
xs_getprop(void *xsc, const char *path, const char *prop, char *val, int size)
{
	char key[200];
	struct kxs *e;

	(void)xsc;
	kxs_key(key, sizeof(key), path, prop);
	e = kxs_find(key, 0);
	if (e != NULL && e->err != 0)
		return (e->err);
	if (e == NULL || e->dir)
		return (ENOENT);
	if ((int)kmock_strlcpy(val, e->val, size) >= size)
		return (ERANGE);
	return (0);
}

int
xs_getnum(void *xsc, const char *path, const char *prop, unsigned long long *val)
{
	char buf[32];
	int error;

	if ((error = xs_getprop(xsc, path, prop, buf, sizeof(buf))) != 0)
		return (error);
	*val = strtoull(buf, NULL, 10);
	return (0);
}

int
xs_setprop(void *xsc, const char *path, const char *prop, char *val, int len)
{
	char key[200], v[160];

	(void)xsc;
	kxs_key(key, sizeof(key), path, prop);
	snprintf(v, sizeof(v), "%.*s", len, val);
	kmock_xs_set(key, v);
	return (0);
}

int	kmock_watch_fail;	/* xs_watch fails this many times */

int
xs_watch(void *xsc, const char *path, const char *prop, struct task *t, void (*cb)(void *), void *arg)
{
	(void)xsc; (void)path; (void)prop;
	if (kmock_watch_fail > 0) {
		kmock_watch_fail--;
		return (EIO);
	}
	task_set(t, cb, arg);
	kmock_watches++;
	return (0);
}

int
xs_unwatch(void *xsc, struct task *t)
{
	(void)xsc;
	task_del(kmock_watchtq, t);
	assert(kmock_watches > 0);
	kmock_watches--;
	return (0);
}

void	xs_task_add(void *xsc, struct task *t) { (void)xsc; task_add(kmock_watchtq, t); }
void	xs_task_del(void *xsc, struct task *t) { (void)xsc; task_del(kmock_watchtq, t); }

/* ---------------------------------------------------------------- event channel, grants */
unsigned kmock_ev_signals, kmock_ev_schedules, kmock_ev_after_close, kmock_ev_closes;
int	kmock_evstatus;
domid_t	kmock_evstatus_dom;
unsigned kmock_ev_sends;
unsigned kmock_gcopy_calls, kmock_gcopy_ops, kmock_ring_unmapped;
void	*kmock_ring_page[2];
static int	kmock_port_state;	/* 0 none, 1 bound and ours, 2 closed */
static void	(*kmock_intr)(void *);
static void	*kmock_intr_arg;
static int	kmock_intr_est;
#define KMOCK_PORT	7

int	kmock_port_open(void) { return (kmock_port_state == 1); }

struct xengnt_obj *
xengnt_kmap(domid_t dom, grant_ref_t ref, int ro, vaddr_t *va)
{
	(void)dom; (void)ro;
	assert(ref < 2 && kmock_ring_page[ref] != NULL);
	*va = (vaddr_t)kmock_ring_page[ref];
	return ((struct xengnt_obj *)kmock_ring_page[ref]);
}

void
xengnt_kunmap(struct xengnt_obj *go)
{
	if (go != NULL)
		kmock_ring_unmapped++;
}

int
xen_hypercall(struct xen_softc *sc, int op, int argc, ...)
{
	va_list ap;
	int cmd, rv = 0;

	(void)sc; (void)argc;
	va_start(ap, argc);
	cmd = va_arg(ap, int);
	if (op == XC_EVTCHN && cmd == EVTCHNOP_bind_interdomain) {
		/* remote_dom, remote_port, local_port: the caller's own struct, local_port last */
		struct { domid_t d; evtchn_port_t r, l; } *b = va_arg(ap, void *);

		b->l = KMOCK_PORT;
		kmock_port_state = 1;
	} else if (op == XC_EVTCHN && cmd == EVTCHNOP_close) {
		struct evtchn_close *ec = va_arg(ap, struct evtchn_close *);

		assert(ec->port == KMOCK_PORT);
		kmock_port_state = 2;
		kmock_ev_closes++;
	} else if (op == XC_EVTCHN && cmd == EVTCHNOP_status) {
		struct evtchn_status *es = va_arg(ap, struct evtchn_status *);

		if (kmock_evstatus < 0)
			rv = -1;
		else {
			es->status = kmock_evstatus;
			es->u.interdomain.dom = kmock_evstatus_dom;	/* same place as u.unbound.dom */
		}
	} else if (op == XC_EVTCHN && cmd == EVTCHNOP_send) {
		kmock_ev_sends++;
	} else if (op == XC_GNTTAB && cmd == GNTTABOP_copy) {
		struct gnttab_copy *g = va_arg(ap, struct gnttab_copy *);
		int n = va_arg(ap, int), i;

		kmock_gcopy_calls++;
		kmock_gcopy_ops += n;
		for (i = 0; i < n; i++) {
			if (g[i].flags & GNTCOPY_source_gref)	/* into our memory: make it defined */
				memset((char *)(g[i].dest.u.gmfn << PAGE_SHIFT) + g[i].dest.offset, 0, g[i].len);
			g[i].status = GNTST_okay;
		}
	} else
		rv = -1;
	va_end(ap);
	return (rv);
}

int
xen_intr_establish(evtchn_port_t port, xen_intr_handle_t *xih, int dom, void (*fn)(void *), void *arg, char *name)
{
	(void)dom; (void)name;
	assert(port == KMOCK_PORT);
	*xih = port;
	kmock_intr = fn;
	kmock_intr_arg = arg;
	kmock_intr_est = 1;
	return (0);
}

int
xen_intr_disestablish(xen_intr_handle_t xih)
{
	(void)xih;
	kmock_intr_est = 0;
	return (0);
}

void	xen_intr_mask(xen_intr_handle_t xih) { (void)xih; }
int	xen_intr_unmask(xen_intr_handle_t xih) { (void)xih; return (0); }
void	xen_intr_barrier(xen_intr_handle_t xih) { (void)xih; }

/* A port that is not ours any more may be anyone's by now: using it is the error counted here. */
void
xen_intr_schedule(xen_intr_handle_t xih)
{
	(void)xih;
	kmock_ev_schedules++;
	if (kmock_port_state != 1)
		kmock_ev_after_close++;
}

void
xen_intr_signal(xen_intr_handle_t xih)
{
	(void)xih;
	kmock_ev_signals++;
	if (kmock_port_state != 1)
		kmock_ev_after_close++;
}

/* ---------------------------------------------------------------- network */
long	kmock_mbufs;
int	kmock_mbuf_fail;
unsigned kmock_input_pkts;
void	(*kmock_barrier_hook)(struct ifqueue *);
void	(*kmock_dequeue_hook)(struct ifqueue *);

struct mbuf *
kmock_mclgetl(int len)
{
	struct mbuf *m;

	if (kmock_mbuf_fail)
		return (NULL);
	m = calloc(1, sizeof(*m));
	/* page aligned, so a packet never crosses a page in these tests */
	assert(len <= PAGE_SIZE && posix_memalign((void **)&m->m_ext, PAGE_SIZE, PAGE_SIZE) == 0);
	memset(m->m_ext, 0xee, PAGE_SIZE);
	m->m_extsize = PAGE_SIZE;
	m->m_data = m->m_ext;
	kmock_mbufs++;
	return (m);
}

void
m_freem(struct mbuf *m)
{
	struct mbuf *n;

	for (; m != NULL; m = n) {
		n = m->m_next;
		assert(m->m_extsize == PAGE_SIZE);	/* a second free trips this */
		m->m_extsize = -1;
		free(m->m_ext);
		free(m);
		kmock_mbufs--;
	}
}

void
ml_enqueue(struct mbuf_list *ml, struct mbuf *m)
{
	m->m_nextpkt = NULL;
	if (ml->tail != NULL)
		ml->tail->m_nextpkt = m;
	else
		ml->head = m;
	ml->tail = m;
	ml->n++;
}

static struct mbuf *
ml_dequeue(struct mbuf_list *ml)
{
	struct mbuf *m = ml->head;

	if (m != NULL) {
		if ((ml->head = m->m_nextpkt) == NULL)
			ml->tail = NULL;
		ml->n--;
		m->m_nextpkt = NULL;
	}
	return (m);
}

void
if_input(struct ifnet *ifp, struct mbuf_list *ml)
{
	struct mbuf *m;

	(void)ifp;
	while ((m = ml_dequeue(ml)) != NULL) {
		kmock_input_pkts++;
		m_freem(m);
	}
}

void	if_attach(struct ifnet *ifp) { ifp->attached = 1; ifp->if_snd.ifq_if = ifp; ifp->if_snd.ifq_softnet = kmock_softnet; }
void	if_detach(struct ifnet *ifp) { ifq_purge(&ifp->if_snd); ifp->attached = 0; }
void	ether_ifattach(struct ifnet *ifp) { (void)ifp; }
void	ether_ifdetach(struct ifnet *ifp) { (void)ifp; }
void	if_link_state_change(struct ifnet *ifp) { (void)ifp; }
int	ether_ioctl(struct ifnet *ifp, struct arpcom *ac, u_long cmd, caddr_t data) { (void)ifp; (void)ac; (void)cmd; (void)data; return (ENOTTY); }

void
ifq_barrier(struct ifqueue *ifq)
{
	ifq->barriers++;
	if (kmock_barrier_hook != NULL)
		kmock_barrier_hook(ifq);
}

void
ifq_purge(struct ifqueue *ifq)
{
	struct mbuf *m;

	ifq->purges++;
	while ((m = ml_dequeue(&ifq->q)) != NULL)
		m_freem(m);
}

int	ifq_empty(struct ifqueue *ifq) { return (ifq->q.n == 0); }

struct mbuf *
ifq_dequeue(struct ifqueue *ifq)
{
	struct mbuf *m = ml_dequeue(&ifq->q);

	if (m != NULL && kmock_dequeue_hook != NULL)
		kmock_dequeue_hook(ifq);
	return (m);
}

void	ifq_start(struct ifqueue *ifq) { ifq->ifq_if->if_qstart(ifq); }
void	kmock_ifq_put(struct ifqueue *ifq, struct mbuf *m) { ml_enqueue(&ifq->q, m); }
int	in4_cksum(struct mbuf *m, uint8_t p, int off, int len) { (void)m; (void)p; (void)off; (void)len; return (0x1234); }
int	in6_cksum(struct mbuf *m, uint8_t p, uint32_t off, uint32_t len) { (void)m; (void)p; (void)off; (void)len; return (0x1234); }
struct pmap *pmap_kernel(void) { return (NULL); }
int	pmap_extract(struct pmap *pm, vaddr_t va, paddr_t *pa) { (void)pm; *pa = va; return (1); }

void	(*kmock_finalize_hook)(void);
unsigned kmock_finalize_waits;

void
refcnt_finalize(struct refcnt *r, const char *wmesg)
{
	(void)wmesg;
	assert(r->refs > 0);
	r->refs--;		/* the object's own reference */
	if (r->refs > 0) {
		kmock_finalize_waits++;
		if (kmock_finalize_hook == NULL) {
			fprintf(stderr, "kmock: refcnt_finalize would wait for ever\n");
			abort();
		}
		kmock_finalize_hook();
	}
}

/* The raw xenstore call of /dev/xen/xenstore: answers with the request's own payload, or as scripted. */
const char	*kmock_xsraw_error;	/* answer XS_ERROR with this text */
unsigned	kmock_xsraw_calls[XS_MAX];

int
xs_raw(struct xs_transaction *xst, uint32_t type, void *req, uint32_t reqlen, void *rep, uint32_t *replen,
    uint32_t *reptype)
{
	(void)xst;
	if (type >= XS_MAX || type == XS_EVENT)
		return (EINVAL);
	kmock_xsraw_calls[type]++;
	if (kmock_xsraw_error != NULL) {
		*reptype = XS_ERROR;
		*replen = strlen(kmock_xsraw_error) + 1;
		memcpy(rep, kmock_xsraw_error, *replen);
		return (0);
	}
	*reptype = type;
	assert(reqlen <= *replen);
	memcpy(rep, req, reqlen);
	*replen = reqlen;
	return (0);
}

void
kmock_reset(void)
{
	kmock_finalize_hook = NULL;
	kmock_evstatus = EVTCHNSTAT_closed;
	kmock_evstatus_dom = 0;
	kmock_ev_sends = 0;
	kmock_finalize_waits = 0;
	kmock_xsraw_error = NULL;
	memset(kmock_xsraw_calls, 0, sizeof(kmock_xsraw_calls));
	kmock_xs_reset();
	kmock_tasks = NULL;
	kmock_spl = 0;
	kmock_splx_hook = NULL;
	kmock_sleep_hook = NULL;
	kmock_barrier_hook = NULL;
	kmock_dequeue_hook = NULL;
	kmock_timeouts_armed = 0;
	kmock_port_state = 0;
	kmock_intr_est = 0;
	kmock_ev_signals = kmock_ev_schedules = kmock_ev_after_close = kmock_ev_closes = 0;
	kmock_gcopy_calls = kmock_gcopy_ops = kmock_ring_unmapped = 0;
	kmock_fullbarriers = kmock_weakbarriers = kmock_wakeups = 0;
	kmock_input_pkts = 0;
	kmock_mbuf_fail = 0;
	kmock_watch_fail = 0;
}
