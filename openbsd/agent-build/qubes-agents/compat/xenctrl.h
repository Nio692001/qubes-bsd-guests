/*
 * Lab shim for OpenBSD guests: the small part of libxenctrl that
 * libvchan-xen uses.  There is deliberately no privcmd, so domctl always
 * fails with EPERM, as it does for any unprivileged domain, and the
 * peer-alive check is answered from xenstore (see xc_shim.c).
 */
#ifndef XC_SHIM_XENCTRL_H
#define XC_SHIM_XENCTRL_H
#include <stdint.h>
#include <stddef.h>
#include <xen/xen.h>
#include <xen/event_channel.h>
#include "xentoollog.h"
#include "xen-barrier.h"
#include <xenevtchn.h>

#define XC_PAGE_SHIFT   12
#define XC_PAGE_SIZE    (1UL << XC_PAGE_SHIFT)
#define XC_PAGE_MASK    (~(XC_PAGE_SIZE-1))

typedef struct xc_interface_core xc_interface;
typedef struct { uint32_t domain; uint32_t flags; } xc_domaininfo_t;
#define XEN_DOMINF_dying    (1U << 0)
typedef struct evtchn_status xc_evtchn_status_t;

xc_interface *xc_interface_open(xentoollog_logger *, xentoollog_logger *,
    unsigned);
int xc_interface_close(xc_interface *);
int xc_domain_getinfo_single(xc_interface *, uint32_t, xc_domaininfo_t *);
int xc_evtchn_status(xc_interface *, xc_evtchn_status_t *);

#define xc_evtchn_notify    xenevtchn_notify
#endif
