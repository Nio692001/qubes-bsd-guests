/* qvhci: Qubes USB proxy virtual host controller for FreeBSD -- kernel/userland interface. */
#ifndef _QVHCI_H_
#define	_QVHCI_H_
#include <sys/ioccom.h>

#define	QVHCI_MAGIC	0x71766863	/* "qvhc" */
#define	QVHCI_MAXLEN	(256 * 1024)

/* read(2) from /dev/qvhci: one request, followed by len bytes when dir == 0 (OUT) */
struct qvhci_req {
	uint32_t magic;
	uint32_t id;		/* handle for the completion */
	uint32_t dir;		/* 1 = IN (device to host), 0 = OUT */
	uint32_t ep;		/* endpoint number, without the direction bit */
	uint32_t type;		/* UE_CONTROL, UE_BULK, UE_INTERRUPT */
	uint32_t len;		/* data stage length (IN: buffer size) */
	uint32_t interval;
	uint8_t setup[8];	/* control only */
};

/* write(2) to /dev/qvhci: one completion, followed by actual bytes when the request was IN */
struct qvhci_rsp {
	uint32_t magic;
	uint32_t id;
	int32_t status;		/* 0, or a negative Linux errno from the backend (-32 = stall) */
	uint32_t actual;
};

#define	QVHCI_SPEED_LOW		1
#define	QVHCI_SPEED_FULL	2
#define	QVHCI_SPEED_HIGH	3

#define	QVHCI_ATTACH	_IOW('q', 1, int)	/* plug a device in, at this speed */
#define	QVHCI_DETACH	_IO('q', 2)		/* unplug it */
#endif
