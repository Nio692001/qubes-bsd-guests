/* Lab stub: the vchan and gnttab sources only need barriers and the page size. */
#ifndef XENCTRL_STUB_H
#define XENCTRL_STUB_H
#include <stdint.h>
#include <stddef.h>
#include <xen/xen.h>
#include "xentoollog.h"
#include "xen-barrier.h"
#define XC_PAGE_SHIFT	12
#define XC_PAGE_SIZE	(1UL << XC_PAGE_SHIFT)
#define XC_PAGE_MASK	(~(XC_PAGE_SIZE-1))
#endif
