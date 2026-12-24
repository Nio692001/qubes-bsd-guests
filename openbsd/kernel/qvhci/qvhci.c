/*
 * qvhci(4): a software USB host controller for OpenBSD guests on Qubes OS (Development lab, 2026-12-11).
 * One root hub port; transfers to the device on it are queued for userland (/dev/qvhci, read/write), which
 * relays them over qrexec to the backend's usbip-host. Attaches at root like vscsi(4); usb* attaches to it.
 * Control, bulk and interrupt only; SET_ADDRESS answered here (the backend device keeps its address).
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/device.h>
#include <sys/malloc.h>
#include <sys/conf.h>
#include <sys/uio.h>
#include <sys/queue.h>
#include <sys/rwlock.h>
#include <sys/timeout.h>
#include <sys/fcntl.h>
#include <sys/proc.h>
#include <sys/vnode.h>

#include <machine/bus.h>
#include <dev/pci/pcivar.h>		/* pci_bus_dma_tag (amd64) */

#include <dev/usb/usb.h>
#include <dev/usb/usbdi.h>
#include <dev/usb/usbdivar.h>
#include <dev/usb/usb_mem.h>
#include <dev/usb/qvhcivar.h>

#define QVHCI_INTR_ENDPT 1

struct qvhci_xfer {
	struct usbd_xfer	xfer;
	uint32_t		id;
	int			sent;
	TAILQ_ENTRY(qvhci_xfer)	q;
};

struct qvhci_softc {
	struct usbd_bus		sc_bus;		/* first */
	struct usbd_xfer	*sc_intrxfer;
	uint8_t			sc_conf;
	uint8_t			p_connected, p_enabled, p_powered, p_speed;
	uint8_t			c_connect, c_reset;
	int			sc_open;
	uint32_t		sc_nextid;
	/*
	 * Counts unplugs and closes.  A read that waits for a request gives
	 * up (ENXIO) when it changes: the device it waited for is gone, and
	 * requests of the next one are not for a reader left over from this.
	 */
	uint32_t		sc_gen;
	TAILQ_HEAD(, qvhci_xfer) sc_pend;
	/* One buffer each for read(2) and write(2): one caller at a time. */
	struct rwlock		sc_rlock, sc_wlock;
	uint8_t			*sc_rbuf, *sc_wbuf;
};

int	qvhci_match(struct device *, void *, void *);
void	qvhci_attach(struct device *, struct device *, void *);

const struct cfattach qvhci_ca = {
	sizeof(struct qvhci_softc), qvhci_match, qvhci_attach
};
struct cfdriver qvhci_cd = {
	NULL, "qvhci", DV_DULL
};

usbd_status	qvhci_open_pipe(struct usbd_pipe *);
int		qvhci_setaddr(struct usbd_device *, int);
void		qvhci_softintr(void *);
void		qvhci_poll(struct usbd_bus *);
struct usbd_xfer *qvhci_allocx(struct usbd_bus *);
void		qvhci_freex(struct usbd_bus *, struct usbd_xfer *);

usbd_status	qvhci_root_ctrl_transfer(struct usbd_xfer *);
usbd_status	qvhci_root_ctrl_start(struct usbd_xfer *);
usbd_status	qvhci_root_intr_transfer(struct usbd_xfer *);
usbd_status	qvhci_root_intr_start(struct usbd_xfer *);
void		qvhci_root_intr_abort(struct usbd_xfer *);
usbd_status	qvhci_dev_transfer(struct usbd_xfer *);
usbd_status	qvhci_dev_start(struct usbd_xfer *);
void		qvhci_dev_abort(struct usbd_xfer *);
void		qvhci_dev_done(struct usbd_xfer *);
void		qvhci_noop_xfer(struct usbd_xfer *);
void		qvhci_noop_pipe(struct usbd_pipe *);
void		qvhci_timeout(void *);
void		qvhci_queue(struct qvhci_softc *, struct qvhci_xfer *);
void		qvhci_complete(struct qvhci_xfer *, usbd_status);
void		qvhci_complete_locked(struct qvhci_xfer *, usbd_status);

const struct usbd_bus_methods qvhci_bus_methods = {
	.open_pipe = qvhci_open_pipe,
	.dev_setaddr = qvhci_setaddr,
	.soft_intr = qvhci_softintr,
	.do_poll = qvhci_poll,
	.allocx = qvhci_allocx,
	.freex = qvhci_freex,
};
const struct usbd_pipe_methods qvhci_root_ctrl_methods = {
	.transfer = qvhci_root_ctrl_transfer,
	.start = qvhci_root_ctrl_start,
	.abort = qvhci_noop_xfer,
	.close = qvhci_noop_pipe,
	.done = qvhci_noop_xfer,
};
const struct usbd_pipe_methods qvhci_root_intr_methods = {
	.transfer = qvhci_root_intr_transfer,
	.start = qvhci_root_intr_start,
	.abort = qvhci_root_intr_abort,
	.close = qvhci_noop_pipe,
	.done = qvhci_noop_xfer,
};
const struct usbd_pipe_methods qvhci_dev_methods = {
	.transfer = qvhci_dev_transfer,
	.start = qvhci_dev_start,
	.abort = qvhci_dev_abort,
	.close = qvhci_noop_pipe,
	.cleartoggle = qvhci_noop_pipe,
	.done = qvhci_dev_done,
};

static const usb_device_descriptor_t qvhci_devd = {
	USB_DEVICE_DESCRIPTOR_SIZE, UDESC_DEVICE, {0x00, 0x02},
	UDCLASS_HUB, UDSUBCLASS_HUB, UDPROTO_HSHUBSTT, 64,
	{0}, {0}, {0x00, 0x01}, 1, 2, 0, 1
};
static const usb_config_descriptor_t qvhci_confd = {
	USB_CONFIG_DESCRIPTOR_SIZE, UDESC_CONFIG,
	{USB_CONFIG_DESCRIPTOR_SIZE + USB_INTERFACE_DESCRIPTOR_SIZE + USB_ENDPOINT_DESCRIPTOR_SIZE},
	1, 1, 0, UC_SELF_POWERED | UC_BUS_POWERED, 0
};
static const usb_interface_descriptor_t qvhci_ifcd = {
	USB_INTERFACE_DESCRIPTOR_SIZE, UDESC_INTERFACE, 0, 0, 1,
	UICLASS_HUB, UISUBCLASS_HUB, UIPROTO_HSHUBSTT, 0
};
static const usb_endpoint_descriptor_t qvhci_endpd = {
	USB_ENDPOINT_DESCRIPTOR_SIZE, UDESC_ENDPOINT, UE_DIR_IN | QVHCI_INTR_ENDPT,
	UE_INTERRUPT, {8, 0}, 12
};
static const usb_hub_descriptor_t qvhci_hubd = {
	USB_HUB_DESCRIPTOR_SIZE, UDESC_HUB, 1, {UHD_PWR_NO_SWITCH, 0}, 50, 0, {0}
};

int
qvhci_match(struct device *parent, void *match, void *aux)
{
	return (1);
}

void
qvhci_attach(struct device *parent, struct device *self, void *aux)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)self;

	printf(": Qubes USB proxy host controller\n");
	TAILQ_INIT(&sc->sc_pend);
	sc->sc_bus.usbrev = USBREV_2_0;
	sc->sc_bus.methods = &qvhci_bus_methods;
	sc->sc_bus.pipe_size = sizeof(struct usbd_pipe);
	sc->sc_bus.dmatag = &pci_bus_dma_tag;
	sc->p_powered = 1;
	rw_init(&sc->sc_rlock, "qvhcird");
	rw_init(&sc->sc_wlock, "qvhciwr");
	sc->sc_rbuf = malloc(sizeof(struct qvhci_req) + QVHCI_MAXLEN, M_DEVBUF, M_WAITOK | M_ZERO);
	sc->sc_wbuf = malloc(QVHCI_MAXLEN, M_DEVBUF, M_WAITOK | M_ZERO);
	sc->sc_bus.usbctl = config_found(self, &sc->sc_bus, usbctlprint);
}

/* ---------------------------------------------------------------- bus methods */
usbd_status
qvhci_open_pipe(struct usbd_pipe *pipe)
{
	usb_endpoint_descriptor_t *ed = pipe->endpoint->edesc;

	if (pipe->device->depth == 0) {
		switch (ed->bEndpointAddress) {
		case USB_CONTROL_ENDPOINT:
			pipe->methods = &qvhci_root_ctrl_methods;
			return (USBD_NORMAL_COMPLETION);
		case UE_DIR_IN | QVHCI_INTR_ENDPT:
			pipe->methods = &qvhci_root_intr_methods;
			return (USBD_NORMAL_COMPLETION);
		}
		return (USBD_INVAL);
	}
	if (UE_GET_XFERTYPE(ed->bmAttributes) == UE_ISOCHRONOUS)
		return (USBD_INVAL);	/* not in this version */
	pipe->methods = &qvhci_dev_methods;
	return (USBD_NORMAL_COMPLETION);
}

int
qvhci_setaddr(struct usbd_device *dev, int addr)
{
	if (dev->depth == 0)
		return (0);
	if (usbd_set_address(dev, addr))	/* answered locally, see qvhci_dev_start */
		return (1);
	dev->address = addr;
	return (0);
}

void
qvhci_softintr(void *v)
{
}

void
qvhci_poll(struct usbd_bus *bus)
{
}

struct usbd_xfer *
qvhci_allocx(struct usbd_bus *bus)
{
	return ((struct usbd_xfer *)malloc(sizeof(struct qvhci_xfer), M_USB, M_NOWAIT | M_ZERO));
}

void
qvhci_freex(struct usbd_bus *bus, struct usbd_xfer *xfer)
{
	free(xfer, M_USB, sizeof(struct qvhci_xfer));
}

void
qvhci_noop_xfer(struct usbd_xfer *xfer)
{
}

void
qvhci_noop_pipe(struct usbd_pipe *pipe)
{
}

/* ---------------------------------------------------------------- root hub */
void
qvhci_root_intr(struct qvhci_softc *sc)
{
	struct usbd_xfer *xfer = sc->sc_intrxfer;
	u_char *p;
	int s;

	if (xfer == NULL)
		return;
	/*
	 * uhub opens its interrupt pipe with repeat set: the same xfer stays queued and is
	 * completed again on every port change (as ehci_pcd does), so it is kept here. v2:
	 * clearing it after the first change (the plug) left the unplug unreported.
	 */
	if (!xfer->pipe->repeat)
		sc->sc_intrxfer = NULL;
	p = KERNADDR(&xfer->dmabuf, 0);
	memset(p, 0, xfer->length);
	p[0] = 0x02;	/* port 1 changed */
	xfer->actlen = xfer->length;
	xfer->status = USBD_NORMAL_COMPLETION;
	s = splusb();
	usb_transfer_complete(xfer);
	splx(s);
}

usbd_status
qvhci_root_intr_transfer(struct usbd_xfer *xfer)
{
	usbd_status err;

	err = usb_insert_transfer(xfer);
	if (err)
		return (err);
	return (qvhci_root_intr_start(SIMPLEQ_FIRST(&xfer->pipe->queue)));
}

usbd_status
qvhci_root_intr_start(struct usbd_xfer *xfer)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;

	if (sc->sc_bus.dying)
		return (USBD_IOERROR);
	sc->sc_intrxfer = xfer;
	if (sc->c_connect || sc->c_reset)
		qvhci_root_intr(sc);
	return (USBD_IN_PROGRESS);
}

void
qvhci_root_intr_abort(struct usbd_xfer *xfer)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;
	int s;

	sc->sc_intrxfer = NULL;
	xfer->status = USBD_CANCELLED;
	s = splusb();
	usb_transfer_complete(xfer);
	splx(s);
}

usbd_status
qvhci_root_ctrl_transfer(struct usbd_xfer *xfer)
{
	usbd_status err;

	err = usb_insert_transfer(xfer);
	if (err)
		return (err);
	return (qvhci_root_ctrl_start(SIMPLEQ_FIRST(&xfer->pipe->queue)));
}

usbd_status
qvhci_root_ctrl_start(struct usbd_xfer *xfer)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;
	usb_device_request_t *req = &xfer->request;
	usb_port_status_t ps;
	usbd_status err = USBD_NORMAL_COMPLETION;
	void *buf = NULL;
	int len, value, index, l, totlen = 0, s, i;

	if (sc->sc_bus.dying)
		return (USBD_IOERROR);
	len = UGETW(req->wLength);
	value = UGETW(req->wValue);
	index = UGETW(req->wIndex);
	if (len != 0)
		buf = KERNADDR(&xfer->dmabuf, 0);

#define C(x,y) ((x) | ((y) << 8))
	switch (C(req->bRequest, req->bmRequestType)) {
	case C(UR_CLEAR_FEATURE, UT_WRITE_DEVICE):
	case C(UR_CLEAR_FEATURE, UT_WRITE_INTERFACE):
	case C(UR_CLEAR_FEATURE, UT_WRITE_ENDPOINT):
	case C(UR_SET_DESCRIPTOR, UT_WRITE_DEVICE):
	case C(UR_SET_INTERFACE, UT_WRITE_INTERFACE):
	case C(UR_SYNCH_FRAME, UT_WRITE_ENDPOINT):
	case C(UR_CLEAR_FEATURE, UT_WRITE_CLASS_DEVICE):
	case C(UR_SET_FEATURE, UT_WRITE_CLASS_DEVICE):
	case C(UR_CLEAR_TT_BUFFER, UT_WRITE_CLASS_OTHER):
	case C(UR_RESET_TT, UT_WRITE_CLASS_OTHER):
	case C(UR_STOP_TT, UT_WRITE_CLASS_OTHER):
		break;
	case C(UR_GET_CONFIG, UT_READ_DEVICE):
		if (len > 0) {
			*(uint8_t *)buf = sc->sc_conf;
			totlen = 1;
		}
		break;
	case C(UR_GET_DESCRIPTOR, UT_READ_DEVICE):
		switch (value >> 8) {
		case UDESC_DEVICE:
			totlen = l = min(len, USB_DEVICE_DESCRIPTOR_SIZE);
			memcpy(buf, &qvhci_devd, l);
			break;
		case UDESC_CONFIG:
			totlen = l = min(len, USB_CONFIG_DESCRIPTOR_SIZE);
			memcpy(buf, &qvhci_confd, l);
			buf = (char *)buf + l; len -= l;
			l = min(len, USB_INTERFACE_DESCRIPTOR_SIZE);
			totlen += l; memcpy(buf, &qvhci_ifcd, l);
			buf = (char *)buf + l; len -= l;
			l = min(len, USB_ENDPOINT_DESCRIPTOR_SIZE);
			totlen += l; memcpy(buf, &qvhci_endpd, l);
			break;
		case UDESC_STRING:
			if (len == 0)
				break;
			*(uint8_t *)buf = 0;
			totlen = 1;
			switch (value & 0xff) {
			case 0: totlen = usbd_str(buf, len, "\001"); break;
			case 1: totlen = usbd_str(buf, len, "Qubes"); break;
			case 2: totlen = usbd_str(buf, len, "USB proxy root hub"); break;
			}
			break;
		default:
			err = USBD_IOERROR;
		}
		break;
	case C(UR_GET_INTERFACE, UT_READ_INTERFACE):
		if (len > 0) {
			*(uint8_t *)buf = 0;
			totlen = 1;
		}
		break;
	case C(UR_GET_STATUS, UT_READ_DEVICE):
		if (len > 1) {
			USETW(((usb_status_t *)buf)->wStatus, UDS_SELF_POWERED);
			totlen = 2;
		}
		break;
	case C(UR_GET_STATUS, UT_READ_INTERFACE):
	case C(UR_GET_STATUS, UT_READ_ENDPOINT):
		if (len > 1) {
			USETW(((usb_status_t *)buf)->wStatus, 0);
			totlen = 2;
		}
		break;
	case C(UR_SET_ADDRESS, UT_WRITE_DEVICE):
		break;
	case C(UR_SET_CONFIG, UT_WRITE_DEVICE):
		sc->sc_conf = value;
		break;
	case C(UR_GET_DESCRIPTOR, UT_READ_CLASS_DEVICE):
		totlen = l = min(len, USB_HUB_DESCRIPTOR_SIZE);
		memcpy(buf, &qvhci_hubd, l);
		break;
	case C(UR_GET_STATUS, UT_READ_CLASS_DEVICE):
		if (len != 4) {
			err = USBD_IOERROR;
			break;
		}
		memset(buf, 0, len);
		totlen = len;
		break;
	case C(UR_GET_TT_STATE, UT_READ_CLASS_OTHER):
		break;
	case C(UR_GET_STATUS, UT_READ_CLASS_OTHER):
		if (index != 1 || len != 4) {
			err = USBD_IOERROR;
			break;
		}
		i = 0;
		if (sc->p_powered)	i |= UPS_PORT_POWER;
		if (sc->p_connected)	i |= UPS_CURRENT_CONNECT_STATUS;
		if (sc->p_enabled)	i |= UPS_PORT_ENABLED;
		if (sc->p_speed == QVHCI_SPEED_HIGH)
			i |= UPS_HIGH_SPEED;
		else if (sc->p_speed == QVHCI_SPEED_LOW)
			i |= UPS_LOW_SPEED;
		USETW(ps.wPortStatus, i);
		i = 0;
		if (sc->c_connect)	i |= UPS_C_CONNECT_STATUS;
		if (sc->c_reset)	i |= UPS_C_PORT_RESET;
		USETW(ps.wPortChange, i);
		totlen = l = min(len, sizeof(ps));
		memcpy(buf, &ps, l);
		break;
	case C(UR_SET_FEATURE, UT_WRITE_CLASS_OTHER):
		if (index != 1) {
			err = USBD_IOERROR;
			break;
		}
		switch (value) {
		case UHF_PORT_POWER: sc->p_powered = 1; break;
		case UHF_PORT_ENABLE: sc->p_enabled = sc->p_connected; break;
		case UHF_PORT_RESET:
			if (sc->p_connected) {
				sc->p_enabled = 1;
				sc->c_reset = 1;
			}
			break;
		default: break;
		}
		break;
	case C(UR_CLEAR_FEATURE, UT_WRITE_CLASS_OTHER):
		if (index != 1) {
			err = USBD_IOERROR;
			break;
		}
		switch (value) {
		case UHF_PORT_ENABLE: sc->p_enabled = 0; break;
		case UHF_PORT_POWER: sc->p_powered = 0; break;
		case UHF_C_PORT_CONNECTION: sc->c_connect = 0; break;
		case UHF_C_PORT_RESET: sc->c_reset = 0; break;
		default: break;
		}
		break;
	default:
		err = USBD_IOERROR;
	}
#undef C
	xfer->actlen = totlen;
	xfer->status = err;
	s = splusb();
	usb_transfer_complete(xfer);
	splx(s);
	return (err);
}

/* ---------------------------------------------------------------- device transfers */
/*
 * Complete a transfer that is on sc_pend.  Called at splusb, and the caller
 * must not have left splusb since it found the transfer: the write path, the
 * timeout, an abort and an unplug all complete transfers, and the first one
 * to get here takes it (id 0 marks a transfer that is not pending).  A second
 * one finds id 0 and leaves it alone: it was removed from the queue once
 * already, and may have been freed or submitted again by its callback.
 */
void
qvhci_complete_locked(struct qvhci_xfer *qx, usbd_status st)
{
	struct usbd_xfer *xfer = &qx->xfer;
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;

	splassert(IPL_USB);
	if (qx->id == 0)
		return;
	TAILQ_REMOVE(&sc->sc_pend, qx, q);
	qx->id = 0;
	timeout_del(&xfer->timeout_handle);
	xfer->status = st;
	usb_transfer_complete(xfer);
}

void
qvhci_complete(struct qvhci_xfer *qx, usbd_status st)
{
	int s;

	s = splusb();
	qvhci_complete_locked(qx, st);
	splx(s);
}

/* Put a transfer on sc_pend for the relay, under a new id.  Called at splusb. */
void
qvhci_queue(struct qvhci_softc *sc, struct qvhci_xfer *qx)
{
	struct usbd_xfer *xfer = &qx->xfer;
	struct qvhci_xfer *o;

	/* Never 0 (not pending), and never an id still in use after a wrap. */
	do {
		qx->id = ++sc->sc_nextid;
		TAILQ_FOREACH(o, &sc->sc_pend, q)
			if (o->id == qx->id)
				break;
	} while (qx->id == 0 || o != NULL);
	qx->sent = 0;
	TAILQ_INSERT_TAIL(&sc->sc_pend, qx, q);
	if (xfer->timeout) {
		timeout_set(&xfer->timeout_handle, qvhci_timeout, qx);
		timeout_add_msec(&xfer->timeout_handle, xfer->timeout);
	}
	wakeup(sc);
}

usbd_status
qvhci_dev_transfer(struct usbd_xfer *xfer)
{
	usbd_status err;

	err = usb_insert_transfer(xfer);
	if (err)
		return (err);
	return (qvhci_dev_start(SIMPLEQ_FIRST(&xfer->pipe->queue)));
}

usbd_status
qvhci_dev_start(struct usbd_xfer *xfer)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;
	struct qvhci_xfer *qx = (struct qvhci_xfer *)xfer;
	int s;

	if (sc->sc_bus.dying || !sc->p_connected || !sc->p_enabled ||
	    !sc->sc_open) {
		/*
		 * The transfer is at the head of the pipe's queue already
		 * (usb_insert_transfer): complete it, or it stays there, the
		 * pipe stays busy and no later transfer on it is ever started.
		 */
		xfer->status = USBD_IOERROR;
		s = splusb();
		usb_transfer_complete(xfer);
		splx(s);
		return (USBD_IOERROR);
	}
	if ((xfer->rqflags & URQ_REQUEST) &&
	    xfer->request.bmRequestType == UT_WRITE_DEVICE &&
	    xfer->request.bRequest == UR_SET_ADDRESS) {
		xfer->actlen = 0;
		xfer->status = USBD_NORMAL_COMPLETION;
		s = splusb();
		usb_transfer_complete(xfer);
		splx(s);
		return (USBD_NORMAL_COMPLETION);
	}
	s = splusb();
	qvhci_queue(sc, qx);
	splx(s);
	return (USBD_IN_PROGRESS);
}

/*
 * A pipe opened with repeat (an interrupt pipe: HID, hubs) keeps its one
 * transfer on the pipe's queue, and the stack leaves it to the controller to
 * start it again after each completion (as ehci_device_intr_done does).
 * Without this only the first interrupt transfer was ever asked of the
 * device.  Called by usb_transfer_complete() at splusb, after the callback.
 * An abort clears pipe->repeat first; an unplug or close ends it here.
 */
void
qvhci_dev_done(struct usbd_xfer *xfer)
{
	struct qvhci_softc *sc = (struct qvhci_softc *)xfer->device->bus;
	struct qvhci_xfer *qx = (struct qvhci_xfer *)xfer;

	if (!xfer->pipe->repeat || qx->id != 0)
		return;
	if (sc->sc_bus.dying || !sc->p_connected || !sc->p_enabled ||
	    !sc->sc_open || xfer->status == USBD_CANCELLED ||
	    xfer->status == USBD_IOERROR)
		return;
	xfer->status = USBD_IN_PROGRESS;
	xfer->done = 0;
	qvhci_queue(sc, qx);
}

void
qvhci_timeout(void *arg)
{
	struct qvhci_xfer *qx = arg;

	/* Whether it is still pending is looked at inside, at splusb. */
	qvhci_complete(qx, USBD_TIMEOUT);
}

void
qvhci_dev_abort(struct usbd_xfer *xfer)
{
	struct qvhci_xfer *qx = (struct qvhci_xfer *)xfer;
	int s;

	s = splusb();
	if (qx->id != 0)
		qvhci_complete_locked(qx, USBD_CANCELLED);
	else {
		/* queued behind another transfer, never started: still has to leave the pipe queue */
		xfer->status = USBD_CANCELLED;
		usb_transfer_complete(xfer);
	}
	splx(s);
}

/* ---------------------------------------------------------------- /dev/qvhci */
static struct qvhci_softc *
qvhci_sc(dev_t dev)
{
	if (minor(dev) >= qvhci_cd.cd_ndevs)
		return (NULL);
	return (qvhci_cd.cd_devs[minor(dev)]);
}

/* Called at splusb. */
static void
qvhci_unplug(struct qvhci_softc *sc)
{
	struct qvhci_xfer *qx;

	if (!sc->p_connected)
		return;
	sc->p_connected = 0;
	sc->p_enabled = 0;
	sc->c_connect = 1;
	while ((qx = TAILQ_FIRST(&sc->sc_pend)) != NULL)
		qvhci_complete_locked(qx, USBD_IOERROR);
	qvhci_root_intr(sc);
	/* Readers waiting for a request of this device: it is gone. */
	sc->sc_gen++;
	wakeup(sc);
}

int
qvhciopen(dev_t dev, int flags, int mode, struct proc *p)
{
	struct qvhci_softc *sc = qvhci_sc(dev);
	int error;

	if (sc == NULL)
		return (ENXIO);
	/* Whoever holds this device is the USB device: root only, whatever the node's mode. */
	if ((error = suser(p)) != 0)
		return (error);
	if (sc->sc_open)
		return (EBUSY);
	sc->sc_open = 1;
	return (0);
}

int
qvhciclose(dev_t dev, int flags, int mode, struct proc *p)
{
	struct qvhci_softc *sc = qvhci_sc(dev);
	int s;

	s = splusb();
	qvhci_unplug(sc);
	sc->sc_open = 0;
	/* A reader still inside (a forced close) leaves, connected or not. */
	sc->sc_gen++;
	splx(s);
	wakeup(sc);
	return (0);
}

int
qvhciread(dev_t dev, struct uio *uio, int ioflag)
{
	struct qvhci_softc *sc = qvhci_sc(dev);
	struct qvhci_req *rq;
	struct qvhci_xfer *qx;
	struct usbd_xfer *xfer;
	uint32_t off, id, gen;
	int s, error;

	/* sc_rbuf is one buffer: one reader at a time builds a request in it. */
	if ((error = rw_enter(&sc->sc_rlock, RW_WRITE | RW_INTR)) != 0)
		return (error);
	rq = (struct qvhci_req *)sc->sc_rbuf;
	s = splusb();
	gen = sc->sc_gen;
	for (;;) {
		TAILQ_FOREACH(qx, &sc->sc_pend, q)
			if (!qx->sent)
				break;
		if (qx != NULL)
			break;
		if (ioflag & IO_NDELAY) {
			error = EWOULDBLOCK;
			goto out;
		}
		error = tsleep_nsec(sc, PRIBIO | PCATCH, "qvhcird", INFSLP);
		if (error)
			goto out;
		if (sc->sc_gen != gen) {
			/* Unplugged or closed while we waited: nothing more comes. */
			error = ENXIO;
			goto out;
		}
	}
	xfer = &qx->xfer;
	memset(rq, 0, sizeof(*rq));
	rq->magic = QVHCI_MAGIC;
	rq->id = qx->id;
	rq->ep = UE_GET_ADDR(xfer->pipe->endpoint->edesc->bEndpointAddress);
	rq->type = UE_GET_XFERTYPE(xfer->pipe->endpoint->edesc->bmAttributes);
	rq->interval = xfer->pipe->interval;
	rq->len = xfer->length;
	if (xfer->rqflags & URQ_REQUEST) {
		memcpy(rq->setup, &xfer->request, 8);
		rq->dir = (xfer->request.bmRequestType & UT_READ) ? 1 : 0;
	} else
		rq->dir = UE_GET_DIR(xfer->pipe->endpoint->edesc->bEndpointAddress) == UE_DIR_IN;
	off = sizeof(*rq);
	if (rq->len > QVHCI_MAXLEN) {
		qvhci_complete_locked(qx, USBD_INVAL);
		error = EAGAIN;
		goto out;
	}
	if (!rq->dir)
		off += rq->len;
	/*
	 * A request counts as sent only once the caller has it.  Too small a
	 * buffer takes nothing, and after a failed copy the request is made
	 * available again: marked sent without being delivered it would never
	 * be answered, and with no timeout of its own (interrupt transfers)
	 * it would stay pending for good.
	 */
	if (uio->uio_resid < off) {
		error = EMSGSIZE;
		goto out;
	}
	if (!rq->dir && rq->len)
		memcpy(sc->sc_rbuf + sizeof(*rq), KERNADDR(&xfer->dmabuf, 0),
		    rq->len);
	id = qx->id;
	qx->sent = 1;
	splx(s);
	error = uiomove(sc->sc_rbuf, off, uio);
	if (error) {
		/* Found again by id: it may have been completed meanwhile. */
		s = splusb();
		TAILQ_FOREACH(qx, &sc->sc_pend, q)
			if (qx->id == id) {
				qx->sent = 0;
				break;
			}
		splx(s);
	}
	rw_exit_write(&sc->sc_rlock);
	return (error);
 out:
	splx(s);
	rw_exit_write(&sc->sc_rlock);
	return (error);
}

static usbd_status
qvhci_status(int32_t st)
{
	switch (st) {
	case 0: case -121: return (USBD_NORMAL_COMPLETION);
	case -32: return (USBD_STALLED);
	case -2: case -104: return (USBD_CANCELLED);
	case -110: return (USBD_TIMEOUT);
	default: return (USBD_IOERROR);
	}
}

int
qvhciwrite(dev_t dev, struct uio *uio, int ioflag)
{
	struct qvhci_softc *sc = qvhci_sc(dev);
	struct qvhci_rsp rs;
	struct qvhci_xfer *qx;
	struct usbd_xfer *xfer;
	int s, error;

	if (uio->uio_resid < sizeof(rs) || uio->uio_resid > sizeof(rs) + QVHCI_MAXLEN)
		return (EINVAL);
	if ((error = uiomove(&rs, sizeof(rs), uio)) != 0)
		return (error);
	if (rs.magic != QVHCI_MAGIC || rs.actual > QVHCI_MAXLEN || rs.actual != uio->uio_resid)
		return (EINVAL);
	/* sc_wbuf is one buffer: one writer at a time. */
	if ((error = rw_enter(&sc->sc_wlock, RW_WRITE | RW_INTR)) != 0)
		return (error);
	if (rs.actual && (error = uiomove(sc->sc_wbuf, rs.actual, uio)) != 0)
		goto out;
	/*
	 * splusb from the lookup to the end of the completion.  Left in
	 * between, a timeout of this transfer that came due meanwhile runs at
	 * that point and completes it, and the completion here was a second
	 * one of the same transfer: removed from the queue twice, its callback
	 * run twice, on memory the first callback may have freed.
	 */
	s = splusb();
	TAILQ_FOREACH(qx, &sc->sc_pend, q)
		if (qx->id == rs.id && qx->sent)
			break;
	if (qx != NULL) {	/* else cancelled or timed out meanwhile */
		xfer = &qx->xfer;
		if ((xfer->rqflags & URQ_REQUEST) ? (xfer->request.bmRequestType & UT_READ) :
		    UE_GET_DIR(xfer->pipe->endpoint->edesc->bEndpointAddress) == UE_DIR_IN) {
			xfer->actlen = min(rs.actual, xfer->length);
			if (xfer->actlen)
				memcpy(KERNADDR(&xfer->dmabuf, 0), sc->sc_wbuf, xfer->actlen);
		} else
			xfer->actlen = xfer->length;
		qvhci_complete_locked(qx, qvhci_status(rs.status));
	}
	splx(s);
 out:
	rw_exit_write(&sc->sc_wlock);
	return (error);
}

int
qvhciioctl(dev_t dev, u_long cmd, caddr_t data, int flags, struct proc *p)
{
	struct qvhci_softc *sc = qvhci_sc(dev);
	int speed, s;

	switch (cmd) {
	case QVHCI_ATTACH:
		speed = *(int *)data;
		if (speed < QVHCI_SPEED_LOW || speed > QVHCI_SPEED_HIGH)
			return (EINVAL);
		s = splusb();
		if (sc->p_connected) {
			splx(s);
			return (EBUSY);
		}
		sc->p_connected = 1;
		sc->p_enabled = 0;
		sc->p_speed = speed;
		sc->c_connect = 1;
		qvhci_root_intr(sc);
		splx(s);
		return (0);
	case QVHCI_DETACH:
		s = splusb();
		qvhci_unplug(sc);
		splx(s);
		return (0);
	}
	return (ENOTTY);
}
