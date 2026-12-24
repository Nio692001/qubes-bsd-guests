/* SPDX-License-Identifier: ISC */
/* usbmock.h: the few names of OpenBSD's USB stack that qvhci(4)'s transfer code uses (see kmock.h). */
#ifndef USBMOCK_H
#define USBMOCK_H
#include "kmock.h"

typedef enum {
	USBD_NORMAL_COMPLETION = 0, USBD_IN_PROGRESS, USBD_PENDING_REQUESTS, USBD_NOT_STARTED, USBD_INVAL,
	USBD_NOMEM, USBD_CANCELLED, USBD_BAD_ADDRESS, USBD_IN_USE, USBD_NO_ADDR, USBD_SET_ADDR_FAILED,
	USBD_NO_POWER, USBD_TOO_DEEP, USBD_IOERROR, USBD_NOT_CONFIGURED, USBD_TIMEOUT, USBD_SHORT_XFER,
	USBD_STALLED, USBD_INTERRUPTED
} usbd_status;
typedef uint8_t uByte;
typedef uint8_t uWord[2];
typedef struct { uByte bmRequestType, bRequest; uWord wValue, wIndex, wLength; } usb_device_request_t;
typedef struct { uByte bLength, bDescriptorType, bEndpointAddress, bmAttributes; uWord wMaxPacketSize; uByte bInterval; } usb_endpoint_descriptor_t;
#define UT_READ			0x80
#define UT_WRITE_DEVICE		0x00
#define UR_SET_ADDRESS		0x05
#define UE_DIR_IN		0x80
#define UE_GET_DIR(a)		((a) & 0x80)
#define UE_GET_ADDR(a)		((a) & 0x0f)
#define UE_GET_XFERTYPE(a)	((a) & 0x03)
#define UE_CONTROL		0
#define UE_ISOCHRONOUS		1
#define UE_BULK			2
#define UE_INTERRUPT		3
#define USB_CONTROL_ENDPOINT	0
#define URQ_REQUEST		0x01
#define USBREV_2_0		4
#define DV_DULL			0

struct usbd_xfer; struct usbd_pipe; struct usbd_device; struct usbd_bus;
struct usbd_bus_methods {
	usbd_status (*open_pipe)(struct usbd_pipe *); int (*dev_setaddr)(struct usbd_device *, int);
	void (*soft_intr)(void *); void (*do_poll)(struct usbd_bus *);
	struct usbd_xfer *(*allocx)(struct usbd_bus *); void (*freex)(struct usbd_bus *, struct usbd_xfer *);
};
struct usbd_pipe_methods {
	usbd_status (*transfer)(struct usbd_xfer *); usbd_status (*start)(struct usbd_xfer *);
	void (*abort)(struct usbd_xfer *); void (*close)(struct usbd_pipe *);
	void (*cleartoggle)(struct usbd_pipe *); void (*done)(struct usbd_xfer *);
};
struct usbd_bus {
	struct device bdev; int usbrev; const struct usbd_bus_methods *methods; size_t pipe_size;
	void *dmatag; struct device *usbctl; int dying;
};
struct usbd_endpoint { usb_endpoint_descriptor_t *edesc; };
struct usbd_device { struct usbd_bus *bus; int depth; int address; };
struct usbd_pipe {
	struct usbd_device *device; struct usbd_endpoint *endpoint; const struct usbd_pipe_methods *methods;
	int repeat, running, interval;
	struct { struct usbd_xfer *sqh_first; struct usbd_xfer **sqh_last; } queue;
};
struct usb_dma { void *kaddr; };
struct usbd_xfer {
	struct usbd_pipe *pipe; struct usbd_device *device; usb_device_request_t request;
	int rqflags, flags, done; uint32_t length, actlen, timeout; usbd_status status;
	struct timeout timeout_handle; struct usb_dma dmabuf;
	struct { struct usbd_xfer *sqe_next; } next;
	int completions;		/* the test's count of usb_transfer_complete() calls */
	int freed;			/* set by the test's callback when it frees the transfer */
};
#define KERNADDR(dma, off)	((void *)((char *)(dma)->kaddr + (off)))
struct cfattach { size_t ca_devsize; int (*ca_match)(struct device *, void *, void *); void (*ca_attach)(struct device *, struct device *, void *); };
struct cfdriver { void **cd_devs; const char *cd_name; int cd_class; int cd_ndevs; };
extern int pci_bus_dma_tag;
int	usbctlprint(void *, const char *);
struct device *config_found(struct device *, void *, int (*)(void *, const char *));
usbd_status usb_insert_transfer(struct usbd_xfer *);
void	usb_transfer_complete(struct usbd_xfer *);
int	usbd_set_address(struct usbd_device *, int);
#endif
