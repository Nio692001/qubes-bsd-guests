/* SPDX-License-Identifier: ISC */
/*
 * test_qvhci.c: the transfer queue and the device node of qvhci(4) as patch
 * 0031 carries them (test_qvhci_gen.py cuts the root hub out; the rest is the
 * series' text).  Review items T-011, T-012, T-013 and T-040 of 2026-12-23.
 * Only names the driver had before those fixes are used, so the test also
 * builds against the older series.
 */
#include "kmock.h"
#include "usbmock.h"

struct qvhci_softc;
static unsigned	root_intrs;
void	qvhci_root_intr(struct qvhci_softc *);

#include "qvhci_cut.c"
#include "kmock.c"
#include "ktest.h"

/* The root hub, cut out of the source: only the port-change report is called from what is left. */
void	qvhci_root_intr(struct qvhci_softc *sc) { (void)sc; root_intrs++; }
usbd_status qvhci_root_ctrl_transfer(struct usbd_xfer *x) { (void)x; return (USBD_INVAL); }
usbd_status qvhci_root_ctrl_start(struct usbd_xfer *x) { (void)x; return (USBD_INVAL); }
usbd_status qvhci_root_intr_transfer(struct usbd_xfer *x) { (void)x; return (USBD_INVAL); }
usbd_status qvhci_root_intr_start(struct usbd_xfer *x) { (void)x; return (USBD_INVAL); }
void	qvhci_root_intr_abort(struct usbd_xfer *x) { (void)x; }

int	pci_bus_dma_tag;
int	usbctlprint(void *aux, const char *pnp) { (void)aux; (void)pnp; return (0); }
struct device *config_found(struct device *d, void *aux, int (*pr)(void *, const char *)) { (void)aux; (void)pr; return (d); }
int	usbd_set_address(struct usbd_device *d, int a) { (void)d; (void)a; return (0); }

static unsigned	callbacks;
static unsigned	not_on_queue;	/* completions of a transfer that was not at the head of its pipe (the kernel asserts) */
static usbd_status last_status;

/* The stack's side of a transfer, as far as a host controller sees it. */
usbd_status
usb_insert_transfer(struct usbd_xfer *xfer)
{
	struct usbd_pipe *pipe = xfer->pipe;
	struct usbd_xfer **pp;

	xfer->next.sqe_next = NULL;
	for (pp = &pipe->queue.sqh_first; *pp != NULL; pp = &(*pp)->next.sqe_next)
		;
	*pp = xfer;
	if (pipe->running)
		return (USBD_IN_PROGRESS);
	pipe->running = 1;
	return (USBD_NORMAL_COMPLETION);
}

void
usb_transfer_complete(struct usbd_xfer *xfer)
{
	struct usbd_pipe *pipe = xfer->pipe;

	assert(kmock_spl > 0);
	xfer->completions++;
	if (!pipe->repeat) {
		if (pipe->queue.sqh_first == xfer)
			pipe->queue.sqh_first = xfer->next.sqe_next;
		else
			not_on_queue++;
	}
	xfer->done = 1;
	last_status = xfer->status;
	if (pipe->repeat) {
		callbacks++;
		pipe->methods->done(xfer);
	} else {
		pipe->methods->done(xfer);
		callbacks++;
	}
	if (xfer->status == USBD_IOERROR || pipe->queue.sqh_first == NULL || pipe->repeat)
		pipe->running = 0;
}

static struct qvhci_softc	*sc;
static void			*devs[1];
static struct proc		 root, user = { 1000 };
static usb_endpoint_descriptor_t ed_bulk_in = { 7, 5, UE_DIR_IN | 1, UE_BULK, { 0, 2 }, 0 };
static usb_endpoint_descriptor_t ed_intr_in = { 7, 5, UE_DIR_IN | 2, UE_INTERRUPT, { 8, 0 }, 10 };
static struct usbd_endpoint	 ep_bulk = { &ed_bulk_in }, ep_intr = { &ed_intr_in };
static struct usbd_device	 udev;
static struct usbd_pipe		 pipe_bulk, pipe_intr;
static char			 dma[4096];

static void
plug(void)
{
	int speed = QVHCI_SPEED_HIGH;

	assert(qvhciioctl(0, QVHCI_ATTACH, (caddr_t)&speed, 0, &root) == 0);
	sc->p_enabled = 1;		/* what the hub's port reset does */
}

static void
fresh(void)
{
	kmock_reset();
	sc = calloc(1, 4096);
	devs[0] = sc;
	qvhci_cd.cd_devs = devs;
	qvhci_cd.cd_ndevs = 1;
	qvhci_attach(NULL, (struct device *)sc, NULL);
	udev.bus = &sc->sc_bus;
	udev.depth = 1;
	memset(&pipe_bulk, 0, sizeof(pipe_bulk));
	memset(&pipe_intr, 0, sizeof(pipe_intr));
	pipe_bulk.device = pipe_intr.device = &udev;
	pipe_bulk.endpoint = &ep_bulk;
	pipe_intr.endpoint = &ep_intr;
	pipe_intr.repeat = 1;
	pipe_bulk.methods = pipe_intr.methods = &qvhci_dev_methods;
	callbacks = not_on_queue = 0;
	assert(qvhciopen(0, 0, 0, &root) == 0);
	plug();
}

static struct qvhci_xfer *
submit(struct usbd_pipe *pipe, uint32_t len, uint32_t timeout, usbd_status *errp)
{
	struct qvhci_xfer *qx = (struct qvhci_xfer *)qvhci_allocx(&sc->sc_bus);
	usbd_status err;

	qx->xfer.pipe = pipe;
	qx->xfer.device = &udev;
	qx->xfer.length = len;
	qx->xfer.timeout = timeout;
	qx->xfer.dmabuf.kaddr = dma;
	err = pipe->methods->transfer(&qx->xfer);
	if (errp != NULL)
		*errp = err;
	return (qx);
}

static int
rd(char *buf, size_t len, int flag, int fail, size_t *got)
{
	struct uio uio = { buf, len, 0, fail, 0 };
	int error = qvhciread(0, &uio, flag);

	if (got != NULL)
		*got = uio.done;
	return (error);
}

static int
answer(uint32_t id, int32_t status, uint32_t actual)
{
	char buf[sizeof(struct qvhci_rsp) + 64];
	struct qvhci_rsp rs = { QVHCI_MAGIC, id, status, actual };
	struct uio uio = { buf, sizeof(rs) + actual, 0, 0, 1 };

	memset(buf, 0x42, sizeof(buf));
	memcpy(buf, &rs, sizeof(rs));
	return (qvhciwrite(0, &uio, 0));
}

static struct qvhci_xfer	*due;

static void
timeout_comes_due(void)
{
	kmock_fire(&due->xfer.timeout_handle);
}

/* T-011: an answer and the transfer's timeout at the same moment complete it once. */
static void
t011_answer_and_timeout_complete_once(void)
{
	char buf[256];
	struct qvhci_req *rq = (struct qvhci_req *)buf;
	struct qvhci_xfer *qx;
	size_t got;

	fresh();
	qx = submit(&pipe_bulk, 8, 5000, NULL);
	CHECK(rd(buf, sizeof(buf), IO_NDELAY, 0, &got) == 0 && got == sizeof(*rq) && rq->magic == QVHCI_MAGIC &&
	    rq->len == 8 && rq->dir == 1, "the request as read");
	/* the timeout expires while the write is at splusb: it runs when the level drops */
	due = qx;
	kmock_splx_hook = timeout_comes_due;
	CHECK(answer(rq->id, 0, 8) == 0, "the answer");
	CHECK(qx->xfer.completions == 1 && not_on_queue == 0, "the transfer was completed %d times", qx->xfer.completions);
	CHECK(qx->xfer.status == USBD_NORMAL_COMPLETION, "its status is %d, not the answer's", qx->xfer.status);
	CHECK(kmock_spl == 0, "left at a raised level");
}

/* T-011: only root opens the node. */
static void
t011_open_is_for_root(void)
{
	fresh();
	CHECK(qvhciclose(0, 0, 0, &root) == 0, "close");
	CHECK(qvhciopen(0, 0, 0, &user) == EPERM, "a user that is not root opened the node");
	CHECK(qvhciopen(0, 0, 0, &root) == 0, "root");
}

/* T-012: a request the caller did not get is still there for the next read. */
static void
t012_undelivered_request_stays_unsent(void)
{
	char buf[256];
	struct qvhci_req *rq = (struct qvhci_req *)buf;
	struct qvhci_xfer *qx;
	size_t got;
	int error;

	fresh();
	qx = submit(&pipe_intr, 8, 0, NULL);	/* no timeout: nothing else would ever end it */
	CHECK(rd(buf, 8, IO_NDELAY, 0, &got) == EMSGSIZE, "a buffer too small for the request");
	error = rd(buf, sizeof(buf), IO_NDELAY, EFAULT, &got);
	CHECK(error == EFAULT, "after the short read the request is gone (%d)", error);
	error = rd(buf, sizeof(buf), IO_NDELAY, 0, &got);
	CHECK(error == 0 && got == sizeof(*rq), "after a failed copy the request is gone (%d): it can never be answered", error);
	CHECK(qx->sent == 1, "and now it is sent");
}

static int	naps;
static struct qvhci_xfer *later;

static int
unplug_and_replug_while_asleep(const void *id, const char *wmesg)
{
	(void)id; (void)wmesg;
	if (naps++ > 0)
		return (EINTR);		/* asleep again: nothing told the reader to leave */
	assert(qvhciioctl(0, QVHCI_DETACH, NULL, 0, &root) == 0);
	plug();
	later = submit(&pipe_bulk, 8, 0, NULL);	/* a request of the next device */
	return (0);
}

/* T-013: a read waiting for a request ends when the device is unplugged, and takes nothing of the next one. */
static void
t013_unplug_ends_a_waiting_read(void)
{
	char buf[256];
	int error;

	fresh();
	naps = 0;
	later = NULL;
	kmock_sleep_hook = unplug_and_replug_while_asleep;
	error = rd(buf, sizeof(buf), 0, 0, NULL);
	CHECK(error == ENXIO, "the reader that waited across an unplug returned %d, want ENXIO", error);
	CHECK(later != NULL && later->sent == 0, "the stale reader took a request of the next device");
	CHECK(naps == 1, "it slept %d times", naps);
}

/* T-040: a transfer that cannot start is completed, so the pipe does not stay blocked. */
static void
t040_failed_start_leaves_the_pipe_free(void)
{
	struct qvhci_xfer *qx;
	usbd_status err;

	fresh();
	assert(qvhciioctl(0, QVHCI_DETACH, NULL, 0, &root) == 0);
	qx = submit(&pipe_bulk, 8, 0, &err);
	CHECK(err == USBD_IOERROR, "no device, yet the transfer started (%d)", err);
	CHECK(pipe_bulk.queue.sqh_first == NULL && qx->xfer.completions == 1,
	    "the failed transfer is still on its pipe's queue: nothing after it will ever start");
}

/* T-040: an interrupt pipe (repeat) asks the device again after each completion. */
static void
t040_repeating_pipe_is_restarted(void)
{
	char buf[256];
	struct qvhci_req *rq = (struct qvhci_req *)buf;
	uint32_t first;

	fresh();
	submit(&pipe_intr, 8, 0, NULL);
	CHECK(rd(buf, sizeof(buf), IO_NDELAY, 0, NULL) == 0, "first request");
	first = rq->id;
	CHECK(answer(first, 0, 8) == 0 && callbacks == 1, "first completion");
	CHECK(rd(buf, sizeof(buf), IO_NDELAY, 0, NULL) == 0, "no second request: only the first interrupt transfer is ever asked of the device");
	CHECK(rq->id != first && rq->id != 0, "the second request has its own id (%u, %u)", rq->id, first);
	CHECK(answer(rq->id, 0, 8) == 0 && callbacks == 2, "second completion (%u callbacks)", callbacks);
	/* an unplug ends it */
	assert(qvhciioctl(0, QVHCI_DETACH, NULL, 0, &root) == 0);
	CHECK(rd(buf, sizeof(buf), IO_NDELAY, 0, NULL) == EWOULDBLOCK, "a request after the unplug");
}

int
main(void)
{
	RUN(t011_answer_and_timeout_complete_once);
	RUN(t011_open_is_for_root);
	RUN(t012_undelivered_request_stays_unsent);
	RUN(t013_unplug_ends_a_waiting_read);
	RUN(t040_failed_start_leaves_the_pipe_free);
	RUN(t040_repeating_pipe_is_restarted);
	KTEST_END();
}
