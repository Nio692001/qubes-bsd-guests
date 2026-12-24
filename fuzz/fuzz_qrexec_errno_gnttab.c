/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 6: OpenBSD qrexec errno translation, OpenBSD Xen gnttab/gntshr
 * backend, and FreeBSD libxenvchan_close unmap size fuzzer.
 *
 * Faithfully extracts:
 *  - errno_to_linux() from openbsd/user-qrexec/0001-qrexec-lib-unpack-...patch
 *  - errno_from_linux() from openbsd/user-qrexec/0002-qrexec-lib-pack-...patch
 *  - osdep_gnttab_grant_map / unmap and osdep_gntshr_share_pages / unshare
 *    from openbsd/agent-build/xen-patches/0001-tools-libs-openbsd-...patch
 *  - libxenvchan_close() buffer unmap logic from
 *    freebsd-src-snapshot/pkg/qubes-vm-agent/xenvchan/0002-vchan-close-unmap.patch
 */
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#include "fuzz_util.h"

/* =========================================================================
 * Part A: OpenBSD qrexec errno translation (0001 + 0002)
 * Using OpenBSD's exact errno numbers so tests are host-OS independent.
 * ========================================================================= */
#define OBSD_EIO          5
#define OBSD_EDEADLK      11   /* Linux 11 is EAGAIN! */
#define OBSD_EAGAIN       35   /* Linux 35 is EDEADLK! */
#define OBSD_EOPNOTSUPP   45
#define OBSD_ELOOP        62
#define OBSD_ENAMETOOLONG 63
#define OBSD_ENOTEMPTY    66
#define OBSD_EDQUOT       69
#define OBSD_ENOSYS       78
#define OBSD_EOVERFLOW    84
#define OBSD_EILSEQ       86
#define OBSD_ENOLINK      96   /* ELAST + 1 on OpenBSD */
#define QREXEC_LEGAL_EOF  0x31415926

/* Faithfully extracted from openbsd/user-qrexec/0001-...patch */
static int errno_to_linux(int code)
{
	if (code < 0)
		return 5;
	if (code == OBSD_EAGAIN)
		return 11;
	if (code == OBSD_EDEADLK)
		return 35;
	if (code <= 34 || code == QREXEC_LEGAL_EOF)
		return code;
	switch (code) {
	case OBSD_ENAMETOOLONG: return 36;
	case OBSD_ENOSYS:       return 38;
	case OBSD_ENOTEMPTY:    return 39;
	case OBSD_ELOOP:        return 40;
	case OBSD_ENOLINK:      return 67;
	case OBSD_EOVERFLOW:    return 75;
	case OBSD_EILSEQ:       return 84;
	case OBSD_EOPNOTSUPP:   return 95;
	case OBSD_EDQUOT:       return 122;
	default:                return 5; /* EIO */
	}
}

/* Faithfully extracted from openbsd/user-qrexec/0002-...patch */
static int errno_from_linux(int code)
{
	if (code < 0)
		return OBSD_EIO;
	if (code == 11)
		return OBSD_EAGAIN;
	if (code == 35)
		return OBSD_EDEADLK;
	if (code <= 34)
		return code;
	switch (code) {
	case 36:  return OBSD_ENAMETOOLONG;
	case 38:  return OBSD_ENOSYS;
	case 39:  return OBSD_ENOTEMPTY;
	case 40:  return OBSD_ELOOP;
	case 67:  return OBSD_ENOLINK;
	case 75:  return OBSD_EOVERFLOW;
	case 84:  return OBSD_EILSEQ;
	case 95:  return OBSD_EOPNOTSUPP;
	case 122: return OBSD_EDQUOT;
	default:  return OBSD_EIO;
	}
}

/* =========================================================================
 * Part B: OpenBSD libxengnttab / libxengntshr (xen-patches/0001)
 * ========================================================================= */
#define GNT_PAGE                        4096U
#define XENGNT_NONOTIFY                 0xffffffffU
#define XENGNT_F_RO                     0x0001U
#define XENGNTTAB_GRANT_MAP_SINGLE_DOMAIN 0x0001
#define XEN_DOMID_FIRST_RESERVED        0x7ff0U

typedef uint32_t evtchn_port_t;

struct xengnt_map {
	void           *gm_addr;
	const uint32_t *gm_refs;
	uint32_t        gm_count;
	uint32_t        gm_notify_off;
	uint32_t        gm_notify_port;
	uint16_t        gm_domid;
	uint16_t        gm_flags;
};

struct xengnt_alloc {
	void     *ga_addr;
	uint32_t *ga_refs;
	uint32_t  ga_count;
	uint32_t  ga_notify_off;
	uint32_t  ga_notify_port;
	uint16_t  ga_domid;
	uint16_t  ga_flags;
};

struct mock_xengnt_handle {
	int fd;
};

static int mock_ioctl_calls;
static struct xengnt_map mock_last_map;
static struct xengnt_alloc mock_last_alloc;
static int mock_munmap_calls;
static size_t mock_last_munmap_len;
static uint8_t mock_dummy_page[64];

static int mock_ioctl_map(struct xengnt_map *gm)
{
	mock_ioctl_calls++;
	mock_last_map = *gm;
	gm->gm_addr = mock_dummy_page;
	return 0;
}

static int mock_ioctl_alloc(struct xengnt_alloc *ga)
{
	mock_ioctl_calls++;
	mock_last_alloc = *ga;
	ga->ga_addr = mock_dummy_page;
	return 0;
}

static int mock_munmap(void *addr, size_t len)
{
	(void)addr;
	mock_munmap_calls++;
	mock_last_munmap_len = len;
	return 0;
}

/* Faithfully extracted from openbsd/agent-build/xen-patches/0001 lines 372-473 */
static void *osdep_gnttab_grant_map(struct mock_xengnt_handle *xgt,
    uint32_t count, int flags, int prot, uint32_t *domids, uint32_t *refs,
    uint32_t notify_offset, evtchn_port_t notify_port)
{
	struct xengnt_map gm;
	uint32_t i;

	(void)xgt;
	if (count == 0 || !domids || domids[0] >= XEN_DOMID_FIRST_RESERVED) {
		errno = EINVAL;
		return NULL;
	}
	if (!(flags & XENGNTTAB_GRANT_MAP_SINGLE_DOMAIN))
		for (i = 1; i < count; i++)
			if (domids[i] != domids[0]) {
				errno = EINVAL;
				return NULL;
			}

	memset(&gm, 0, sizeof(gm));
	gm.gm_refs = refs;
	gm.gm_count = count;
	gm.gm_domid = (uint16_t)domids[0];
	gm.gm_flags = (prot & PROT_WRITE) ? 0 : XENGNT_F_RO;
	gm.gm_notify_off = notify_offset < (uint64_t)count * GNT_PAGE ?
	    notify_offset : XENGNT_NONOTIFY;
	gm.gm_notify_port = notify_port == (evtchn_port_t)-1 ?
	    XENGNT_NONOTIFY : notify_port;
	if (mock_ioctl_map(&gm) == -1)
		return NULL;
	return gm.gm_addr;
}

static int osdep_gnttab_unmap(struct mock_xengnt_handle *xgt,
    void *start_address, uint32_t count)
{
	(void)xgt;
	return mock_munmap(start_address, (size_t)count * GNT_PAGE);
}

static void *osdep_gntshr_share_pages(struct mock_xengnt_handle *xgs,
    uint32_t domid, int count, uint32_t *refs, int writable,
    uint32_t notify_offset, evtchn_port_t notify_port)
{
	struct xengnt_alloc ga;

	(void)xgs;
	if (count <= 0 || domid >= XEN_DOMID_FIRST_RESERVED) {
		errno = EINVAL;
		return NULL;
	}
	memset(&ga, 0, sizeof(ga));
	ga.ga_refs = refs;
	ga.ga_count = (uint32_t)count;
	ga.ga_domid = (uint16_t)domid;
	ga.ga_flags = writable ? 0 : XENGNT_F_RO;
	ga.ga_notify_off = notify_offset < (uint64_t)(uint32_t)count * GNT_PAGE ?
	    notify_offset : XENGNT_NONOTIFY;
	ga.ga_notify_port = notify_port == (evtchn_port_t)-1 ?
	    XENGNT_NONOTIFY : notify_port;
	if (mock_ioctl_alloc(&ga) == -1)
		return NULL;
	return ga.ga_addr;
}

static int osdep_gntshr_unshare(struct mock_xengnt_handle *xgs,
    void *start_address, uint32_t count)
{
	(void)xgs;
	return mock_munmap(start_address, (size_t)count * GNT_PAGE);
}

/* =========================================================================
 * Part C: FreeBSD libxenvchan_close() unmap size calculation (xenvchan/0002)
 * ========================================================================= */
#define VCHAN_PAGE_SHIFT 12

struct mock_vchan_ring {
	void *buffer;
	int   order;
};

struct mock_vchan_ctrl {
	struct mock_vchan_ring read;
	struct mock_vchan_ring write;
	int is_server;
	void *gntshr;
	void *gnttab;
};

static int vchan_unshare_calls;
static int vchan_unmap_calls;
static uint32_t vchan_last_pages;

static void mock_xengntshr_unshare(void *h, void *buf, uint32_t npages)
{
	(void)h;
	(void)buf;
	vchan_unshare_calls++;
	vchan_last_pages = npages;
}

static void mock_xengnttab_unmap(void *h, void *buf, uint32_t npages)
{
	(void)h;
	(void)buf;
	vchan_unmap_calls++;
	vchan_last_pages = npages;
}

/* Faithfully extracted from freebsd-src-snapshot/.../xenvchan/0002-vchan-close-unmap.patch */
static void extracted_libxenvchan_close(struct mock_vchan_ctrl *ctrl)
{
	if (!ctrl)
		return;
	if (ctrl->read.buffer && ctrl->read.order >= VCHAN_PAGE_SHIFT &&
	    ctrl->read.order <= 20) {
		if (ctrl->is_server) {
			if (ctrl->gntshr)
				mock_xengntshr_unshare(ctrl->gntshr, ctrl->read.buffer,
				    (uint32_t)(1UL << (ctrl->read.order - VCHAN_PAGE_SHIFT)));
		} else if (ctrl->gnttab) {
			mock_xengnttab_unmap(ctrl->gnttab, ctrl->read.buffer,
			    (uint32_t)(1UL << (ctrl->read.order - VCHAN_PAGE_SHIFT)));
		}
	}
	if (ctrl->write.buffer && ctrl->write.order >= VCHAN_PAGE_SHIFT &&
	    ctrl->write.order <= 20) {
		if (ctrl->is_server) {
			if (ctrl->gntshr)
				mock_xengntshr_unshare(ctrl->gntshr, ctrl->write.buffer,
				    (uint32_t)(1UL << (ctrl->write.order - VCHAN_PAGE_SHIFT)));
		} else if (ctrl->gnttab) {
			mock_xengnttab_unmap(ctrl->gnttab, ctrl->write.buffer,
			    (uint32_t)(1UL << (ctrl->write.order - VCHAN_PAGE_SHIFT)));
		}
	}
}

/* ---- Fuzzer entry point ---- */
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t mode = fuzz_u8(&c) & 3;

	if (mode == 0) {
		/* Sub-target A: errno_to_linux / errno_from_linux */
		int32_t code = (int32_t)fuzz_u32(&c);
		uint8_t sel = fuzz_u8(&c);

		static const int clean_bsd[] = {
			0, 1, 2, 5, 12, 13, 17, 22, 28,
			OBSD_ENAMETOOLONG, OBSD_ENOSYS, OBSD_ENOTEMPTY,
			OBSD_ELOOP, OBSD_ENOLINK, OBSD_EOVERFLOW,
			OBSD_EILSEQ, OBSD_EOPNOTSUPP, OBSD_EDQUOT
		};
		static const int clean_lin[] = {
			0, 1, 2, 5, 12, 13, 17, 22, 28,
			36, 38, 39, 40, 67, 75, 84, 95, 122
		};
		size_t idx = sel % (sizeof(clean_bsd) / sizeof(clean_bsd[0]));
		int to = errno_to_linux(clean_bsd[idx]);
		int back = errno_from_linux(to);

		if (to != clean_lin[idx] || back != clean_bsd[idx])
			FUZZ_BUG("errno_clean_roundtrip_broken",
			    "clean errno %d -> %d -> %d (expected %d)",
			    clean_bsd[idx], to, back, clean_lin[idx]);

#ifndef FUZZ_CHECK_CLEAN_PATH
		/* EAGAIN / EDEADLK round-trip invariant */
		int lin_eagain = errno_to_linux(OBSD_EAGAIN);
		if (errno_from_linux(lin_eagain) != OBSD_EAGAIN)
			FUZZ_BUG("errno_eagain_roundtrip",
			    "errno_from_linux(errno_to_linux(EAGAIN=%d)=%d) returned %d (expected %d)",
			    OBSD_EAGAIN, lin_eagain, errno_from_linux(lin_eagain), OBSD_EAGAIN);
		if (errno_to_linux(OBSD_EDEADLK) == 11)
			FUZZ_BUG("errno_edeadlk_aliased_to_eagain",
			    "errno_to_linux(EDEADLK=11) returned 11 (Linux EAGAIN)");
		if (code < 0) {
			if (errno_to_linux(code) < 0)
				FUZZ_BUG("errno_to_linux_negative_passthrough",
				    "errno_to_linux(%d) returned negative %d",
				    code, errno_to_linux(code));
			if (errno_from_linux(code) < 0)
				FUZZ_BUG("errno_from_linux_negative_passthrough",
				    "errno_from_linux(%d) returned negative %d",
				    code, errno_from_linux(code));
		}
#else
		(void)code;
#endif
	} else if (mode == 1) {
		/* Sub-target B1: osdep_gnttab_grant_map / unmap */
		struct mock_xengnt_handle h = { 3 };
		uint8_t flags = fuzz_u8(&c) & 1;
		int prot = (fuzz_u8(&c) & 1) ? (PROT_READ | PROT_WRITE) : PROT_READ;
		uint32_t count = fuzz_u32(&c);
		uint32_t domid = fuzz_u32(&c);
		uint32_t notify_off = fuzz_u32(&c);
		evtchn_port_t notify_port = fuzz_u32(&c);
		uint8_t count_mode = fuzz_u8(&c) & 3;

#ifdef FUZZ_CHECK_CLEAN_PATH
		count = 1 + (count % 16);
		domid = domid % 64;
		(void)count_mode;
#else
		if (count_mode == 0)
			count = 0; /* test count == 0 */
		else if (count_mode == 1)
			count = 0x100000U + (count & 0xffU); /* test 32-bit count*4096 overflow */
		else
			count = 1 + (count % 16);
#endif
		/* Allocate exact-size arrays for small counts; for overflow test pass
		 * single-domain flag and 1-element array so we test count*4096 math. */
		size_t arr_n = count <= 16 ? count : 1;
		int eff_flags = count > 16 ? XENGNTTAB_GRANT_MAP_SINGLE_DOMAIN : flags;
		uint32_t *domids = arr_n ? calloc(arr_n, sizeof(uint32_t)) : NULL;
		uint32_t *refs = arr_n ? calloc(arr_n, sizeof(uint32_t)) : NULL;
		for (size_t i = 0; i < arr_n; i++) {
			domids[i] = (i == 0 || (flags & 1)) ? domid : fuzz_u32(&c);
			refs[i] = fuzz_u32(&c);
		}
		if (count == 0) {
			/* Call the real extracted function with NULL domids when count==0:
			 * ASan/SEGV directly catches the missing count==0 guard on domids[0]. */
#ifndef FUZZ_CHECK_CLEAN_PATH
			void *addr0 = osdep_gnttab_grant_map(&h, 0, eff_flags, prot,
			    NULL, NULL, notify_off, notify_port);
			if (addr0 != NULL)
				FUZZ_BUG("gnttab_count_zero_accepted",
				    "osdep_gnttab_grant_map accepted count=0");
#endif
		} else {
			mock_ioctl_calls = 0;
			void *addr = osdep_gnttab_grant_map(&h, count, eff_flags, prot,
			    domids, refs, notify_off, notify_port);
			(void)addr;
			if (addr != NULL) {
				if (domid >= XEN_DOMID_FIRST_RESERVED) {
#ifndef FUZZ_CHECK_CLEAN_PATH
					FUZZ_BUG("gnttab_domid_oob_or_trunc",
					    "osdep_gnttab_grant_map accepted domid=0x%x -> gm_domid=0x%x",
					    domid, mock_last_map.gm_domid);
#endif
				}
				uint64_t full_bytes = (uint64_t)count * (uint64_t)GNT_PAGE;
				int expect_notify = (notify_off != XENGNT_NONOTIFY) &&
				    ((uint64_t)notify_off < full_bytes);
				int got_notify = mock_last_map.gm_notify_off != XENGNT_NONOTIFY;
				if (expect_notify != got_notify) {
#ifndef FUZZ_CHECK_CLEAN_PATH
					FUZZ_BUG("gnttab_notify_off_32bit_overflow",
					    "notify_off=%u count=%u full_bytes=%llu got_notify=%d",
					    notify_off, count,
					    (unsigned long long)full_bytes, got_notify);
#endif
				}
				mock_munmap_calls = 0;
				(void)osdep_gnttab_unmap(&h, addr, count);
				if ((uint64_t)mock_last_munmap_len != full_bytes) {
#ifndef FUZZ_CHECK_CLEAN_PATH
					FUZZ_BUG("gnttab_unmap_32bit_overflow",
					    "munmap len=%zu != count(%u)*4096 (%llu)",
					    mock_last_munmap_len, count,
					    (unsigned long long)full_bytes);
#endif
				}
			}
		}
		free(domids);
		free(refs);
	} else if (mode == 2) {
		/* Sub-target B2: osdep_gntshr_share_pages / unshare */
		struct mock_xengnt_handle h = { 4 };
		uint32_t domid = fuzz_u32(&c);
		int count = (int)fuzz_u32(&c);
		uint32_t notify_off = fuzz_u32(&c);
		evtchn_port_t notify_port = fuzz_u32(&c);
		uint32_t refs[4] = { 0 };

#ifdef FUZZ_CHECK_CLEAN_PATH
		domid = domid % 64;
		count = (int)(1 + ((uint32_t)count % 4));
#else
		if ((fuzz_u8(&c) & 3) == 0)
			count = 0x100000 + (count & 0xff);
		else if ((fuzz_u8(&c) & 3) == 1)
			count = 0;
		else
			count = (int)(1 + ((uint32_t)count % 4));
#endif
		mock_ioctl_calls = 0;
		void *addr = osdep_gntshr_share_pages(&h, domid, count, refs, 1,
		    notify_off, notify_port);
		if (count <= 0 && addr != NULL)
			FUZZ_BUG("gntshr_nonpos_count_accepted",
			    "osdep_gntshr_share_pages accepted count=%d", count);
		if (addr != NULL) {
			if (domid >= XEN_DOMID_FIRST_RESERVED) {
#ifndef FUZZ_CHECK_CLEAN_PATH
				FUZZ_BUG("gntshr_domid_oob_or_trunc",
				    "osdep_gntshr_share_pages accepted domid=0x%x -> ga_domid=0x%x",
				    domid, mock_last_alloc.ga_domid);
#endif
			}
			uint64_t full_bytes = (uint64_t)(uint32_t)count * (uint64_t)GNT_PAGE;
			mock_munmap_calls = 0;
			(void)osdep_gntshr_unshare(&h, addr, (uint32_t)count);
			if ((uint64_t)mock_last_munmap_len != full_bytes) {
#ifndef FUZZ_CHECK_CLEAN_PATH
				FUZZ_BUG("gntshr_unshare_32bit_overflow",
				    "munmap len=%zu != count(%d)*4096 (%llu)",
				    mock_last_munmap_len, count,
				    (unsigned long long)full_bytes);
#endif
			}
		}
	} else {
		/* Sub-target C: FreeBSD libxenvchan_close() unmap size calculation */
		struct mock_vchan_ctrl ctrl;
		memset(&ctrl, 0, sizeof(ctrl));
		uint8_t fl = fuzz_u8(&c);
		int ro = (int)fuzz_u8(&c);
		int wo = (int)fuzz_u8(&c);

#ifdef FUZZ_CHECK_CLEAN_PATH
		ro = VCHAN_PAGE_SHIFT + (ro % 9);
		wo = VCHAN_PAGE_SHIFT + (wo % 9);
#endif
		ctrl.is_server = (fl & 1) != 0;
		ctrl.read.buffer = (fl & 2) ? mock_dummy_page : NULL;
		ctrl.write.buffer = (fl & 4) ? mock_dummy_page : NULL;
		ctrl.read.order = ro;
		ctrl.write.order = wo;
		ctrl.gntshr = (fl & 8) ? &ctrl : NULL;
		ctrl.gnttab = (fl & 16) ? &ctrl : NULL;

		vchan_unshare_calls = 0;
		vchan_unmap_calls = 0;
		vchan_last_pages = 0;
		extracted_libxenvchan_close(&ctrl);

		/* Verify valid clean orders produce exact power-of-two page count. */
		if (ctrl.write.buffer && wo >= VCHAN_PAGE_SHIFT && wo <= 20 &&
		    ((ctrl.is_server && ctrl.gntshr) || (!ctrl.is_server && ctrl.gnttab))) {
			uint32_t expect = 1U << (wo - VCHAN_PAGE_SHIFT);
			if (vchan_last_pages != expect)
				FUZZ_BUG("xenvchan_close_wrong_pages",
				    "expected %u pages for order %d, got %u",
				    expect, wo, vchan_last_pages);
		}
	}
	return 0;
}
