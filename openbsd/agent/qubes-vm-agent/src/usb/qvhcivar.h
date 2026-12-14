/* qvhci(4) for OpenBSD: Qubes USB proxy virtual host controller -- kernel/userland interface. */
#ifndef _DEV_USB_QVHCIVAR_H_
#define _DEV_USB_QVHCIVAR_H_
#include <sys/ioccom.h>

#define QVHCI_MAGIC	0x71766863
#define QVHCI_MAXLEN	(64 * 1024)

struct qvhci_req {		/* read(2): one request (+ len bytes when OUT) */
	uint32_t magic, id, dir, ep, type, len, interval;
	uint8_t setup[8];
};
struct qvhci_rsp {		/* write(2): one completion (+ actual bytes when IN) */
	uint32_t magic, id;
	int32_t status;
	uint32_t actual;
};

#define QVHCI_SPEED_LOW		1
#define QVHCI_SPEED_FULL	2
#define QVHCI_SPEED_HIGH	3
#define QVHCI_ATTACH	_IOW('q', 1, int)
#define QVHCI_DETACH	_IO('q', 2)
#endif
