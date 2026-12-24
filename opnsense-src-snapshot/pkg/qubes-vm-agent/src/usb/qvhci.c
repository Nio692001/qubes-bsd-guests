/*
 * qvhci: a software USB host controller for FreeBSD guests on Qubes OS (2026-12-11).
 *
 * One root hub with one port. Every transfer to the device on that port is queued for userland, which reads it
 * from /dev/qvhci and forwards it over qrexec to the backend's usbip-host (USBIP); completions come back by
 * write(2). No DMA, no isochronous. SET_ADDRESS is answered here, as Linux vhci-hcd does, since the backend
 * device keeps its own address. Root hub emulation follows musb_otg.c.
 *
 * Implementation note: usb_controller.c only lets usbus attach to a fixed list of parent driver names and its driver
 * is static, so this driver registers under the name "octusb" (Octeon only, never present on amd64).
 * The clean fix is one DRIVER_MODULE(usbus, qvhci, ...) line in usb_controller.c.
 */
#include <sys/stdint.h>
#include <sys/stddef.h>
#include <sys/param.h>
#include <sys/queue.h>
#include <sys/types.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/bus.h>
#include <sys/module.h>
#include <sys/lock.h>
#include <sys/mutex.h>
#include <sys/condvar.h>
#include <sys/sysctl.h>
#include <sys/sx.h>
#include <sys/unistd.h>
#include <sys/callout.h>
#include <sys/malloc.h>
#include <sys/priv.h>
#include <sys/conf.h>
#include <sys/uio.h>
#include <sys/poll.h>
#include <sys/selinfo.h>
#include <sys/fcntl.h>

#include <dev/usb/usb.h>
#include <dev/usb/usbdi.h>
#include <dev/usb/usb_core.h>
#include <dev/usb/usb_busdma.h>
#include <dev/usb/usb_process.h>
#include <dev/usb/usb_transfer.h>
#include <dev/usb/usb_device.h>
#include <dev/usb/usb_hub.h>
#include <dev/usb/usb_util.h>
#include <dev/usb/usb_controller.h>
#include <dev/usb/usb_bus.h>

#include "qvhci.h"

#define	QVHCI_DRV	"octusb"	/* see the note at the top */
#define	QVHCI_INTR_ENDPT 1
#define	QVHCI_MAX_DEVICES 4

MALLOC_DEFINE(M_QVHCI, "qvhci", "Qubes USB proxy host controller");

struct qvhci_td {
	uint32_t id;
	uint8_t sent;
};

struct qvhci_config_desc {
	struct usb_config_descriptor confd;
	struct usb_interface_descriptor ifcd;
	struct usb_endpoint_descriptor endpd;
} __packed;

union qvhci_hub_temp {
	uWord wValue;
	struct usb_port_status ps;
};

struct qvhci_softc {
	struct usb_bus sc_bus;
	device_t sc_dev;
	struct usb_device *sc_devices[QVHCI_MAX_DEVICES];
	union qvhci_hub_temp sc_hub_temp;
	uint8_t sc_hub_idata[1];
	uint8_t sc_rt_addr;
	uint8_t sc_conf;
	/* port state */
	uint8_t p_powered, p_connected, p_enabled, p_speed;
	uint8_t c_connect, c_reset, c_enable;
	/* userland side */
	struct cdev *sc_cdev;
	struct selinfo sc_rsel;
	int sc_open;
	uint32_t sc_nextid;
	/*
	 * sc_gen counts unplugs: a read that waits for a request gives up (ENXIO) when it changes, because the
	 * device it waited for is gone and the next one's requests are not for a reader left over from this one.
	 * sc_dying is set for good when the driver detaches. Both under the bus lock.
	 */
	uint32_t sc_gen;
	uint8_t sc_dying;
	uint8_t sc_mem_ok;	/* usb_bus_mem_alloc_all() succeeded: there is a bus lock, and memory to free */
	uint8_t *sc_rbuf;
	uint8_t *sc_wbuf;
	struct sx sc_rlock, sc_wlock;
};

#define	QVHCI_BUS2SC(bus) __containerof(bus, struct qvhci_softc, sc_bus)

static const struct usb_bus_methods qvhci_bus_methods;
static const struct usb_pipe_methods qvhci_pipe_methods;
static const struct usb_pipe_methods qvhci_isoc_methods;

/*------------------------------------------------------------------------*
 * transfers
 *------------------------------------------------------------------------*/
static void
qvhci_done(struct usb_xfer *xfer, usb_error_t err)
{
	USB_BUS_LOCK_ASSERT(xfer->xroot->bus, MA_OWNED);
	usbd_transfer_done(xfer, err);
}

static void
qvhci_timeout(void *arg)
{
	struct usb_xfer *xfer = arg;

	qvhci_done(xfer, USB_ERR_TIMEOUT);
}

static uint32_t
qvhci_data_len(struct usb_xfer *xfer, uint32_t first)
{
	uint32_t n, len = 0;

	for (n = first; n < xfer->nframes; n++)
		len += xfer->frlengths[n];
	return (len);
}

static struct usb_xfer *qvhci_find(struct qvhci_softc *, uint32_t);

/*
 * A handle for a transfer about to be queued: never 0, which qvhci_find() takes as "the first one not yet sent"
 * (a transfer with id 0 could not be completed), and never one a queued transfer still has, once the counter
 * has wrapped.
 */
static uint32_t
qvhci_newid(struct qvhci_softc *sc)
{
	uint32_t id;

	do {
		id = ++sc->sc_nextid;
	} while (id == 0 || qvhci_find(sc, id) != NULL);
	return (id);
}

static void
qvhci_start(struct usb_xfer *xfer)
{
	struct qvhci_softc *sc = QVHCI_BUS2SC(xfer->xroot->bus);
	struct qvhci_td *td = xfer->td_transfer_first;
	struct usb_device_request req;

	USB_BUS_LOCK_ASSERT(&sc->sc_bus, MA_OWNED);

	if (!sc->p_connected || !sc->p_enabled || sc->sc_open == 0) {
		qvhci_done(xfer, USB_ERR_IOERROR);
		return;
	}
	if (xfer->flags_int.control_xfr) {
		if (!xfer->flags_int.control_hdr) {
			/* a later stage (delayed status) of a request answered here: SET_ADDRESS */
			xfer->aframes = xfer->nframes;
			qvhci_done(xfer, USB_ERR_NORMAL_COMPLETION);
			return;
		}
		/* the first frame is the request: look at its length before reading it */
		if (xfer->nframes == 0 || xfer->frlengths[0] != sizeof(req)) {
			qvhci_done(xfer, USB_ERR_INVAL);
			return;
		}
		usbd_copy_out(xfer->frbuffers, 0, &req, sizeof(req));
		if (req.bmRequestType == UT_WRITE_DEVICE &&
		    req.bRequest == UR_SET_ADDRESS) {
			/* answered locally (USB_DELAY_STATUS_STAGE too): the backend device keeps its address */
			xfer->aframes = xfer->nframes;
			qvhci_done(xfer, USB_ERR_NORMAL_COMPLETION);
			return;
		}
		/* otherwise only whole control transfers (setup, data, status in one go) */
		if (xfer->flags_int.control_act) {
			qvhci_done(xfer, USB_ERR_INVAL);
			return;
		}
	}
	td->id = qvhci_newid(sc);
	td->sent = 0;
	usbd_transfer_enqueue(&xfer->xroot->bus->intr_q, xfer);
	if (xfer->timeout != 0)
		usbd_transfer_timeout_ms(xfer, &qvhci_timeout, xfer->timeout);
	wakeup(sc);
	selwakeuppri(&sc->sc_rsel, PZERO);
}

static void
qvhci_open(struct usb_xfer *xfer)
{
}

static void
qvhci_close(struct usb_xfer *xfer)
{
	qvhci_done(xfer, USB_ERR_CANCELLED);
}

static void
qvhci_enter(struct usb_xfer *xfer)
{
}

static const struct usb_pipe_methods qvhci_pipe_methods = {
	.open = qvhci_open,
	.close = qvhci_close,
	.enter = qvhci_enter,
	.start = qvhci_start,
};

static void
qvhci_isoc_start(struct usb_xfer *xfer)
{
	qvhci_done(xfer, USB_ERR_INVAL);	/* isochronous: not in this version */
}

static const struct usb_pipe_methods qvhci_isoc_methods = {
	.open = qvhci_open,
	.close = qvhci_close,
	.enter = qvhci_enter,
	.start = qvhci_isoc_start,
};

/* find a queued transfer: by id, or the first one not yet sent (id 0) */
static struct usb_xfer *
qvhci_find(struct qvhci_softc *sc, uint32_t id)
{
	struct usb_xfer *xfer;
	struct qvhci_td *td;

	TAILQ_FOREACH(xfer, &sc->sc_bus.intr_q.head, wait_entry) {
		td = xfer->td_transfer_first;
		if (td == NULL || xfer->endpoint->methods != &qvhci_pipe_methods)
			continue;
		if (id != 0 ? td->id == id : !td->sent)
			return (xfer);
	}
	return (NULL);
}

static void
qvhci_fail_all(struct qvhci_softc *sc)
{
	struct usb_xfer *xfer;

again:
	TAILQ_FOREACH(xfer, &sc->sc_bus.intr_q.head, wait_entry) {
		if (xfer->endpoint->methods == &qvhci_pipe_methods) {
			qvhci_done(xfer, USB_ERR_IOERROR);
			goto again;
		}
	}
}

/*------------------------------------------------------------------------*
 * root hub
 *------------------------------------------------------------------------*/
static const struct usb_device_descriptor qvhci_devd = {
	.bLength = sizeof(struct usb_device_descriptor),
	.bDescriptorType = UDESC_DEVICE,
	.bcdUSB = {0x00, 0x02},
	.bDeviceClass = UDCLASS_HUB,
	.bDeviceSubClass = UDSUBCLASS_HUB,
	.bDeviceProtocol = UDPROTO_HSHUBSTT,
	.bMaxPacketSize = 64,
	.bcdDevice = {0x00, 0x01},
	.iManufacturer = 1,
	.iProduct = 2,
	.bNumConfigurations = 1,
};

static const struct usb_device_qualifier qvhci_odevd = {
	.bLength = sizeof(struct usb_device_qualifier),
	.bDescriptorType = UDESC_DEVICE_QUALIFIER,
	.bcdUSB = {0x00, 0x02},
	.bDeviceClass = UDCLASS_HUB,
	.bDeviceSubClass = UDSUBCLASS_HUB,
	.bDeviceProtocol = UDPROTO_FSHUB,
};

static const struct qvhci_config_desc qvhci_confd = {
	.confd = {
		.bLength = sizeof(struct usb_config_descriptor),
		.bDescriptorType = UDESC_CONFIG,
		.wTotalLength[0] = sizeof(qvhci_confd),
		.bNumInterface = 1,
		.bConfigurationValue = 1,
		.bmAttributes = UC_SELF_POWERED,
	},
	.ifcd = {
		.bLength = sizeof(struct usb_interface_descriptor),
		.bDescriptorType = UDESC_INTERFACE,
		.bNumEndpoints = 1,
		.bInterfaceClass = UICLASS_HUB,
		.bInterfaceSubClass = UISUBCLASS_HUB,
	},
	.endpd = {
		.bLength = sizeof(struct usb_endpoint_descriptor),
		.bDescriptorType = UDESC_ENDPOINT,
		.bEndpointAddress = (UE_DIR_IN | QVHCI_INTR_ENDPT),
		.bmAttributes = UE_INTERRUPT,
		.wMaxPacketSize[0] = 8,
		.bInterval = 255,
	},
};

#define	HSETW(ptr, val) ptr = { (uint8_t)(val), (uint8_t)((val) >> 8) }

static const struct usb_hub_descriptor_min qvhci_hubd = {
	.bDescLength = sizeof(qvhci_hubd),
	.bDescriptorType = UDESC_HUB,
	.bNbrPorts = 1,
	HSETW(.wHubCharacteristics, (UHD_PWR_NO_SWITCH | UHD_OC_INDIVIDUAL)),
	.bPwrOn2PwrGood = 50,
};

#define	STRING_VENDOR "Q\0u\0b\0e\0s"
#define	STRING_PRODUCT "U\0S\0B\0 \0p\0r\0o\0x\0y\0 \0r\0o\0o\0t\0 \0H\0U\0B"
USB_MAKE_STRING_DESC(STRING_VENDOR, qvhci_vendor);
USB_MAKE_STRING_DESC(STRING_PRODUCT, qvhci_product);

static void
qvhci_root_intr(struct qvhci_softc *sc)
{
	USB_BUS_LOCK_ASSERT(&sc->sc_bus, MA_OWNED);
	sc->sc_hub_idata[0] = 0x02;	/* port 1 changed */
	uhub_root_intr(&sc->sc_bus, sc->sc_hub_idata, sizeof(sc->sc_hub_idata));
}

static usb_error_t
qvhci_roothub_exec(struct usb_device *udev, struct usb_device_request *req,
    const void **pptr, uint16_t *plength)
{
	struct qvhci_softc *sc = QVHCI_BUS2SC(udev->bus);
	const void *ptr = &sc->sc_hub_temp;
	uint16_t len = 0, value, index;
	usb_error_t err = 0;

	USB_BUS_LOCK_ASSERT(&sc->sc_bus, MA_OWNED);
	value = UGETW(req->wValue);
	index = UGETW(req->wIndex);

	switch (req->bmRequestType) {
	case UT_READ_DEVICE:
		switch (req->bRequest) {
		case UR_GET_DESCRIPTOR:
			switch (value >> 8) {
			case UDESC_DEVICE:
				if (value & 0xff)
					goto stall;
				len = sizeof(qvhci_devd); ptr = &qvhci_devd;
				goto ok;
			case UDESC_DEVICE_QUALIFIER:
				if (value & 0xff)
					goto stall;
				len = sizeof(qvhci_odevd); ptr = &qvhci_odevd;
				goto ok;
			case UDESC_CONFIG:
				if (value & 0xff)
					goto stall;
				len = sizeof(qvhci_confd); ptr = &qvhci_confd;
				goto ok;
			case UDESC_STRING:
				switch (value & 0xff) {
				case 0:
					len = sizeof(usb_string_lang_en); ptr = &usb_string_lang_en;
					goto ok;
				case 1:
					len = sizeof(qvhci_vendor); ptr = &qvhci_vendor;
					goto ok;
				case 2:
					len = sizeof(qvhci_product); ptr = &qvhci_product;
					goto ok;
				}
			}
			goto stall;
		case UR_GET_CONFIG:
			len = 1; sc->sc_hub_temp.wValue[0] = sc->sc_conf;
			goto ok;
		case UR_GET_STATUS:
			len = 2; USETW(sc->sc_hub_temp.wValue, UDS_SELF_POWERED);
			goto ok;
		}
		goto stall;
	case UT_WRITE_DEVICE:
		switch (req->bRequest) {
		case UR_SET_ADDRESS:
			if (value & 0xff00)
				goto stall;
			sc->sc_rt_addr = value;
			goto ok;
		case UR_SET_CONFIG:
			if (value >= 2)
				goto stall;
			sc->sc_conf = value;
			goto ok;
		case UR_CLEAR_FEATURE:
		case UR_SET_DESCRIPTOR:
			goto ok;
		}
		goto stall;
	case UT_WRITE_ENDPOINT:
	case UT_WRITE_INTERFACE:
		goto ok;
	case UT_READ_ENDPOINT:
	case UT_READ_INTERFACE:
		len = 2; USETW(sc->sc_hub_temp.wValue, 0);
		if (req->bRequest == UR_GET_INTERFACE)
			len = 1;
		goto ok;
	case UT_WRITE_CLASS_DEVICE:
		goto ok;
	case UT_READ_CLASS_DEVICE:
		if (req->bRequest == UR_GET_DESCRIPTOR) {
			if (value & 0xff)
				goto stall;
			ptr = &qvhci_hubd; len = sizeof(qvhci_hubd);
			goto ok;
		}
		len = 2; USETW(sc->sc_hub_temp.wValue, 0);
		goto ok;
	case UT_WRITE_CLASS_OTHER:
		if (index != 1)
			goto stall;
		if (req->bRequest == UR_CLEAR_FEATURE) {
			switch (value) {
			case UHF_PORT_ENABLE: sc->p_enabled = 0; break;
			case UHF_PORT_POWER: sc->p_powered = 0; break;
			case UHF_C_PORT_CONNECTION: sc->c_connect = 0; break;
			case UHF_C_PORT_RESET: sc->c_reset = 0; break;
			case UHF_C_PORT_ENABLE: sc->c_enable = 0; break;
			default: break;
			}
			goto ok;
		}
		if (req->bRequest == UR_SET_FEATURE) {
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
			goto ok;
		}
		goto ok;	/* TT requests: nops */
	case UT_READ_CLASS_OTHER:
		if (index != 1)
			goto stall;
		if (req->bRequest != UR_GET_STATUS) {
			len = 2; USETW(sc->sc_hub_temp.wValue, 0);
			goto ok;
		}
		value = 0;
		if (sc->p_powered)
			value |= UPS_PORT_POWER;
		if (sc->p_connected)
			value |= UPS_CURRENT_CONNECT_STATUS;
		if (sc->p_enabled)
			value |= UPS_PORT_ENABLED;
		if (sc->p_speed == QVHCI_SPEED_HIGH)
			value |= UPS_HIGH_SPEED;
		else if (sc->p_speed == QVHCI_SPEED_LOW)
			value |= UPS_LOW_SPEED;
		USETW(sc->sc_hub_temp.ps.wPortStatus, value);
		value = 0;
		if (sc->c_connect)
			value |= UPS_C_CONNECT_STATUS;
		if (sc->c_reset)
			value |= UPS_C_PORT_RESET;
		if (sc->c_enable)
			value |= UPS_C_PORT_ENABLED;
		USETW(sc->sc_hub_temp.ps.wPortChange, value);
		len = sizeof(sc->sc_hub_temp.ps);
		goto ok;
	}
stall:
	err = USB_ERR_STALLED;
ok:
	*plength = len;
	*pptr = ptr;
	return (err);
}

/*------------------------------------------------------------------------*
 * bus methods
 *------------------------------------------------------------------------*/
static void
qvhci_xfer_setup(struct usb_setup_params *parm)
{
	struct usb_xfer *xfer = parm->curr_xfer;
	struct qvhci_td *td = NULL;

	parm->hc_max_packet_size = 0x400;
	parm->hc_max_frame_size = 0xc00;
	parm->hc_max_packet_count = 3;
	usbd_transfer_setup_sub(parm);
	if (parm->err)
		return;
	parm->size[0] += ((-parm->size[0]) & (USB_HOST_ALIGN - 1));
	if (parm->buf) {
		td = USB_ADD_BYTES(parm->buf, parm->size[0]);
		td->id = 0;
		td->sent = 0;
	}
	parm->size[0] += sizeof(*td);
	xfer->td_start[0] = td;
	xfer->td_transfer_first = td;
}

static void
qvhci_xfer_unsetup(struct usb_xfer *xfer)
{
}

static void
qvhci_get_dma_delay(struct usb_device *udev, uint32_t *pus)
{
	*pus = 0;
}

static void
qvhci_ep_init(struct usb_device *udev, struct usb_endpoint_descriptor *edesc,
    struct usb_endpoint *ep)
{
	struct qvhci_softc *sc = QVHCI_BUS2SC(udev->bus);

	if (udev->device_index == sc->sc_rt_addr)
		return;		/* the root hub: roothub_exec */
	if ((edesc->bmAttributes & UE_XFERTYPE) == UE_ISOCHRONOUS)
		ep->methods = &qvhci_isoc_methods;
	else
		ep->methods = &qvhci_pipe_methods;
}

static void
qvhci_do_poll(struct usb_bus *bus)
{
}

static const struct usb_bus_methods qvhci_bus_methods = {
	.endpoint_init = &qvhci_ep_init,
	.get_dma_delay = &qvhci_get_dma_delay,
	.xfer_setup = &qvhci_xfer_setup,
	.xfer_unsetup = &qvhci_xfer_unsetup,
	.roothub_exec = &qvhci_roothub_exec,
	.xfer_poll = &qvhci_do_poll,
};

/*------------------------------------------------------------------------*
 * /dev/qvhci
 *------------------------------------------------------------------------*/
/* The port is tested and taken under the bus lock: of two callers at once, one gets EBUSY. */
static int
qvhci_plug(struct qvhci_softc *sc, int speed)
{
	int error = 0;

	USB_BUS_LOCK(&sc->sc_bus);
	if (sc->sc_dying)
		error = ENXIO;
	else if (sc->p_connected)
		error = EBUSY;
	else {
		sc->p_connected = 1;
		sc->p_enabled = 0;
		sc->p_speed = speed;
		sc->c_connect = 1;
		qvhci_root_intr(sc);
	}
	USB_BUS_UNLOCK(&sc->sc_bus);
	return (error);
}

/* Wake every reader and poll waiter, with the bus lock held: something they wait for has changed for good. */
static void
qvhci_wake_readers(struct qvhci_softc *sc)
{
	USB_BUS_LOCK_ASSERT(&sc->sc_bus, MA_OWNED);
	sc->sc_gen++;
	wakeup(sc);
	selwakeuppri(&sc->sc_rsel, PZERO);
}

static void
qvhci_unplug(struct qvhci_softc *sc)
{
	USB_BUS_LOCK(&sc->sc_bus);
	if (sc->p_connected) {
		sc->p_connected = 0;
		sc->p_enabled = 0;
		sc->c_connect = 1;
		qvhci_fail_all(sc);
		qvhci_root_intr(sc);
		qvhci_wake_readers(sc);
	}
	USB_BUS_UNLOCK(&sc->sc_bus);
}

static int
qvhci_cdev_open(struct cdev *dev, int oflags, int devtype, struct thread *td)
{
	struct qvhci_softc *sc = dev->si_drv1;
	int error = 0;

	USB_BUS_LOCK(&sc->sc_bus);
	if (sc->sc_dying)
		error = ENXIO;
	else if (sc->sc_open)
		error = EBUSY;
	else
		sc->sc_open = 1;
	USB_BUS_UNLOCK(&sc->sc_bus);
	return (error);
}

static int
qvhci_cdev_close(struct cdev *dev, int fflag, int devtype, struct thread *td)
{
	struct qvhci_softc *sc = dev->si_drv1;

	qvhci_unplug(sc);
	USB_BUS_LOCK(&sc->sc_bus);
	sc->sc_open = 0;
	USB_BUS_UNLOCK(&sc->sc_bus);
	return (0);
}

static int
qvhci_cdev_read(struct cdev *dev, struct uio *uio, int ioflag)
{
	struct qvhci_softc *sc = dev->si_drv1;
	struct qvhci_req *rq = (struct qvhci_req *)sc->sc_rbuf;
	struct usb_xfer *xfer;
	struct qvhci_td *td;
	uint32_t len, n, off, id, gen;
	int error = 0;

	sx_xlock(&sc->sc_rlock);
	USB_BUS_LOCK(&sc->sc_bus);
	gen = sc->sc_gen;
	while ((xfer = qvhci_find(sc, 0)) == NULL) {
		if (sc->sc_dying) {
			error = ENXIO;
			goto out_locked;
		}
		if (ioflag & O_NONBLOCK) {
			error = EWOULDBLOCK;
			goto out_locked;
		}
		error = mtx_sleep(sc, &sc->sc_bus.bus_mtx, PCATCH, "qvhcird", 0);
		if (error)
			goto out_locked;
		if (sc->sc_dying || sc->sc_gen != gen) {
			/* unplugged, or the driver is going away, while we waited: nothing more comes */
			error = ENXIO;
			goto out_locked;
		}
	}
	td = xfer->td_transfer_first;
	memset(rq, 0, sizeof(*rq));
	rq->magic = QVHCI_MAGIC;
	rq->id = td->id;
	rq->ep = xfer->endpointno & UE_ADDR;
	rq->type = xfer->endpoint->edesc->bmAttributes & UE_XFERTYPE;
	rq->interval = xfer->interval;
	if (xfer->flags_int.control_xfr) {
		usbd_copy_out(xfer->frbuffers, 0, rq->setup, 8);
		rq->dir = (rq->setup[0] & UT_READ) ? 1 : 0;
		len = qvhci_data_len(xfer, 1);
		n = 1;
	} else {
		rq->dir = (UE_GET_DIR(xfer->endpointno) == UE_DIR_IN) ? 1 : 0;
		len = qvhci_data_len(xfer, 0);
		n = 0;
	}
	if (len > QVHCI_MAXLEN) {
		qvhci_done(xfer, USB_ERR_INVAL);
		error = EAGAIN;
		goto out_locked;
	}
	rq->len = len;
	/*
	 * A request counts as sent only once the caller has it. Too small a buffer takes nothing, and after a failed
	 * copy the request is made available again: marked sent without being delivered it is never answered, and
	 * one without a timeout of its own (an interrupt transfer) would stay queued for good.
	 */
	if (uio->uio_resid < sizeof(*rq) + (rq->dir ? 0 : len)) {
		error = EMSGSIZE;
		goto out_locked;
	}
	off = sizeof(*rq);
	if (!rq->dir) {
		for (; n < xfer->nframes; n++) {
			usbd_copy_out(xfer->frbuffers + n, 0, sc->sc_rbuf + off, xfer->frlengths[n]);
			off += xfer->frlengths[n];
		}
	}
	id = td->id;
	td->sent = 1;
	USB_BUS_UNLOCK(&sc->sc_bus);
	error = uiomove(sc->sc_rbuf, off, uio);
	if (error) {
		/* found again by its id: it may have been completed (timeout, unplug) while the lock was dropped */
		USB_BUS_LOCK(&sc->sc_bus);
		if ((xfer = qvhci_find(sc, id)) != NULL) {
			((struct qvhci_td *)xfer->td_transfer_first)->sent = 0;
			selwakeuppri(&sc->sc_rsel, PZERO);
		}
		USB_BUS_UNLOCK(&sc->sc_bus);
	}
	sx_xunlock(&sc->sc_rlock);
	return (error);
out_locked:
	USB_BUS_UNLOCK(&sc->sc_bus);
	sx_xunlock(&sc->sc_rlock);
	return (error);
}

static usb_error_t
qvhci_status(int32_t st)
{
	switch (st) {
	case 0: return (USB_ERR_NORMAL_COMPLETION);
	case -32: return (USB_ERR_STALLED);		/* EPIPE */
	case -2: case -104: return (USB_ERR_CANCELLED);	/* ENOENT, ECONNRESET */
	case -110: return (USB_ERR_TIMEOUT);		/* ETIMEDOUT */
	case -121: return (USB_ERR_NORMAL_COMPLETION);	/* EREMOTEIO: short packet */
	default: return (USB_ERR_IOERROR);
	}
}

static int
qvhci_cdev_write(struct cdev *dev, struct uio *uio, int ioflag)
{
	struct qvhci_softc *sc = dev->si_drv1;
	struct qvhci_rsp rs;
	struct usb_xfer *xfer;
	uint32_t n, off, take;
	int error;

	if (uio->uio_resid < sizeof(rs) || uio->uio_resid > sizeof(rs) + QVHCI_MAXLEN)
		return (EINVAL);
	sx_xlock(&sc->sc_wlock);
	error = uiomove(&rs, sizeof(rs), uio);
	if (error == 0 && (rs.magic != QVHCI_MAGIC || rs.actual > QVHCI_MAXLEN ||
	    rs.actual != uio->uio_resid))
		error = EINVAL;
	if (error == 0 && rs.actual)
		error = uiomove(sc->sc_wbuf, rs.actual, uio);
	if (error) {
		sx_xunlock(&sc->sc_wlock);
		return (error);
	}
	USB_BUS_LOCK(&sc->sc_bus);
	xfer = qvhci_find(sc, rs.id);
	if (xfer != NULL && ((struct qvhci_td *)xfer->td_transfer_first)->sent) {
		n = xfer->flags_int.control_xfr ? 1 : 0;
		off = 0;
		if (xfer->flags_int.control_xfr) {
			uint8_t bm;
			usbd_copy_out(xfer->frbuffers, 0, &bm, 1);
			if (!(bm & UT_READ))
				rs.actual = qvhci_data_len(xfer, 1);	/* OUT: all sent */
			else
				goto in_copy;
		} else if (UE_GET_DIR(xfer->endpointno) != UE_DIR_IN) {
			rs.actual = qvhci_data_len(xfer, 0);
		} else {
in_copy:
			/* IN: fill the frames in order; a short transfer ends early */
			for (; n < xfer->nframes; n++) {
				take = MIN(xfer->frlengths[n], rs.actual - off);
				if (take)
					usbd_copy_in(xfer->frbuffers + n, 0, sc->sc_wbuf + off, take);
				xfer->frlengths[n] = take;
				off += take;
			}
		}
		xfer->aframes = xfer->nframes;
		qvhci_done(xfer, qvhci_status(rs.status));
	}
	USB_BUS_UNLOCK(&sc->sc_bus);
	sx_xunlock(&sc->sc_wlock);
	return (0);
}

static int
qvhci_cdev_ioctl(struct cdev *dev, u_long cmd, caddr_t data, int fflag, struct thread *td)
{
	struct qvhci_softc *sc = dev->si_drv1;
	int speed;

	switch (cmd) {
	case QVHCI_ATTACH:
		speed = *(int *)data;
		if (speed < QVHCI_SPEED_LOW || speed > QVHCI_SPEED_HIGH)
			return (EINVAL);
		return (qvhci_plug(sc, speed));
	case QVHCI_DETACH:
		qvhci_unplug(sc);
		return (0);
	}
	return (ENOTTY);
}

static int
qvhci_cdev_poll(struct cdev *dev, int events, struct thread *td)
{
	struct qvhci_softc *sc = dev->si_drv1;
	int revents = events & (POLLOUT | POLLWRNORM);

	USB_BUS_LOCK(&sc->sc_bus);
	if (sc->sc_dying)
		revents |= POLLHUP;	/* the driver is going away: a read gets ENXIO */
	else if (events & (POLLIN | POLLRDNORM)) {
		if (qvhci_find(sc, 0) != NULL)
			revents |= events & (POLLIN | POLLRDNORM);
		else
			selrecord(td, &sc->sc_rsel);
	}
	USB_BUS_UNLOCK(&sc->sc_bus);
	return (revents);
}

static struct cdevsw qvhci_cdevsw = {
	.d_version = D_VERSION,
	.d_open = qvhci_cdev_open,
	.d_close = qvhci_cdev_close,
	.d_read = qvhci_cdev_read,
	.d_write = qvhci_cdev_write,
	.d_ioctl = qvhci_cdev_ioctl,
	.d_poll = qvhci_cdev_poll,
	.d_name = "qvhci",
};

/*------------------------------------------------------------------------*
 * newbus
 *------------------------------------------------------------------------*/
static void
qvhci_identify(driver_t *driver, device_t parent)
{
	if (device_find_child(parent, QVHCI_DRV, DEVICE_UNIT_ANY) == NULL)
		BUS_ADD_CHILD(parent, 0, QVHCI_DRV, DEVICE_UNIT_ANY);
}

static int
qvhci_probe(device_t dev)
{
	device_set_desc(dev, "Qubes USB proxy host controller (qvhci)");
	return (BUS_PROBE_NOWILDCARD);
}

static int
qvhci_detach(device_t dev)
{
	struct qvhci_softc *sc = device_get_softc(dev);
	int error;

	/*
	 * The bus below first: if it will not go, nothing has been taken away yet and /dev/qvhci still works.
	 * (Destroyed first, a failed detach left a controller without its device node.)
	 */
	error = bus_generic_detach(dev);
	if (error)
		return (error);
	/*
	 * Then the readers. destroy_dev() waits for every thread inside the device's methods, and a read waiting
	 * for a request would wait for ever: mark the driver dying and wake them, they return ENXIO.
	 */
	if (sc->sc_mem_ok) {
		USB_BUS_LOCK(&sc->sc_bus);
		sc->sc_dying = 1;
		qvhci_wake_readers(sc);
		USB_BUS_UNLOCK(&sc->sc_bus);
	}
	if (sc->sc_cdev != NULL) {
		destroy_dev(sc->sc_cdev);
		sc->sc_cdev = NULL;
	}
	if (sc->sc_bus.bdev != NULL) {
		device_delete_child(dev, sc->sc_bus.bdev);
		sc->sc_bus.bdev = NULL;
	}
	/* only what was allocated: after a failed usb_bus_mem_alloc_all() there is nothing, and no bus lock */
	if (sc->sc_mem_ok) {
		usb_bus_mem_free_all(&sc->sc_bus, NULL);
		sc->sc_mem_ok = 0;
	}
	seldrain(&sc->sc_rsel);
	free(sc->sc_rbuf, M_QVHCI);
	free(sc->sc_wbuf, M_QVHCI);
	sx_destroy(&sc->sc_rlock);
	sx_destroy(&sc->sc_wlock);
	return (0);
}

static int
qvhci_attach(device_t dev)
{
	struct qvhci_softc *sc = device_get_softc(dev);
	struct make_dev_args mda;
	int error;

	sc->sc_dev = dev;
	sc->sc_bus.parent = dev;
	sc->sc_bus.devices = sc->sc_devices;
	sc->sc_bus.devices_max = QVHCI_MAX_DEVICES;
	sc->sc_bus.dma_bits = 32;
	sx_init(&sc->sc_rlock, "qvhci read");
	sx_init(&sc->sc_wlock, "qvhci write");
	sc->sc_rbuf = malloc(sizeof(struct qvhci_req) + QVHCI_MAXLEN, M_QVHCI, M_WAITOK | M_ZERO);
	sc->sc_wbuf = malloc(QVHCI_MAXLEN, M_QVHCI, M_WAITOK | M_ZERO);

	if (usb_bus_mem_alloc_all(&sc->sc_bus, USB_GET_DMA_TAG(dev), NULL)) {
		error = ENOMEM;
		goto fail;
	}
	sc->sc_mem_ok = 1;
	sc->sc_bus.usbrev = USB_REV_2_0;
	sc->sc_bus.methods = &qvhci_bus_methods;
	sc->p_powered = 1;

	sc->sc_bus.bdev = device_add_child(dev, "usbus", DEVICE_UNIT_ANY);
	if (sc->sc_bus.bdev == NULL) {
		error = ENXIO;
		goto fail;
	}
	device_set_ivars(sc->sc_bus.bdev, &sc->sc_bus);

	make_dev_args_init(&mda);
	mda.mda_devsw = &qvhci_cdevsw;
	mda.mda_uid = UID_ROOT;
	mda.mda_gid = GID_WHEEL;
	mda.mda_mode = 0600;
	mda.mda_si_drv1 = sc;
	error = make_dev_s(&mda, &sc->sc_cdev, "qvhci");
	if (error)
		goto fail;

	error = device_probe_and_attach(sc->sc_bus.bdev);
	if (error)
		goto fail;
	return (0);
fail:
	qvhci_detach(dev);
	return (error);
}

static device_method_t qvhci_methods[] = {
	DEVMETHOD(device_identify, qvhci_identify),
	DEVMETHOD(device_probe, qvhci_probe),
	DEVMETHOD(device_attach, qvhci_attach),
	DEVMETHOD(device_detach, qvhci_detach),
	DEVMETHOD(device_suspend, bus_generic_suspend),
	DEVMETHOD(device_resume, bus_generic_resume),
	DEVMETHOD(device_shutdown, bus_generic_shutdown),
	DEVMETHOD_END
};

static driver_t qvhci_driver = {
	.name = QVHCI_DRV,
	.methods = qvhci_methods,
	.size = sizeof(struct qvhci_softc),
};

DRIVER_MODULE(qvhci, nexus, qvhci_driver, 0, 0);
MODULE_DEPEND(qvhci, usb, 1, 1, 1);
MODULE_VERSION(qvhci, 1);
