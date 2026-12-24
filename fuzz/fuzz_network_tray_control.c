/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 9: Network tray, controller, FreeBSD net80211 backend, and
 * qubes-network-prompt fuzzer.
 *
 * Exercises:
 *  - Part A: network-control.h (physical, transfer) & qubes-network-control.c
 *            (allowed, OpenBSD add_network) from common/gui-agent-bsd/0004
 *  - Part B: real freebsd-src-snapshot/build/gui/network-freebsd.h
 *            (parse_nodes, scan_flags, hex, wpa_line, auth_step)
 *  - Part C: qubes-network-tray.c (mark, sample, label, panel, reply,
 *            answer_ready, activate, event) from common/gui-agent-bsd/0004
 *  - Part D: real freebsd-src-snapshot/build/gui/qubes-network-prompt.c
 *            with mocked X11 keystroke/button/client-message event queue
 */
#include <arpa/inet.h>
#include <errno.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <X11/Xproto.h>

#include "fuzz_util.h"

/* =========================================================================
 * Portable constants/structs for OpenBSD & FreeBSD net80211 + network-control
 * ========================================================================= */
#ifndef IFM_ETHER
#define IFM_ETHER     0x00000020
#endif
#ifndef IFM_IEEE80211
#define IFM_IEEE80211 0x00000080
#endif
#ifndef IFM_AVALID
#define IFM_AVALID    0x00000001
#endif
#ifndef IFM_ACTIVE
#define IFM_ACTIVE    0x00000002
#endif

#ifndef IEEE80211_CAPINFO_PRIVACY
#define IEEE80211_CAPINFO_PRIVACY 0x0010
#endif
#ifndef IEEE80211_IOC_SCAN_ACTIVE
#define IEEE80211_IOC_SCAN_ACTIVE  0x0002
#define IEEE80211_IOC_SCAN_ONCE    0x0004
#define IEEE80211_IOC_SCAN_NOPICK  0x0001
#define IEEE80211_IOC_SCAN_NOJOIN  0x0010
#define IEEE80211_IOC_SCAN_BGSCAN  0x0020
#define IEEE80211_IOC_SCAN_FOREVER 0x7fffffff
#define IEEE80211_IOC_SCAN_REQ     100
#define IEEE80211_IOC_SCAN_RESULTS 101
#define IEEE80211_IOC_DEVCAPS      102
#define IEEE80211_C_BGSCAN         0x00000001U
#define SIOCG80211                 0xc00069ebUL
#define SIOCS80211                 0x800069eaUL
#endif

/* Mock OpenBSD & FreeBSD structs (scoped with mock names where OS may define them) */
struct fuzz_ifmediareq {
	char ifm_name[IFNAMSIZ];
	int  ifm_current;
	int  ifm_active;
	int  ifm_status;
};

struct fuzz_ieee80211req_scan_result {
	uint16_t isr_len;
	uint16_t isr_ie_off;
	uint8_t  isr_ssid_len;
	uint8_t  isr_pad;
	uint16_t isr_capinfo;
};

struct fuzz_ieee80211_scan_req {
	int sr_flags;
	int sr_duration;
};

struct fuzz_ieee80211_devcaps_req {
	uint32_t dc_drivercaps;
};
#define FUZZ_DEVCAPS_SIZE(n) (sizeof(struct fuzz_ieee80211_devcaps_req) + (size_t)(n) * 4)

struct fuzz_ieee80211req {
	char   i_name[IFNAMSIZ];
	uint16_t i_type;
	uint16_t i_len;
	void  *i_data;
};

struct fuzz_ieee80211_nodereq {
	uint8_t  nr_nwid_len;
	uint8_t  nr_nwid[32];
	uint16_t nr_capinfo;
};

/* =========================================================================
 * Part A: network-control.h & qubes-network-control.c (from 0004)
 * ========================================================================= */
#define NETWORKS 48
#define AUTH_TIMEOUT (-1)
enum operation { DISCOVER = 1, JOIN, AUTO, DISCONNECT };
struct network {
	char ssid[33];
	int locked;
};
struct request {
	char name[IFNAMSIZ];
	enum operation op;
	char ssid[33], pass[64];
};
struct result {
	int ok, count;
	struct network nets[NETWORKS];
};

static const uint8_t *mock_ipc_rx_ptr;
static size_t mock_ipc_rx_len;
static uint8_t mock_ipc_tx_buf[4096];
static size_t mock_ipc_tx_len;
static int mock_ipc_fail;

static int
transfer(int fd, void *p, size_t len, int sending)
{
	(void)fd;
	if (mock_ipc_fail)
		return -1;
	if (sending) {
		if (len > sizeof(mock_ipc_tx_buf))
			return -1;
		memcpy(mock_ipc_tx_buf, p, len);
		mock_ipc_tx_len = len;
		return 0;
	}
	if (len > mock_ipc_rx_len)
		return -1;
	memcpy(p, mock_ipc_rx_ptr, len);
	mock_ipc_rx_ptr += len;
	mock_ipc_rx_len -= len;
	return 0;
}

static int
physical(const char *name, int type)
{
	static const char *skip[] = {
		"xn", "vtnet", "epair", "lagg", "tun", "netmap", "wlanmon",
		"xnf", "xnb", "vio", "vmx", "vether", "vlan", "svlan",
		"bridge", "veb", "trunk", "aggr", "tap", "pair", "carp",
		"vxlan", "etherip", "egre", "nvgre", "tpmr", "mpw", "vport"
	};
	if (!strncmp(name, "ng", 2) && name[2] >= '0' && name[2] <= '9')
		return 0;
	if (type != IFM_ETHER && type != IFM_IEEE80211)
		return 0;
	for (size_t i = 0; i < sizeof(skip)/sizeof(skip[0]); i++)
		if (!strncmp(name, skip[i], strlen(skip[i])))
			return 0;
	return 1;
}

static int
run(char *const args[], struct request *join)
{
	(void)args;
	(void)join;
	return 1;
}

/* OpenBSD add_network from 0004 lines 152-170 */
static void
obsd_add_network(struct result *r, const struct fuzz_ieee80211_nodereq *n)
{
	int len = n->nr_nwid_len;
	if (len < 1 || len > 32 || r->count >= NETWORKS)
		return;
	for (int i = 0; i < len; i++)
		if (n->nr_nwid[i] < 32 || n->nr_nwid[i] > 126)
			return;
	int locked = !!(n->nr_capinfo & IEEE80211_CAPINFO_PRIVACY);
	for (int i = 0; i < r->count; i++)
		if (strlen(r->nets[i].ssid) == (size_t)len &&
		    !memcmp(r->nets[i].ssid, n->nr_nwid, len) && r->nets[i].locked == locked)
			return;
	struct network *net = &r->nets[r->count++];
	memcpy(net->ssid, n->nr_nwid, (size_t)len);
	net->ssid[len] = 0;
	net->locked = locked;
}

/* allowed() from 0004 lines 244-261 */
static int
allowed(const struct request *q, int type)
{
	if (!memchr(q->name, 0, sizeof(q->name)) || !physical(q->name, type))
		return 0;
	size_t n = strspn(q->name, "abcdefghijklmnopqrstuvwxyz");
	if (!n || !q->name[n] || strspn(q->name+n, "0123456789") != strlen(q->name+n))
		return 0;
	if (q->op == DISCONNECT)
		return 1;
	if (type == IFM_ETHER)
		return q->op == AUTO;
	if (q->op == DISCOVER)
		return 1;
	for (size_t i = 0; i < sizeof(q->ssid) && q->ssid[i]; i++)
		if ((unsigned char)q->ssid[i] < 0x20 || (unsigned char)q->ssid[i] > 0x7e)
			return 0;
	return q->op == JOIN && q->ssid[0] && !q->ssid[32] && !q->pass[63] &&
	    !strpbrk(q->pass, "\r\n") &&
	    (!q->pass[0] || strlen(q->pass) >= 8);
}

/* =========================================================================
 * Part B: Include REAL freebsd-src-snapshot/build/gui/network-freebsd.h
 * ========================================================================= */
int PKCS5_PBKDF2_HMAC_SHA1(const char *pass, int passlen,
    const unsigned char *salt, int saltlen, int iter, int keylen,
    unsigned char *out)
{
	(void)pass; (void)passlen; (void)salt; (void)saltlen; (void)iter;
	memset(out, 0x5a, (size_t)keylen);
	return 1;
}

static int nettray_mock_ioctl(int fd, unsigned long req, void *arg)
{
	(void)fd; (void)req; (void)arg;
	errno = EIO;
	return -1;
}

#define ifmediareq              fuzz_ifmediareq
#define ieee80211req_scan_result fuzz_ieee80211req_scan_result
#define ieee80211_scan_req      fuzz_ieee80211_scan_req
#define ieee80211_devcaps_req   fuzz_ieee80211_devcaps_req
#define IEEE80211_DEVCAPS_SIZE  FUZZ_DEVCAPS_SIZE
#define ieee80211req            fuzz_ieee80211req
#define ioctl                   nettray_mock_ioctl
#ifndef SIOCGIFMEDIA
#define SIOCGIFMEDIA            0xc0006938UL
#endif

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wsign-compare"
#endif
#include "network-freebsd.h"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

#undef ifmediareq
#undef ieee80211req_scan_result
#undef ieee80211_scan_req
#undef ieee80211_devcaps_req
#undef IEEE80211_DEVCAPS_SIZE
#undef ieee80211req
#undef ioctl

/* =========================================================================
 * Part C: X11 mocks shared by tray and prompt + qubes-network-tray.c
 * ========================================================================= */
struct _XDisplay { int dummy; };
static struct _XDisplay mock_x_dpy;
static int mock_x_win_seq;

/* Event queue for qubes-network-prompt.c */
#define PROMPT_MAX_EV 64
static XEvent mock_ev_q[PROMPT_MAX_EV];
static int mock_ev_pos;
static int mock_ev_cnt;
static Atom mock_close_atom = 777UL;

static uint8_t mock_stdout_buf[256];
static size_t mock_stdout_len;
static uid_t mock_uid = 1000;
static uid_t mock_euid = 1000;

Display *XOpenDisplay(const char *s) { (void)s; return &mock_x_dpy; }
int XCloseDisplay(Display *d) { (void)d; return 0; }
int DefaultScreen(Display *d) { (void)d; return 0; }
Window DefaultRootWindow(Display *d) { (void)d; return 1UL; }
GC DefaultGC(Display *d, int s) { (void)d; (void)s; return (GC)(uintptr_t)1; }
unsigned long BlackPixel(Display *d, int s) { (void)d; (void)s; return 0; }
unsigned long WhitePixel(Display *d, int s) { (void)d; (void)s; return 1; }
XErrorHandler XSetErrorHandler(XErrorHandler h) { return h; }
Atom XInternAtom(Display *d, const char *name, Bool o)
{
	(void)d; (void)o;
	if (name && strcmp(name, "WM_DELETE_WINDOW") == 0)
		return mock_close_atom;
	return 778UL;
}
Window XCreateSimpleWindow(Display *d, Window p, int x, int y,
    unsigned w, unsigned h, unsigned bw, unsigned long b, unsigned long bg)
{
	(void)d; (void)p; (void)x; (void)y; (void)w; (void)h; (void)bw; (void)b; (void)bg;
	return (Window)(++mock_x_win_seq + 10);
}
int XDestroyWindow(Display *d, Window w) { (void)d; (void)w; return 0; }
int XMapRaised(Display *d, Window w) { (void)d; (void)w; return 0; }
int XClearWindow(Display *d, Window w) { (void)d; (void)w; return 0; }
int XSelectInput(Display *d, Window w, long m) { (void)d; (void)w; (void)m; return 0; }
int XStoreName(Display *d, Window w, const char *s) { (void)d; (void)w; (void)s; return 0; }
Status XSetWMProtocols(Display *d, Window w, Atom *p, int n) { (void)d; (void)w; (void)p; (void)n; return 1; }
int XSetWMHints(Display *d, Window w, XWMHints *h) { (void)d; (void)w; (void)h; return 0; }
int XSetClassHint(Display *d, Window w, XClassHint *h) { (void)d; (void)w; (void)h; return 0; }
int XSetInputFocus(Display *d, Window f, int r, Time t) { (void)d; (void)f; (void)r; (void)t; return 0; }
int XSetForeground(Display *d, GC g, unsigned long fg) { (void)d; (void)g; (void)fg; return 0; }
int XDrawRectangle(Display *d, Drawable dr, GC g, int x, int y, unsigned w, unsigned h)
{
	(void)d; (void)dr; (void)g; (void)x; (void)y; (void)w; (void)h;
	return 0;
}
int XDrawString(Display *d, Drawable dr, GC g, int x, int y, const char *s, int len)
{
	(void)d; (void)dr; (void)g; (void)x; (void)y;
	/* Touch every byte up to len so ASan catches any out-of-bounds read. */
	volatile unsigned char acc = 0;
	for (int i = 0; i < len; i++)
		acc ^= (unsigned char)s[i];
	(void)acc;
	return 0;
}
int XNextEvent(Display *d, XEvent *e)
{
	(void)d;
	if (mock_ev_pos < mock_ev_cnt) {
		*e = mock_ev_q[mock_ev_pos++];
		return 0;
	}
	/* Terminate event loop cleanly when queue is exhausted. */
	memset(e, 0, sizeof(*e));
	e->type = ClientMessage;
	e->xclient.data.l[0] = (long)mock_close_atom;
	return 0;
}
int XLookupString(XKeyEvent *ev, char *buf, int bytes, KeySym *sym, void *status)
{
	(void)status;
	*sym = ev->mock_sym;
	if (ev->mock_len > 0 && bytes > 0) {
		buf[0] = ev->mock_ch;
		return ev->mock_len;
	}
	return 0;
}
KeySym XLookupKeysym(XKeyEvent *ev, int idx)
{
	(void)idx;
	return ev->mock_sym;
}

/* Mock tray state & extracted tray logic from common/gui-agent-bsd/0004 */
enum tray_state { T_DOWN, T_UNKNOWN, T_OFFLINE, T_WAITING, T_READY };
enum tray_mark { T_SLASH, T_BAR, T_CROSS, T_RING, T_DOT };

struct tray_card {
	char name[IFNAMSIZ];
	int wifi, v4, v6;
	enum tray_state state;
	Window icon, detail;
	int seen, page, confirm;
	char ip4[INET_ADDRSTRLEN], ip6[INET6_ADDRSTRLEN], message[90];
	struct result list;
	struct tray_card *next;
};

static struct tray_card *tray_cards;
static struct tray_card *tray_busy;
static int tray_connected = 1, tray_waiting;
static pid_t tray_prompt;
static struct request tray_request;
static int tray_signin_called;

static enum tray_mark
tray_mark_of(enum tray_state s)
{
	switch (s) {
	case T_DOWN: return T_SLASH;
	case T_UNKNOWN: return T_BAR;
	case T_OFFLINE: return T_CROSS;
	case T_WAITING: return T_RING;
	case T_READY: return T_DOT;
	}
	abort();
}

static const char *
tray_label(const struct tray_card *c)
{
	if (tray_busy == c && tray_waiting && tray_request.op == JOIN)
		return "Authenticating...";
	switch (c->state) {
	case T_DOWN: return "Interface disabled";
	case T_UNKNOWN: return "Link status unknown";
	case T_OFFLINE: return c->wifi ? "Not associated" : "No carrier";
	case T_WAITING: return "Link up, waiting for address";
	case T_READY: return "Link up, address configured";
	}
	abort();
}

static void
tray_panel(struct tray_card *c)
{
	char line[110];
	snprintf(line, sizeof(line), "%s (%s) - %s",
	    c->wifi ? "Wi-Fi" : "Ethernet", c->name, tray_label(c));
	XDrawString(&mock_x_dpy, c->detail, NULL, 12, 21, line, (int)strlen(line));
	if (!c->wifi)
		return;
	for (int i = 0; i < 8 && c->page + i < c->list.count; i++) {
		struct network *n = &c->list.nets[c->page + i];
		snprintf(line, sizeof(line), "%-32s   %s", n->ssid,
		    n->locked ? "Sign in..." : "Open network");
		XDrawString(&mock_x_dpy, c->detail, NULL, 12, 132 + 28 * i, line, (int)strlen(line));
	}
}

static void
tray_finish(const char *message)
{
	if (tray_busy) {
		strlcpy(tray_busy->message, message, sizeof(tray_busy->message));
		tray_busy = NULL;
	}
	explicit_bzero(&tray_request, sizeof(tray_request));
	for (struct tray_card *c = tray_cards; c; c = c->next)
		if (c->detail) tray_panel(c);
}

static void
tray_submit(void)
{
	tray_waiting = transfer(STDIN_FILENO, &tray_request, sizeof(tray_request), 1) == 0;
	explicit_bzero(tray_request.pass, sizeof(tray_request.pass));
	if (!tray_waiting) {
		tray_connected = 0;
		tray_finish("Controller unavailable");
	} else if (tray_busy && tray_busy->detail)
		tray_panel(tray_busy);
}

/* Faithfully extracted reply() from 0004 lines 526-549 */
static void
tray_reply(void)
{
	struct result r;
	tray_waiting = 0;
	if (transfer(STDIN_FILENO, &r, sizeof(r), 0) || r.count < 0 || r.count > NETWORKS) {
		tray_connected = 0;
		tray_finish("Controller unavailable");
	}
	else if (r.ok == AUTH_TIMEOUT)
		tray_finish("Could not join: wrong passphrase or no answer. Retry.");
	else if (!r.ok)
		tray_finish("Request failed. Check the adapter and try again.");
	else if (tray_request.op == DISCOVER) {
		if (tray_busy) {
			tray_busy->list = r;
			tray_busy->page = 0;
		}
		tray_finish(r.count ? "Select a network" : "No visible networks. Try scanning again.");
	} else
		tray_finish(tray_request.op == DISCONNECT ? "Disconnect requested" :
		    tray_request.op == JOIN ? "Joined. Check the address above." :
		    "Connection requested. Check link status above.");
}

/* Faithfully extracted answer_ready() passphrase check from 0004 lines 616-650 */
static void
tray_answer_ready_buf(const uint8_t *raw, size_t raw_len, int exit_ok)
{
	char buf[65] = {0};
	size_t n = raw_len < sizeof(buf) ? raw_len : sizeof(buf);
	if (n > 0)
		memcpy(buf, raw, n);
	tray_prompt = 0;
	if (!tray_busy || !exit_ok) {
		explicit_bzero(buf, sizeof(buf));
		tray_finish("Sign-in cancelled or unavailable");
		return;
	}
	if (n > 0 && buf[n - 1] == '\n') n--;
	if (n < 8 || n > 63 || memchr(buf, 0, n) || memchr(buf, '\n', n) || memchr(buf, '\r', n)) {
		explicit_bzero(buf, sizeof(buf));
		tray_finish("A protected network requires 8 to 63 characters");
		return;
	}
	memcpy(tray_request.pass, buf, n);
	explicit_bzero(buf, sizeof(buf));
	tray_submit();
}

static void
tray_dismiss(struct tray_card *c)
{
	if (tray_busy == c && tray_prompt)
		tray_busy = NULL;
	c->detail = None;
	c->confirm = -1;
}

/* Faithfully extracted activate() from 0004 lines 664-715 */
static void
tray_activate(struct tray_card *c, int x, int y)
{
	if (y >= 74 && y <= 98 && x >= 304 && x <= 400) {
		tray_dismiss(c);
		return;
	}
	if (tray_busy || tray_waiting || tray_prompt || !tray_connected)
		return;
	int index = -1;
	enum operation op;
	if (y >= 74 && y <= 98 && x >= 12 && x <= 170)
		op = c->wifi ? DISCOVER : AUTO;
	else if (y >= 74 && y <= 98 && x >= 182 && x <= 292)
		op = DISCONNECT;
	else if (c->wifi && x >= 12 && x <= 400 && y >= 132 && y < 356 &&
	    (y - 132) % 28 <= 24 && c->page + (y - 132) / 28 < c->list.count) {
		index = c->page + (y - 132) / 28;
		if (!c->list.nets[index].locked) {
			c->confirm = index;
			snprintf(c->message, sizeof(c->message), "Unencrypted: %s", c->list.nets[index].ssid);
			tray_panel(c);
			return;
		}
		op = JOIN;
	} else if (c->wifi && y >= 360 && y <= 384) {
		if (x >= 214 && x <= 400 && c->confirm >= 0) {
			index = c->confirm;
			op = JOIN;
		} else {
			if (x >= 12 && x <= 102 && c->page) c->page -= 8;
			if (x >= 110 && x <= 200 && c->page + 8 < c->list.count) c->page += 8;
			c->confirm = -1;
			tray_panel(c);
			return;
		}
	} else return;
	c->confirm = -1;
	tray_busy = c;
	if (op == DISCOVER) c->list.count = 0;
	tray_request.op = op;
	strlcpy(tray_request.name, c->name, sizeof(tray_request.name));
	if (index >= 0) {
		struct network *n = &c->list.nets[index];
		strlcpy(tray_request.ssid, n->ssid, sizeof(tray_request.ssid));
		if (n->locked) {
			tray_signin_called++;
			tray_prompt = 42;
			return;
		}
	}
	tray_submit();
}

/* =========================================================================
 * Part D: Include REAL freebsd-src-snapshot/build/gui/qubes-network-prompt.c
 * ========================================================================= */
static uid_t prompt_mock_getuid(void) { return mock_uid; }
static uid_t prompt_mock_geteuid(void) { return mock_euid; }
static ssize_t prompt_mock_write(int fd, const void *buf, size_t n)
{
	(void)fd;
	if (n <= sizeof(mock_stdout_buf)) {
		memcpy(mock_stdout_buf, buf, n);
		mock_stdout_len = n;
	}
	return (ssize_t)n;
}

#define main    prompt_real_main
#define getuid  prompt_mock_getuid
#define geteuid prompt_mock_geteuid
#define write   prompt_mock_write
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wsign-compare"
#pragma clang diagnostic ignored "-Wunused-parameter"
#endif
#include "qubes-network-prompt.c"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif
#undef main
#undef getuid
#undef geteuid
#undef write

/* ---- Fuzzer entry point ---- */
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t mode = fuzz_u8(&c) & 3;

	mock_ipc_fail = 0;
	mock_ipc_tx_len = 0;

	if (mode == 0) {
		/* Part A: allowed() and OpenBSD add_network() */
		struct request q;
		memset(&q, 0, sizeof(q));
		uint8_t fl = fuzz_u8(&c);
		int type = (fl & 1) ? IFM_IEEE80211 : IFM_ETHER;

		if (fl & 2) {
			static const char *names[] = {
				"em0", "iwm0", "iwx0", "wlan0", "xnf0", "xnb0",
				"xn0", "bridge0", "vlan1", "lo0", "-a", "em0;x", "em"
			};
			strlcpy(q.name, names[fuzz_u8(&c) % (sizeof(names) / sizeof(names[0]))],
			    sizeof(q.name));
		} else {
			fuzz_bytes(&c, (uint8_t *)q.name, sizeof(q.name));
		}
		q.op = (enum operation)(fuzz_u8(&c) % 6);
		size_t sn = fuzz_bytes(&c, (uint8_t *)q.ssid, sizeof(q.ssid) - 1);
		q.ssid[sn] = '\0';
		size_t pn = fuzz_bytes(&c, (uint8_t *)q.pass, sizeof(q.pass) - 1);
		q.pass[pn] = '\0';

#ifdef FUZZ_CHECK_CLEAN_PATH
		/* Keep SSID/pass printable on clean-path */
		for (size_t i = 0; i < sn; i++)
			if ((unsigned char)q.ssid[i] < 32 || (unsigned char)q.ssid[i] > 126)
				q.ssid[i] = 'a';
		for (size_t i = 0; i < pn; i++)
			if ((unsigned char)q.pass[i] < 32 || (unsigned char)q.pass[i] > 126)
				q.pass[i] = 'b';
#endif
		int ok = allowed(&q, type);
		if (ok) {
			/* Virtual interfaces must NEVER be allowed */
			if (strncmp(q.name, "xnf", 3) == 0 ||
			    strncmp(q.name, "xnb", 3) == 0 ||
			    strncmp(q.name, "xn", 2) == 0 ||
			    strncmp(q.name, "bridge", 6) == 0)
				FUZZ_BUG("netctrl_virtual_iface_allowed",
				    "allowed() accepted virtual interface '%s'", q.name);
			/* Ethernet must never allow JOIN or DISCOVER */
			if (type == IFM_ETHER && (q.op == JOIN || q.op == DISCOVER))
				FUZZ_BUG("netctrl_ether_wifi_op_allowed",
				    "allowed() accepted Wi-Fi op %d on Ethernet", (int)q.op);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (q.op == JOIN) {
				for (size_t i = 0; q.ssid[i]; i++) {
					unsigned char ch = (unsigned char)q.ssid[i];
					if (ch < 32 || ch > 126)
						FUZZ_BUG("netctrl_allowed_ctrl_char_ssid",
						    "allowed() accepted non-printable byte 0x%02x in SSID",
						    ch);
				}
			}
#endif
		}

		/* Exercise OpenBSD add_network() */
		struct result r;
		memset(&r, 0, sizeof(r));
		uint8_t ncount = fuzz_u8(&c) % 60;
		for (uint8_t i = 0; i < ncount && c.n > 0; i++) {
			struct fuzz_ieee80211_nodereq nr;
			memset(&nr, 0, sizeof(nr));
			nr.nr_nwid_len = fuzz_u8(&c);
			nr.nr_capinfo = fuzz_u16(&c);
			fuzz_bytes(&c, nr.nr_nwid, sizeof(nr.nr_nwid));
			obsd_add_network(&r, &nr);
		}
		if (r.count < 0 || r.count > NETWORKS)
			FUZZ_BUG("netctrl_add_network_oob", "r.count=%d", r.count);
		for (int i = 0; i < r.count; i++) {
			size_t sl = strnlen(r.nets[i].ssid, sizeof(r.nets[i].ssid));
			if (sl < 1 || sl > 32)
				FUZZ_BUG("netctrl_bad_ssid_len", "stored ssid len=%zu", sl);
		}
	} else if (mode == 1) {
		/* Part B: FreeBSD network-freebsd.h (parse_nodes, wpa_line, auth_step, hex) */
		struct result r;
		memset(&r, 0, sizeof(r));
		size_t blen = c.n > 1024 ? 1024 : c.n;
		uint8_t *buf = malloc(blen ? blen : 1);
		if (!buf)
			return 0;
		fuzz_bytes(&c, buf, blen);
		parse_nodes(&r, buf, blen);
		free(buf);

		if (r.count < 0 || r.count > NETWORKS)
			FUZZ_BUG("netfbsd_parse_nodes_oob", "r.count=%d", r.count);
		for (int i = 0; i < r.count; i++) {
			size_t sl = strnlen(r.nets[i].ssid, sizeof(r.nets[i].ssid));
			if (sl < 1 || sl > 32)
				FUZZ_BUG("netfbsd_bad_ssid_len", "stored ssid len=%zu", sl);
			for (size_t j = 0; j < sl; j++) {
				unsigned char ch = (unsigned char)r.nets[i].ssid[j];
				if (ch < 32 || ch > 126)
					FUZZ_BUG("netfbsd_nonprintable_ssid",
					    "parse_nodes stored non-printable 0x%02x", ch);
			}
		}

		/* Exercise wpa_line + auth_step */
		struct authwatch aw = { 0, 0 };
		static const char *wpa_lines[] = {
			"wpa_state=SCANNING\n",
			"wpa_state=4WAY_HANDSHAKE\n",
			"wpa_state=GROUP_HANDSHAKE\n",
			"wpa_state=DISCONNECTED\n",
			"wpa_state=COMPLETED\n",
			"wpa_state=UNKNOWN_STATE\n",
			"ssid=ignored\n",
		};
		for (size_t i = 0; i < size && i < 16; i++) {
			enum wpa st = wpa_line(wpa_lines[data[i] % 7]);
			int ar = auth_step(&aw, st);
			if (st == WPA_COMPLETED && ar != AUTH_DONE)
				FUZZ_BUG("netfbsd_auth_step_missed_done",
				    "WPA_COMPLETED did not return AUTH_DONE");
		}
		/* Also test raw fuzzed line to wpa_line */
		char raw_line[64];
		size_t rn = size < 63 ? size : 63;
		memcpy(raw_line, data, rn);
		raw_line[rn] = '\0';
		(void)wpa_line(raw_line);

		/* Exercise hex() and scan_flags() */
		char hx[65] = { 0 };
		size_t hn = size < 32 ? size : 32;
		hex(hx, data, hn);
		if (strlen(hx) != hn * 2)
			FUZZ_BUG("netfbsd_hex_len_mismatch", "hex len %zu != %zu",
			    strlen(hx), hn * 2);
		(void)scan_flags(size & 1, (size >> 1) & 1);
	} else if (mode == 2) {
		/* Part C: qubes-network-tray.c (reply, answer_ready, activate, panel) */
		struct tray_card card;
		memset(&card, 0, sizeof(card));
		strlcpy(card.name, "iwx0", sizeof(card.name));
		card.wifi = 1;
		card.detail = 100UL;
		card.icon = 101UL;
		card.confirm = -1;
		card.state = (enum tray_state)(fuzz_u8(&c) % 5);
		(void)tray_mark_of(card.state);

		tray_cards = &card;
		tray_busy = &card;
		tray_connected = 1;
		tray_waiting = 1;
		tray_prompt = 0;
		tray_signin_called = 0;
		memset(&tray_request, 0, sizeof(tray_request));
		tray_request.op = DISCOVER;

		/* Fuzz reply() with IPC struct result */
		struct result r_in;
		memset(&r_in, 0, sizeof(r_in));
		r_in.ok = 1;
		r_in.count = 1 + (int)(fuzz_u8(&c) % 10);
		for (int i = 0; i < r_in.count; i++) {
			fuzz_bytes(&c, (uint8_t *)r_in.nets[i].ssid, sizeof(r_in.nets[i].ssid));
			r_in.nets[i].locked = fuzz_u8(&c) & 1;
			r_in.nets[i].ssid[32] = '\0';
		}
		mock_ipc_rx_ptr = (const uint8_t *)&r_in;
		mock_ipc_rx_len = sizeof(r_in);
		tray_reply();

#ifndef FUZZ_CHECK_CLEAN_PATH
		for (int i = 0; i < card.list.count; i++) {
			if (!memchr(card.list.nets[i].ssid, 0, sizeof(card.list.nets[i].ssid)))
				FUZZ_BUG("nettray_reply_unterminated_ssid",
				    "reply() accepted non-NUL-terminated SSID at index %d", i);
		}
#endif
		/* Fuzz activate() clicks */
		for (int step = 0; step < 6 && c.n >= 2; step++) {
			int x = (int)fuzz_u16(&c) % 420;
			int y = (int)fuzz_u16(&c) % 400;
			tray_activate(&card, x, y);
		}

		/* Fuzz answer_ready() passphrase checks */
		uint8_t pbuf[65];
		size_t plen = fuzz_bytes(&c, pbuf, sizeof(pbuf));
#ifdef FUZZ_CHECK_CLEAN_PATH
		for (size_t i = 0; i < plen; i++)
			if (pbuf[i] == '\r')
				pbuf[i] = 'x';
#endif
		tray_busy = &card;
		tray_prompt = 42;
		tray_connected = 1;
		tray_waiting = 0;
		memset(&tray_request, 0, sizeof(tray_request));
		tray_request.op = JOIN;
		mock_ipc_tx_len = 0;
		tray_answer_ready_buf(pbuf, plen, 1);

		if (mock_ipc_tx_len == sizeof(struct request)) {
			struct request sent;
			memcpy(&sent, mock_ipc_tx_buf, sizeof(sent));
			size_t sl = strnlen(sent.pass, sizeof(sent.pass));
			if (sl < 8 || sl > 63)
				FUZZ_BUG("nettray_answer_bad_pass_len",
				    "answer_ready submitted pass len %zu", sl);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (memchr(sent.pass, '\r', sl) != NULL)
				FUZZ_BUG("nettray_answer_cr_accepted",
				    "answer_ready accepted carriage return in passphrase");
#endif
		}
		tray_cards = NULL;
		tray_busy = NULL;
	} else {
		/* Part D: real qubes-network-prompt.c */
		uint8_t fl = fuzz_u8(&c);
		mock_uid = (fl & 1) ? 0 : 1000;
		mock_euid = (fl & 2) ? 0 : 1000;
		mock_ev_pos = 0;
		mock_ev_cnt = 0;
		mock_stdout_len = 0;
		mock_x_win_seq = 0;

		uint8_t nev = fuzz_u8(&c) % (PROMPT_MAX_EV - 1);
		for (uint8_t i = 0; i < nev && c.n > 0; i++) {
			XEvent ev;
			memset(&ev, 0, sizeof(ev));
			uint8_t et = fuzz_u8(&c) % 5;
			if (et == 0) {
				ev.type = KeyPress;
				uint8_t ks = fuzz_u8(&c);
				if (ks < 16) {
					ev.xkey.mock_sym = XK_Return;
				} else if (ks < 24) {
					ev.xkey.mock_sym = XK_BackSpace;
				} else if (ks < 28) {
					ev.xkey.mock_sym = XK_Escape;
				} else {
					ev.xkey.mock_sym = (KeySym)ks;
					ev.xkey.mock_ch = (char)ks;
					ev.xkey.mock_len = 1;
				}
			} else if (et == 1) {
				ev.type = ButtonPress;
				ev.xbutton.x = (int)(fuzz_u16(&c) % 440);
				ev.xbutton.y = (int)(fuzz_u16(&c) % 140);
			} else if (et == 2) {
				ev.type = MapNotify;
			} else if (et == 3) {
				ev.type = Expose;
			} else {
				ev.type = ClientMessage;
				ev.xclient.data.l[0] = (long)mock_close_atom;
			}
			mock_ev_q[mock_ev_cnt++] = ev;
		}

		char p0[] = "qubes-network-prompt";
		char p1[] = "qubesWifi00000001";
		char *argv[3] = { p0, p1, NULL };
		int rc = prompt_real_main(2, argv);

		if ((mock_uid == 0 || mock_euid == 0) && (rc == 0 || mock_stdout_len > 0))
			FUZZ_BUG("netprompt_ran_as_root",
			    "qubes-network-prompt did not refuse uid=0");
		if (rc == 0) {
			if (mock_stdout_len < 8 || mock_stdout_len > 63)
				FUZZ_BUG("netprompt_bad_output_len",
				    "prompt emitted %zu bytes with rc=0", mock_stdout_len);
			for (size_t i = 0; i < mock_stdout_len; i++) {
				if (mock_stdout_buf[i] < 32 || mock_stdout_buf[i] > 126)
					FUZZ_BUG("netprompt_nonprintable_output",
					    "prompt emitted byte 0x%02x", mock_stdout_buf[i]);
			}
		} else if (mock_stdout_len > 0) {
			FUZZ_BUG("netprompt_cancelled_emitted_bytes",
			    "prompt emitted %zu bytes despite rc=%d", mock_stdout_len, rc);
		}
	}

	return 0;
}
