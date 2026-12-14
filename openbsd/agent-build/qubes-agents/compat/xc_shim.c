/* Lab shim, see compat/xenctrl.h. */
#include <sys/ioctl.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
#include "xenctrl.h"

/* OpenBSD lab ioctl on /dev/xen/evtchn: EVTCHNOP_status, as Xen allows it. */
#define IOCTL_EVTCHN_STATUS _IOWR('E', 64, struct evtchn_status)

struct xc_interface_core { int fd; };

xc_interface *
xc_interface_open(xentoollog_logger *l, xentoollog_logger *dl, unsigned f)
{
    xc_interface *x;

    if ((x = calloc(1, sizeof(*x))) == NULL)
        return NULL;
    if ((x->fd = open("/dev/xen/evtchn", O_RDWR | O_CLOEXEC)) == -1) {
        free(x);
        return NULL;
    }
    return x;
}

int
xc_interface_close(xc_interface *x)
{
    if (x == NULL)
        return 0;
    close(x->fd);
    free(x);
    return 0;
}

int
xc_domain_getinfo_single(xc_interface *x, uint32_t dom, xc_domaininfo_t *i)
{
    errno = EPERM;      /* as for any unprivileged domain */
    return -1;
}

int
xc_evtchn_status(xc_interface *x, xc_evtchn_status_t *st)
{
    return ioctl(x->fd, IOCTL_EVTCHN_STATUS, st) == -1 ? -1 : 0;
}
