/* SPDX-License-Identifier: ISC */
/*
 * test_xendev.c: /dev/xen/evtchn and /dev/xen/xenstore as the patch series
 * carries them (xendev.c out of 0009 to 0020, written by the test runner).
 * Review items T-016, T-025 and T-038 of 2026-12-23.  Only names the driver
 * had before those fixes are used, so the test also builds against the older
 * series.
 */
#include <setjmp.h>
#include "kmock.h"
#include KSRC
#include "kmock.c"
#include "ktest.h"

#define DEV_EVTCHN	0
#define DEV_XENSTORE	1

void	xengnt_init(void) {}
int	xengnt_ioctl(u_long cmd, caddr_t data, struct proc *p) { (void)cmd; (void)data; (void)p; return (ENOTTY); }

static struct proc	root;

/* One xenstore request: header (type, request id, transaction, length) and payload. */
static size_t
xsmsg(char *out, uint32_t type, uint32_t rid, const char *payload, size_t len)
{
	uint32_t hdr[4] = { type, rid, 0, (uint32_t)len };

	memcpy(out, hdr, 16);
	memcpy(out + 16, payload, len);
	return (16 + len);
}

static int
dwrite(int dev, char *buf, size_t len, int flag)
{
	struct uio uio = { buf, len, 0, 0, 1 };

	return (xendevwrite(dev, &uio, flag));
}

/* Returns the error; *got is how much was read. */
static int
dread(int dev, char *buf, size_t len, int flag, size_t *got)
{
	struct uio uio = { buf, len, 0, 0, 0 };
	int error = xendevread(dev, &uio, flag);

	*got = uio.done;
	return (error);
}

/* T-016: two requests before any reply is read; replies come whole and in order, also in pieces. */
static void
t016_pipelined_requests_keep_their_replies(void)
{
	char w[128], r[128];
	uint32_t hdr[4];
	size_t n, got;

	kmock_reset();
	CHECK(xendevopen(DEV_XENSTORE, 0, 0, &root) == 0, "open");
	n = xsmsg(w, XS_READ, 11, "first/key", 10);
	n += xsmsg(w + n, XS_READ, 22, "second/key", 11);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0, "two requests in one write");

	CHECK(dread(DEV_XENSTORE, r, 16, IO_NDELAY, &got) == 0 && got == 16, "header of the first reply");
	memcpy(hdr, r, 16);
	CHECK(hdr[1] == 11 && hdr[3] == 10, "first reply: request id %u length %u, want 11 and 10: the second request overwrote it",
	    hdr[1], hdr[3]);
	memset(r, 0, sizeof(r));
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == 0 && got == 10 && memcmp(r, "first/key", 10) == 0,
	    "payload of the first reply: %zu bytes \"%.20s\"", got, r);
	memset(r, 0, sizeof(r));
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == 0 && got == 27, "the second reply: %zu bytes", got);
	memcpy(hdr, r, 16);
	CHECK(hdr[1] == 22 && memcmp(r + 16, "second/key", 11) == 0, "second reply: request id %u", hdr[1]);
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == EAGAIN, "nothing more to read");

	/* a request written while the first reply is half read does not disturb it */
	n = xsmsg(w, XS_READ, 33, "third/key", 10);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0, "third request");
	CHECK(dread(DEV_XENSTORE, r, 16, IO_NDELAY, &got) == 0 && got == 16, "its header");
	n = xsmsg(w, XS_READ, 44, "fourth/key", 11);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0, "fourth request, the third reply half read");
	memset(r, 0, sizeof(r));
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == 0 && got == 10 && memcmp(r, "third/key", 10) == 0,
	    "rest of the third reply: %zu bytes \"%.20s\"", got, r);
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == 0 && got == 27, "the fourth reply");
	CHECK(xendevclose(DEV_XENSTORE, 0, 0, &root) == 0, "close");
}

/* T-016: a copy to the caller that fails takes nothing off the queue. */
static void
t016_failed_copy_keeps_the_reply(void)
{
	char w[64], r[64];
	struct uio bad = { r, 64, 0, EFAULT, 0 };
	size_t n, got;

	kmock_reset();
	CHECK(xendevopen(DEV_XENSTORE, 0, 0, &root) == 0, "open");
	n = xsmsg(w, XS_READ, 7, "a/key", 6);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0, "request");
	CHECK(xendevread(DEV_XENSTORE, &bad, IO_NDELAY) == EFAULT, "the failing read");
	memset(r, 0, sizeof(r));
	CHECK(dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got) == 0 && got == 22 && memcmp(r + 16, "a/key", 6) == 0,
	    "the reply after a failed copy: %zu bytes (lost if 0)", got);
	xendevclose(DEV_XENSTORE, 0, 0, &root);
}

/* T-016: the reply queue is bounded: a writer that never reads is told to wait. */
static void
t016_reply_queue_is_bounded(void)
{
	char w[64];
	size_t n;
	int i, error = 0;

	kmock_reset();
	CHECK(xendevopen(DEV_XENSTORE, 0, 0, &root) == 0, "open");
	for (i = 0; i < 100 && error == 0; i++) {
		n = xsmsg(w, XS_READ, 100 + i, "k", 2);
		error = dwrite(DEV_XENSTORE, w, n, IO_NDELAY);
	}
	CHECK(error == EAGAIN && i > 2 && i < 100, "%d requests taken without a read, last error %d", i, error);
	xendevclose(DEV_XENSTORE, 0, 0, &root);
}

/* T-025: an UNWATCH that xenstored refuses leaves the watch on record, and close removes it. */
static void
t025_failed_unwatch_keeps_the_record(void)
{
	char w[64], r[64];
	struct xenxs_user *xx;
	size_t n, got;

	kmock_reset();
	CHECK(xendevopen(DEV_XENSTORE, 0, 0, &root) == 0, "open");
	xx = xenxs_lookup(DEV_XENSTORE);
	n = xsmsg(w, XS_WATCH, 1, "some/path\0tok", 14);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0 && xx->xx_nwatch == 1, "watch set: %u on record", xx->xx_nwatch);
	dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got);

	kmock_xsraw_error = "EINVAL";
	n = xsmsg(w, XS_UNWATCH, 2, "some/path\0tok", 14);
	CHECK(dwrite(DEV_XENSTORE, w, n, 0) == 0, "unwatch, refused by xenstored");
	CHECK(xx->xx_nwatch == 1, "the watch record was dropped although xenstored still has the watch");
	dread(DEV_XENSTORE, r, 64, IO_NDELAY, &got);
	kmock_xsraw_error = NULL;

	CHECK(kmock_xsraw_calls[XS_UNWATCH] == 1, "one unwatch so far");
	xendevclose(DEV_XENSTORE, 0, 0, &root);
	CHECK(kmock_xsraw_calls[XS_UNWATCH] == 2, "close did not remove the watch that was left (%u unwatch calls)",
	    kmock_xsraw_calls[XS_UNWATCH]);

	/* "no such watch" is as good as removed */
	kmock_reset();
	xendevopen(DEV_XENSTORE, 0, 0, &root);
	xx = xenxs_lookup(DEV_XENSTORE);
	n = xsmsg(w, XS_WATCH, 1, "some/path\0tok", 14);
	dwrite(DEV_XENSTORE, w, n, 0);
	kmock_xsraw_error = "ENOENT";
	n = xsmsg(w, XS_UNWATCH, 2, "some/path\0tok", 14);
	dwrite(DEV_XENSTORE, w, n, 0);
	CHECK(xx->xx_nwatch == 0, "ENOENT from xenstored: the record stays (%u)", xx->xx_nwatch);
	kmock_xsraw_error = NULL;
	xendevclose(DEV_XENSTORE, 0, 0, &root);
}

static void
bind_and_fire(void)
{
	struct { u_int remote_domain, remote_port, port; } bi = { 3, 4, 0 };
	struct xenevt_port *xp;

	CHECK(xendevioctl(DEV_EVTCHN, IOCTL_EVTCHN_BIND_INTERDOMAIN, (caddr_t)&bi, 0, &root) == 0, "bind");
	xp = xenevt_lookup_port(xenevt_lookup(DEV_EVTCHN), bi.port);
	CHECK(xp != NULL, "the bound port");
	if (xp != NULL)
		xenevt_intr(xp);
}

/* T-038: a read too small for a port is an error; a failed copy loses no event. */
static void
t038_evtchn_read(void)
{
	uint32_t port = 0;
	struct uio bad = { (char *)&port, 4, 0, EFAULT, 0 };
	size_t got;
	int error;

	kmock_reset();
	CHECK(xendevopen(DEV_EVTCHN, 0, 0, &root) == 0, "open");
	error = dread(DEV_EVTCHN, (char *)&port, 2, IO_NDELAY, &got);
	CHECK(error == EINVAL, "a 2-byte read returned %d (0 reads as end of file), want EINVAL", error);

	bind_and_fire();
	CHECK(xendevread(DEV_EVTCHN, &bad, IO_NDELAY) == EFAULT, "the failing read");
	error = dread(DEV_EVTCHN, (char *)&port, 4, IO_NDELAY, &got);
	CHECK(error == 0 && got == 4 && port == 7, "after a failed copy the event is gone: error %d, %zu bytes, port %u",
	    error, got, port);
	error = dread(DEV_EVTCHN, (char *)&port, 4, IO_NDELAY, &got);
	CHECK(error == EAGAIN, "the event was delivered twice (%d)", error);
	xendevclose(DEV_EVTCHN, 0, 0, &root);
}

static jmp_buf	closer_blocked;
static int	sleeps;

static void
closer_waits(void)
{
	longjmp(closer_blocked, 1);	/* the closing thread stays in refcnt_finalize() */
}

/* While the reader sleeps, another thread closes the device under it (revoke(2)). */
static int
close_while_asleep(const void *id, const char *wmesg)
{
	(void)id; (void)wmesg;
	if (sleeps++ > 0)
		return (EINTR);		/* asleep again: nothing woke it for good */
	if (setjmp(closer_blocked) == 0)
		xendevclose(DEV_EVTCHN, 0, 0, &root);
	return (0);
}

/* T-016: close does not free an open under a thread that sleeps in it. */
static void
t016_close_waits_for_a_sleeping_reader(void)
{
	uint32_t port;
	size_t got;
	int error;

	kmock_reset();
	sleeps = 0;
	CHECK(xendevopen(DEV_EVTCHN, 0, 0, &root) == 0, "open");
	kmock_sleep_hook = close_while_asleep;
	kmock_finalize_hook = closer_waits;
	error = dread(DEV_EVTCHN, (char *)&port, 4, 0, &got);
	CHECK(kmock_finalize_waits == 1, "close did not wait for the reader inside: it freed the open under it");
	CHECK(error == ENXIO, "the sleeping reader returned %d, want ENXIO (device closed)", error);
}

int
main(void)
{
	xendevattach(1);
	RUN(t016_pipelined_requests_keep_their_replies);
	RUN(t016_failed_copy_keeps_the_reply);
	RUN(t016_reply_queue_is_bounded);
	RUN(t025_failed_unwatch_keeps_the_record);
	RUN(t038_evtchn_read);
	RUN(t016_close_waits_for_a_sleeping_reader);
	KTEST_END();
}
