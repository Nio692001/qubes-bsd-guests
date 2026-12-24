/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 4: FreeBSD/OPNsense and OpenBSD qvhci transfer state-machine fuzzer.
 *
 * Faithfully extracts the transfer queue, ID assignment, read/write/complete,
 * timeout, abort, and unplug logic from:
 *  - freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/qvhci.c (identical in OPNsense)
 *  - openbsd/kernel/qvhci/qvhci.c
 *
 * Builds under both ASan+UBSan (libFuzzer) and TSan (standalone runner with
 * concurrent write/timeout/unplug threads).
 */
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/queue.h>

#include "fuzz_util.h"
#include "qvhci.h"

#define UE_ADDR             0x0fU
#define UE_DIR_IN           0x80U
#define UE_GET_DIR(a)       ((a) & 0x80U)
#define UE_GET_ADDR(a)      ((a) & 0x0fU)
#define UE_XFERTYPE         0x03U
#define UE_GET_XFERTYPE(a)  ((a) & 0x03U)
#define UT_READ             0x80U
#define UT_WRITE_DEVICE     0x00U
#define UR_SET_ADDRESS      0x05U
#define URQ_REQUEST         0x01U

#define USB_ERR_NORMAL_COMPLETION 0
#define USB_ERR_INVAL             1
#define USB_ERR_TIMEOUT           2
#define USB_ERR_CANCELLED         3
#define USB_ERR_STALLED           4
#define USB_ERR_IOERROR           5

#define MIN_U(a, b) ((a) < (b) ? (a) : (b))

/* Simulated uio supporting short buffer (EMSGSIZE) and copy fault (EFAULT). */
struct mock_uio {
	uint8_t *buf;
	size_t   cap;
	size_t   off;
	size_t   uio_resid;
	int      fail_efault;
};

static int mock_uiomove_out(const void *src, size_t n, struct mock_uio *uio)
{
	if (uio->fail_efault)
		return EFAULT;
	if (n > uio->uio_resid || uio->off + n > uio->cap)
		return EMSGSIZE;
	memcpy(uio->buf + uio->off, src, n);
	uio->off += n;
	uio->uio_resid -= n;
	return 0;
}

static int mock_uiomove_in(void *dst, size_t n, struct mock_uio *uio)
{
	if (uio->fail_efault)
		return EFAULT;
	if (n > uio->uio_resid || uio->off + n > uio->cap)
		return EINVAL;
	memcpy(dst, uio->buf + uio->off, n);
	uio->off += n;
	uio->uio_resid -= n;
	return 0;
}

/* =========================================================================
 * Part A: FreeBSD / OPNsense qvhci.c state machine
 * ========================================================================= */

#define FBSD_MAX_FRAMES 4
#define FBSD_MAX_XFER   16
#define FBSD_BUF_MAX    2048

struct fbsd_td {
	uint32_t id;
	uint8_t  sent;
};

struct fbsd_xfer {
	struct fbsd_td  td;
	struct fbsd_td *td_transfer_first;
	uint8_t         endpointno;
	uint8_t         bmAttributes;
	uint32_t        interval;
	uint32_t        nframes;
	uint32_t        aframes;
	uint32_t        frlengths[FBSD_MAX_FRAMES];
	uint8_t        *frbufs[FBSD_MAX_FRAMES];
	size_t          frcaps[FBSD_MAX_FRAMES];
	int             control_xfr;
	int             control_hdr;
	int             control_act;
	int             in_queue;
	int             done_count;
	int             done_err;
	TAILQ_ENTRY(fbsd_xfer) wait_entry;
};

struct fbsd_softc {
	pthread_mutex_t bus_mtx;
	pthread_mutex_t rlock;
	pthread_mutex_t wlock;
	TAILQ_HEAD(, fbsd_xfer) intr_q;
	uint8_t  p_connected, p_enabled, p_speed, c_connect;
	int      sc_open;
	uint32_t sc_nextid;
	uint8_t  sc_rbuf[sizeof(struct qvhci_req) + FBSD_BUF_MAX];
	uint8_t  sc_wbuf[FBSD_BUF_MAX];
};

static uint32_t fbsd_data_len(struct fbsd_xfer *x, uint32_t first)
{
	uint32_t len = 0;

	for (uint32_t n = first; n < x->nframes; n++)
		len += x->frlengths[n];
	return len;
}

static void fbsd_done(struct fbsd_softc *sc, struct fbsd_xfer *x, int err)
{
	if (x->in_queue) {
		TAILQ_REMOVE(&sc->intr_q, x, wait_entry);
		x->in_queue = 0;
	}
	x->done_count++;
	x->done_err = err;
}

static struct fbsd_xfer *fbsd_find(struct fbsd_softc *sc, uint32_t id)
{
	struct fbsd_xfer *x;

	TAILQ_FOREACH(x, &sc->intr_q, wait_entry) {
		struct fbsd_td *td = x->td_transfer_first;

		if (!td)
			continue;
		if (id != 0 ? td->id == id : !td->sent)
			return x;
	}
	return NULL;
}

static void fbsd_fail_all(struct fbsd_softc *sc)
{
	struct fbsd_xfer *x;

again:
	TAILQ_FOREACH(x, &sc->intr_q, wait_entry) {
		fbsd_done(sc, x, USB_ERR_IOERROR);
		goto again;
	}
}

static uint32_t fbsd_newid(struct fbsd_softc *sc)
{
	uint32_t id;

	do {
		id = ++sc->sc_nextid;
	} while (id == 0 || fbsd_find(sc, id) != NULL);
	return id;
}

/* FreeBSD qvhci.c:129-189 */
static void fbsd_start(struct fbsd_softc *sc, struct fbsd_xfer *x)
{
	struct fbsd_td *td = x->td_transfer_first;

	if (!sc->p_connected || !sc->p_enabled || sc->sc_open == 0) {
		fbsd_done(sc, x, USB_ERR_IOERROR);
		return;
	}
	if (x->control_xfr) {
		if (!x->control_hdr) {
			x->aframes = x->nframes;
			fbsd_done(sc, x, USB_ERR_NORMAL_COMPLETION);
			return;
		}
		if (x->nframes == 0 || x->frlengths[0] != 8 || x->control_act) {
			fbsd_done(sc, x, USB_ERR_INVAL);
			return;
		}
		if (x->frbufs[0][0] == UT_WRITE_DEVICE &&
		    x->frbufs[0][1] == UR_SET_ADDRESS) {
			x->aframes = x->nframes;
			fbsd_done(sc, x, USB_ERR_NORMAL_COMPLETION);
			return;
		}
	}
	td->id = fbsd_newid(sc);
	td->sent = 0;
	if (!x->in_queue) {
		TAILQ_INSERT_TAIL(&sc->intr_q, x, wait_entry);
		x->in_queue = 1;
	}
#ifndef FUZZ_CHECK_CLEAN_PATH
	if (td->id == 0)
		FUZZ_BUG("qvhci_fbsd_id_zero_wrap",
		    "FreeBSD qvhci_start assigned td->id == 0 on uint32 wrap");
#endif
}

/* FreeBSD qvhci.c:651-731 */
static int fbsd_cdev_read(struct fbsd_softc *sc, struct mock_uio *uio)
{
	struct qvhci_req *rq = (struct qvhci_req *)sc->sc_rbuf;
	struct fbsd_xfer *x;
	struct fbsd_td *td;
	uint32_t len, n, off, id;
	int error = 0;

	pthread_mutex_lock(&sc->rlock);
	pthread_mutex_lock(&sc->bus_mtx);
	x = fbsd_find(sc, 0);
	if (!x) {
		error = EWOULDBLOCK;
		pthread_mutex_unlock(&sc->bus_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return error;
	}
	td = x->td_transfer_first;
	memset(rq, 0, sizeof(*rq));
	rq->magic = QVHCI_MAGIC;
	rq->id = td->id;
	rq->ep = x->endpointno & UE_ADDR;
	rq->type = x->bmAttributes & UE_XFERTYPE;
	rq->interval = x->interval;
	if (x->control_xfr) {
		memcpy(rq->setup, x->frbufs[0], 8);
		rq->dir = (rq->setup[0] & UT_READ) ? 1 : 0;
		len = fbsd_data_len(x, 1);
		n = 1;
	} else {
		rq->dir = (UE_GET_DIR(x->endpointno) == UE_DIR_IN) ? 1 : 0;
		len = fbsd_data_len(x, 0);
		n = 0;
	}
	if (len > FBSD_BUF_MAX) {
		fbsd_done(sc, x, USB_ERR_INVAL);
		pthread_mutex_unlock(&sc->bus_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return EAGAIN;
	}
	rq->len = len;
	if (uio->uio_resid < sizeof(*rq) + (rq->dir ? 0 : len)) {
		pthread_mutex_unlock(&sc->bus_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return EMSGSIZE;
	}
	off = (uint32_t)sizeof(*rq);
	if (!rq->dir) {
		for (; n < x->nframes; n++) {
			memcpy(sc->sc_rbuf + off, x->frbufs[n], x->frlengths[n]);
			off += x->frlengths[n];
		}
	}
	id = td->id;
	td->sent = 1;
	pthread_mutex_unlock(&sc->bus_mtx);
	error = mock_uiomove_out(sc->sc_rbuf, off, uio);
	if (error) {
		pthread_mutex_lock(&sc->bus_mtx);
		if ((x = fbsd_find(sc, id)) != NULL)
			x->td_transfer_first->sent = 0;
		pthread_mutex_unlock(&sc->bus_mtx);
	}
	pthread_mutex_unlock(&sc->rlock);

#ifndef FUZZ_CHECK_CLEAN_PATH
	if (error == EMSGSIZE || error == EFAULT) {
		pthread_mutex_lock(&sc->bus_mtx);
		if ((x = fbsd_find(sc, id)) != NULL && x->td_transfer_first->sent == 1) {
			pthread_mutex_unlock(&sc->bus_mtx);
			FUZZ_BUG("qvhci_fbsd_sent_not_restored",
			    "FreeBSD qvhci_cdev_read left td->sent=1 after error=%d",
			    error);
		} else {
			pthread_mutex_unlock(&sc->bus_mtx);
		}
	}
#endif
	return error;
}

static int fbsd_status(int32_t st)
{
	switch (st) {
	case 0: return USB_ERR_NORMAL_COMPLETION;
	case -32: return USB_ERR_STALLED;
	case -2: case -104: return USB_ERR_CANCELLED;
	case -110: return USB_ERR_TIMEOUT;
	case -121: return USB_ERR_NORMAL_COMPLETION;
	default: return USB_ERR_IOERROR;
	}
}

/* FreeBSD qvhci.c:672-724 */
static int fbsd_cdev_write(struct fbsd_softc *sc, struct mock_uio *uio)
{
	struct qvhci_rsp rs;
	struct fbsd_xfer *x;
	uint32_t n, off, take;
	int error;

	if (uio->uio_resid < sizeof(rs) || uio->uio_resid > sizeof(rs) + FBSD_BUF_MAX)
		return EINVAL;
	pthread_mutex_lock(&sc->wlock);
	error = mock_uiomove_in(&rs, sizeof(rs), uio);
	if (error == 0 && (rs.magic != QVHCI_MAGIC || rs.actual > FBSD_BUF_MAX ||
	    rs.actual != uio->uio_resid))
		error = EINVAL;
	if (error == 0 && rs.actual)
		error = mock_uiomove_in(sc->sc_wbuf, rs.actual, uio);
	if (error) {
		pthread_mutex_unlock(&sc->wlock);
		return error;
	}
	pthread_mutex_lock(&sc->bus_mtx);
	x = fbsd_find(sc, rs.id);
	if (x != NULL && x->td_transfer_first->sent) {
		n = x->control_xfr ? 1 : 0;
		off = 0;
		if (x->control_xfr) {
			uint8_t bm = x->frbufs[0][0];
			if (!(bm & UT_READ))
				rs.actual = fbsd_data_len(x, 1);
			else
				goto in_copy;
		} else if (UE_GET_DIR(x->endpointno) != UE_DIR_IN) {
			rs.actual = fbsd_data_len(x, 0);
		} else {
in_copy:
			for (; n < x->nframes; n++) {
				take = MIN_U(x->frlengths[n], rs.actual - off);
				if (take)
					memcpy(x->frbufs[n], sc->sc_wbuf + off, take);
				x->frlengths[n] = take;
				off += take;
			}
		}
		x->aframes = x->nframes;
		fbsd_done(sc, x, fbsd_status(rs.status));
	}
	pthread_mutex_unlock(&sc->bus_mtx);
	pthread_mutex_unlock(&sc->wlock);
	return 0;
}

static void fbsd_unplug(struct fbsd_softc *sc)
{
	pthread_mutex_lock(&sc->bus_mtx);
	if (sc->p_connected) {
		sc->p_connected = 0;
		sc->p_enabled = 0;
		sc->c_connect = 1;
		fbsd_fail_all(sc);
	}
	pthread_mutex_unlock(&sc->bus_mtx);
}

/* FreeBSD qvhci.c:572-591 */
static int fbsd_cdev_ioctl_attach(struct fbsd_softc *sc, int speed)
{
	int error = 0;

	if (speed < QVHCI_SPEED_LOW || speed > QVHCI_SPEED_HIGH)
		return EINVAL;
	pthread_mutex_lock(&sc->bus_mtx);
	if (sc->p_connected) {
		error = EBUSY;
	} else {
		sc->p_connected = 1;
		sc->p_enabled = 1;
		sc->p_speed = (uint8_t)speed;
		sc->c_connect = 1;
	}
	pthread_mutex_unlock(&sc->bus_mtx);
	return error;
}

/* =========================================================================
 * Part B: OpenBSD qvhci.c state machine
 * ========================================================================= */

#define OBSD_BUF_MAX 2048

struct obsd_xfer {
	uint32_t id;
	int      sent;
	int      in_pend;
	uint8_t  ep_addr;
	uint8_t  ep_attr;
	uint32_t interval;
	uint32_t length;
	uint32_t actlen;
	uint8_t  rqflags;
	uint8_t  request[8];
	uint8_t *dmabuf;
	int      status;
	int      done_count;
	TAILQ_ENTRY(obsd_xfer) q;
};

struct obsd_softc {
	pthread_mutex_t spl_mtx; /* models splusb()/splx() */
	pthread_mutex_t rlock;
	pthread_mutex_t wlock;
	uint8_t  p_connected, p_enabled, p_speed, c_connect;
	int      sc_open;
	uint32_t sc_nextid;
	TAILQ_HEAD(, obsd_xfer) sc_pend;
	uint8_t  sc_rbuf[sizeof(struct qvhci_req) + OBSD_BUF_MAX];
	uint8_t  sc_wbuf[OBSD_BUF_MAX];
};

/* OpenBSD qvhci.c:491-513 */
static void obsd_complete_locked(struct obsd_softc *sc, struct obsd_xfer *qx, int st)
{
	if (qx->id == 0)
		return;
	if (!qx->in_pend)
		FUZZ_BUG("qvhci_obsd_double_complete",
		    "OpenBSD qvhci_complete removed xfer not in sc_pend (concurrent race)");
	TAILQ_REMOVE(&sc->sc_pend, qx, q);
	qx->in_pend = 0;
	qx->id = 0;
	qx->status = st;
	qx->done_count++;
}

static void obsd_complete(struct obsd_softc *sc, struct obsd_xfer *qx, int st)
{
	pthread_mutex_lock(&sc->spl_mtx);
	obsd_complete_locked(sc, qx, st);
	pthread_mutex_unlock(&sc->spl_mtx);
}

/* OpenBSD qvhci.c:518-584 */
static int obsd_dev_start(struct obsd_softc *sc, struct obsd_xfer *qx)
{
	struct obsd_xfer *o;

	pthread_mutex_lock(&sc->spl_mtx);
	if (!sc->p_connected || !sc->sc_open) {
		pthread_mutex_unlock(&sc->spl_mtx);
		return USB_ERR_IOERROR;
	}
	if ((qx->rqflags & URQ_REQUEST) &&
	    qx->request[0] == UT_WRITE_DEVICE &&
	    qx->request[1] == UR_SET_ADDRESS) {
		qx->actlen = 0;
		qx->status = USB_ERR_NORMAL_COMPLETION;
		qx->done_count++;
		pthread_mutex_unlock(&sc->spl_mtx);
		return USB_ERR_NORMAL_COMPLETION;
	}
	do {
		qx->id = ++sc->sc_nextid;
		TAILQ_FOREACH(o, &sc->sc_pend, q)
			if (o->id == qx->id)
				break;
	} while (qx->id == 0 || o != NULL);
	qx->sent = 0;
	TAILQ_INSERT_TAIL(&sc->sc_pend, qx, q);
	qx->in_pend = 1;
	pthread_mutex_unlock(&sc->spl_mtx);
	return 0;
}

/* OpenBSD qvhci.c:612-618 */
static void obsd_timeout(struct obsd_softc *sc, struct obsd_xfer *qx)
{
	obsd_complete(sc, qx, USB_ERR_TIMEOUT);
}

/* OpenBSD qvhci.c:648-663 */
static void obsd_unplug(struct obsd_softc *sc)
{
	struct obsd_xfer *qx;

	pthread_mutex_lock(&sc->spl_mtx);
	if (!sc->p_connected) {
		pthread_mutex_unlock(&sc->spl_mtx);
		return;
	}
	sc->p_connected = 0;
	sc->p_enabled = 0;
	sc->c_connect = 1;
	while ((qx = TAILQ_FIRST(&sc->sc_pend)) != NULL)
		obsd_complete_locked(sc, qx, USB_ERR_IOERROR);
	pthread_mutex_unlock(&sc->spl_mtx);
}

/* OpenBSD qvhci.c:699-788 */
static int obsd_read(struct obsd_softc *sc, struct mock_uio *uio)
{
	struct qvhci_req *rq = (struct qvhci_req *)sc->sc_rbuf;
	struct obsd_xfer *qx;
	uint32_t off, id;
	int error;

	pthread_mutex_lock(&sc->rlock);
	pthread_mutex_lock(&sc->spl_mtx);
	TAILQ_FOREACH(qx, &sc->sc_pend, q)
		if (!qx->sent)
			break;
	if (!qx) {
		pthread_mutex_unlock(&sc->spl_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return EWOULDBLOCK;
	}
	memset(rq, 0, sizeof(*rq));
	rq->magic = QVHCI_MAGIC;
	rq->id = qx->id;
	rq->ep = UE_GET_ADDR(qx->ep_addr);
	rq->type = UE_GET_XFERTYPE(qx->ep_attr);
	rq->interval = qx->interval;
	rq->len = qx->length;
	if (qx->rqflags & URQ_REQUEST) {
		memcpy(rq->setup, qx->request, 8);
		rq->dir = (qx->request[0] & UT_READ) ? 1 : 0;
	} else {
		rq->dir = UE_GET_DIR(qx->ep_addr) == UE_DIR_IN;
	}
	off = (uint32_t)sizeof(*rq);
	if (rq->len > OBSD_BUF_MAX) {
		obsd_complete_locked(sc, qx, USB_ERR_INVAL);
		pthread_mutex_unlock(&sc->spl_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return EAGAIN;
	}
	if (!rq->dir)
		off += rq->len;
	if (uio->uio_resid < off) {
		pthread_mutex_unlock(&sc->spl_mtx);
		pthread_mutex_unlock(&sc->rlock);
		return EMSGSIZE;
	}
	if (!rq->dir && rq->len)
		memcpy(sc->sc_rbuf + sizeof(*rq), qx->dmabuf, rq->len);
	id = qx->id;
	qx->sent = 1;
	pthread_mutex_unlock(&sc->spl_mtx);
	error = mock_uiomove_out(sc->sc_rbuf, off, uio);
	if (error) {
		pthread_mutex_lock(&sc->spl_mtx);
		TAILQ_FOREACH(qx, &sc->sc_pend, q)
			if (qx->id == id) {
				qx->sent = 0;
				break;
			}
		pthread_mutex_unlock(&sc->spl_mtx);
	}
	pthread_mutex_unlock(&sc->rlock);

#ifndef FUZZ_CHECK_CLEAN_PATH
	if (error == EMSGSIZE || error == EFAULT) {
		pthread_mutex_lock(&sc->spl_mtx);
		TAILQ_FOREACH(qx, &sc->sc_pend, q)
			if (qx->id == id && qx->sent == 1)
				break;
		int stuck = (qx != NULL);
		pthread_mutex_unlock(&sc->spl_mtx);
		if (stuck)
			FUZZ_BUG("qvhci_obsd_sent_not_restored",
			    "OpenBSD qvhciread left qx->sent=1 after error=%d",
			    error);
	}
#endif
	return error;
}

/* OpenBSD qvhci.c:803-848 */
static int obsd_write(struct obsd_softc *sc, struct mock_uio *uio, int yield_win)
{
	struct qvhci_rsp rs;
	struct obsd_xfer *qx;
	int error;

	if (uio->uio_resid < sizeof(rs) || uio->uio_resid > sizeof(rs) + OBSD_BUF_MAX)
		return EINVAL;
	if ((error = mock_uiomove_in(&rs, sizeof(rs), uio)) != 0)
		return error;
	if (rs.magic != QVHCI_MAGIC || rs.actual > OBSD_BUF_MAX ||
	    rs.actual != uio->uio_resid)
		return EINVAL;
	pthread_mutex_lock(&sc->wlock);
	if (rs.actual && (error = mock_uiomove_in(sc->sc_wbuf, rs.actual, uio)) != 0) {
		pthread_mutex_unlock(&sc->wlock);
		return error;
	}
	if (yield_win)
		sched_yield();
	pthread_mutex_lock(&sc->spl_mtx);
	TAILQ_FOREACH(qx, &sc->sc_pend, q)
		if (qx->id == rs.id && qx->sent)
			break;
	if (qx != NULL) {
		if ((qx->rqflags & URQ_REQUEST) ? (qx->request[0] & UT_READ) :
		    UE_GET_DIR(qx->ep_addr) == UE_DIR_IN) {
			qx->actlen = MIN_U(rs.actual, qx->length);
			if (qx->actlen)
				memcpy(qx->dmabuf, sc->sc_wbuf, qx->actlen);
		} else {
			qx->actlen = qx->length;
		}
		obsd_complete_locked(sc, qx, fbsd_status(rs.status));
	}
	pthread_mutex_unlock(&sc->spl_mtx);
	pthread_mutex_unlock(&sc->wlock);
	return 0;
}

/* ---- Concurrent worker for TSan / threaded write+timeout+unplug tests ---- */
struct race_ctx {
	struct obsd_softc *osc;
	struct obsd_xfer  *qx;
	struct fbsd_softc *fsc;
	uint8_t            op;
	uint32_t           id;
	uint8_t            payload[64];
};

static void *race_worker(void *arg)
{
	struct race_ctx *rc = arg;

	if (rc->op & 1) {
		/* Concurrent OpenBSD timeout or unplug while obsd_write runs. */
		if (rc->op & 2)
			obsd_timeout(rc->osc, rc->qx);
		else
			obsd_unplug(rc->osc);
	} else if (rc->op & 4) {
		/* Concurrent second obsd_write sharing sc_wbuf. */
		uint8_t wbuf[sizeof(struct qvhci_rsp) + 32];
		struct qvhci_rsp *rs = (struct qvhci_rsp *)wbuf;
		rs->magic = QVHCI_MAGIC;
		rs->id = rc->id;
		rs->status = 0;
		rs->actual = 32;
		memcpy(wbuf + sizeof(*rs), rc->payload, 32);
		struct mock_uio uio = { wbuf, sizeof(wbuf), 0, sizeof(wbuf), 0 };
		(void)obsd_write(rc->osc, &uio, 0);
	} else {
		/* Concurrent FreeBSD ioctl attach vs unplug. */
		(void)fbsd_cdev_ioctl_attach(rc->fsc, QVHCI_SPEED_HIGH);
	}
	return NULL;
}

void fuzz_register_seeds(void (*add)(const uint8_t *, size_t))
{
	uint8_t s1[48] = { 1, 0, 1, 3, 0xff, 0xff, 0xff, 0xfe };
	uint8_t s2[48] = { 3, 1, 5, 7, 0x00, 0x00, 0x00, 0x01 };

	add(s1, sizeof(s1));
	add(s2, sizeof(s2));
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t flags = fuzz_u8(&c);
	uint8_t which = fuzz_u8(&c);
	uint8_t nxfers = (uint8_t)(1 + (fuzz_u8(&c) % 6));
	uint8_t race_op = fuzz_u8(&c);
	uint32_t init_nextid = fuzz_u32(&c);

	struct fbsd_softc fsc;
	memset(&fsc, 0, sizeof(fsc));
	pthread_mutex_init(&fsc.bus_mtx, NULL);
	pthread_mutex_init(&fsc.rlock, NULL);
	pthread_mutex_init(&fsc.wlock, NULL);
	TAILQ_INIT(&fsc.intr_q);
	fsc.sc_open = 1;
	fsc.p_connected = 1;
	fsc.p_enabled = 1;
#if defined(FUZZ_CHECK_CLEAN_PATH) || defined(FUZZ_TSAN)
	fsc.sc_nextid = init_nextid & 0x00ffffffU;
#else
	fsc.sc_nextid = (flags & 1) ? 0xfffffffeU : init_nextid;
#endif

	struct fbsd_xfer fxfers[6];
	memset(fxfers, 0, sizeof(fxfers));
	for (uint8_t i = 0; i < nxfers; i++) {
		fxfers[i].td_transfer_first = &fxfers[i].td;
		fxfers[i].control_xfr = fuzz_u8(&c) & 1;
		fxfers[i].control_hdr = 1;
		fxfers[i].endpointno = (uint8_t)((fuzz_u8(&c) & 0x80U) | (1 + (i % 4)));
		fxfers[i].bmAttributes = (uint8_t)(fuzz_u8(&c) & 3U);
		fxfers[i].nframes = (uint32_t)(1 + (fuzz_u8(&c) % FBSD_MAX_FRAMES));
		if (fxfers[i].control_xfr && fxfers[i].nframes < 2)
			fxfers[i].nframes = 2;
		for (uint32_t f = 0; f < fxfers[i].nframes; f++) {
			uint32_t flen = (f == 0 && fxfers[i].control_xfr) ? 8U :
			    (uint32_t)(fuzz_u8(&c) % 128U);
			fxfers[i].frlengths[f] = flen;
			fxfers[i].frcaps[f] = flen ? flen : 1;
			fxfers[i].frbufs[f] = calloc(1, fxfers[i].frcaps[f]);
			if (fxfers[i].frbufs[f] && flen)
				fuzz_bytes(&c, fxfers[i].frbufs[f], flen);
		}
		pthread_mutex_lock(&fsc.bus_mtx);
		fbsd_start(&fsc, &fxfers[i]);
		pthread_mutex_unlock(&fsc.bus_mtx);
	}

	/* Exercise FreeBSD read/write cycles. */
	uint8_t rbuf[sizeof(struct qvhci_req) + FBSD_BUF_MAX];
	uint8_t wbuf[sizeof(struct qvhci_rsp) + FBSD_BUF_MAX];
	for (uint8_t step = 0; step < nxfers; step++) {
		uint8_t rmode = fuzz_u8(&c);
		size_t rcap = sizeof(rbuf);
		int efault = 0;
#if !defined(FUZZ_CHECK_CLEAN_PATH) && !defined(FUZZ_TSAN)
		if ((rmode & 7) == 1)
			rcap = sizeof(struct qvhci_req) - 4; /* trigger EMSGSIZE */
		else if ((rmode & 7) == 2)
			efault = 1; /* trigger EFAULT */
#else
		(void)rmode;
#endif
		struct mock_uio ruio = { rbuf, sizeof(rbuf), 0, rcap, efault };
		int err = fbsd_cdev_read(&fsc, &ruio);
		if (err == 0) {
			struct qvhci_req rq;
			memcpy(&rq, rbuf, sizeof(rq));
			struct qvhci_rsp rs;
			rs.magic = (flags & 2) ? QVHCI_MAGIC : fuzz_u32(&c);
			rs.id = (flags & 4) ? rq.id : fuzz_u32(&c);
			rs.status = (int32_t)fuzz_u32(&c);
			rs.actual = (uint32_t)(fuzz_u8(&c) % 128U);
			if (rs.magic != QVHCI_MAGIC)
				rs.magic = QVHCI_MAGIC;
			memcpy(wbuf, &rs, sizeof(rs));
			fuzz_bytes(&c, wbuf + sizeof(rs), rs.actual);
			struct mock_uio wuio = {
				wbuf, sizeof(wbuf), 0, sizeof(rs) + rs.actual, 0
			};
			(void)fbsd_cdev_write(&fsc, &wuio);
		}
	}

	/* Exercise OpenBSD qvhci state machine. */
	struct obsd_softc osc;
	memset(&osc, 0, sizeof(osc));
	pthread_mutex_init(&osc.spl_mtx, NULL);
	pthread_mutex_init(&osc.rlock, NULL);
	pthread_mutex_init(&osc.wlock, NULL);
	TAILQ_INIT(&osc.sc_pend);
	osc.sc_open = 1;
	osc.p_connected = 1;
	osc.p_enabled = 1;
	osc.sc_nextid = init_nextid;

	struct obsd_xfer ox;
	memset(&ox, 0, sizeof(ox));
	ox.ep_addr = UE_DIR_IN | 1;
	ox.ep_attr = 2;
	ox.length = (uint32_t)(16 + (fuzz_u8(&c) % 128U));
	ox.dmabuf = calloc(1, ox.length);
	if (ox.dmabuf) {
		(void)obsd_dev_start(&osc, &ox);
		uint8_t ormode = fuzz_u8(&c);
		size_t ocap = sizeof(rbuf);
		int oefault = 0;
#if !defined(FUZZ_CHECK_CLEAN_PATH) && !defined(FUZZ_TSAN)
		if ((ormode & 7) == 1)
			ocap = 8; /* EMSGSIZE */
		else if ((ormode & 7) == 2)
			oefault = 1; /* EFAULT */
#else
		(void)ormode;
#endif
		struct mock_uio ruio = { rbuf, sizeof(rbuf), 0, ocap, oefault };
		if (obsd_read(&osc, &ruio) == 0) {
			struct qvhci_req rq;
			memcpy(&rq, rbuf, sizeof(rq));
			struct qvhci_rsp rs;
			rs.magic = QVHCI_MAGIC;
			rs.id = rq.id;
			rs.status = 0;
			rs.actual = 32;
			memcpy(wbuf, &rs, sizeof(rs));
			fuzz_bytes(&c, wbuf + sizeof(rs), rs.actual);
			struct mock_uio wuio = {
				wbuf, sizeof(wbuf), 0, sizeof(rs) + rs.actual, 0
			};
#ifdef FUZZ_TSAN
			int do_race = 1;
#elif defined(FUZZ_CHECK_CLEAN_PATH)
			int do_race = 0;
#else
			int do_race = (which & 1) != 0;
#endif
			if (do_race) {
				struct race_ctx rctx;
				memset(&rctx, 0, sizeof(rctx));
				rctx.osc = &osc;
				rctx.qx = &ox;
				rctx.fsc = &fsc;
				rctx.op = race_op;
				rctx.id = rq.id;
				pthread_t thr;
				if (pthread_create(&thr, NULL, race_worker, &rctx) == 0) {
					if ((race_op & 5) == 0)
						fbsd_unplug(&fsc);
					else
						(void)obsd_write(&osc, &wuio, 1);
					pthread_join(thr, NULL);
				}
			} else {
				(void)obsd_write(&osc, &wuio, 0);
			}
		}
		obsd_unplug(&osc);
		free(ox.dmabuf);
	}

	fbsd_unplug(&fsc);
	for (uint8_t i = 0; i < nxfers; i++) {
		for (uint32_t f = 0; f < fxfers[i].nframes; f++)
			free(fxfers[i].frbufs[f]);
	}
	pthread_mutex_destroy(&osc.wlock);
	pthread_mutex_destroy(&osc.rlock);
	pthread_mutex_destroy(&osc.spl_mtx);
	pthread_mutex_destroy(&fsc.bus_mtx);
	pthread_mutex_destroy(&fsc.rlock);
	pthread_mutex_destroy(&fsc.wlock);
	(void)which;
	return 0;
}
