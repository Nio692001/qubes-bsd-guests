/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 10: OpenBSD ARP helpers, Wi-Fi key loader, FreeBSD meminfo-writer,
 * and OpenBSD gui-fatal-stderr fuzzer.
 *
 * Compiles ALL FIVE real source files unmodified against portable host mocks:
 *  - openbsd/agent/qubes-vm-agent/src/net/qubes-gw-arp.c
 *  - openbsd/agent/qubes-vm-agent/src/net/xnb-proxyarp.c
 *  - openbsd/agent/qubes-vm-agent/src/wifi/qubes-wifi-key.c
 *  - freebsd-src-snapshot/guest/meminfo/meminfo-writer.c
 *  - openbsd/user-qrexec/gui-fatal-stderr.c
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <net/if.h>
#include <netinet/in.h>
#include <paths.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <syslog.h>
#include <unistd.h>

#include "fuzz_util.h"

/* Include our portable OpenBSD/FreeBSD mocks */
#include <gui-fatal.h>
#include <ifaddrs.h>
#include <kvm.h>
#include <net/if_dl.h>
#include <net/if_types.h>
#include <net/route.h>
#include <net80211/ieee80211.h>
#include <net80211/ieee80211_ioctl.h>
#include <netinet/if_ether.h>
#include <sys/sysctl.h>
#include <util.h>
#include <xenstore.h>

/* =========================================================================
 * Shared mock state & syscall interceptors
 * ========================================================================= */
static jmp_buf na_jmp;
static int na_exit_code;
static int na_exited;

/* Sub-target 0/1: ARP / routing socket mocks */
static unsigned int mock_ifindex;
static struct fuzz_ether_addr mock_ea;
static int mock_rt_writes;
static uint8_t mock_rt_buf[1024];
static size_t mock_rt_len;
static int mock_rt_fail_first_eexist;
static int mock_sockets_open;

static struct fuzz_ifaddrs mock_ifa_node;
static uint8_t mock_ifsdl_storage[512]; /* oversized backing for fuzzed sdl_alen */
static char mock_ifa_name[32];

/* Sub-target 2: qubes-wifi-key mocks */
static const uint8_t *mock_stdin_ptr;
static size_t mock_stdin_pos;
static size_t mock_stdin_len;
static int mock_wifi_ioctl_fail_at;
static int mock_wifi_ioctl_calls;

/* Sub-target 3: meminfo-writer mocks */
struct fuzz_kvm { int dummy; };
static struct fuzz_kvm mock_kvm_obj;
static struct xs_handle mock_xs_obj;
static int mock_sysctl_fail;
static u_long mock_balloon_cur;
static u_long mock_v_free;
static u_long mock_v_inact;
static u_long mock_v_pages;
static u_long mock_arc_size;
static u_long mock_arc_min;
static int mock_swap_used;
static int mock_xs_writes;
static char mock_xs_last_val[64];
static int mock_usleep_calls;
static useconds_t mock_last_usleep;

/* Sub-target 4: gui-fatal-stderr mocks */
static int mock_stderr_calls;
static int mock_syslog_calls;
static char mock_last_stderr[1280];
static char mock_last_syslog[1280];

static _Noreturn void na_mock_exit(int code)
{
	na_exit_code = code;
	na_exited = 1;
	longjmp(na_jmp, 1);
}

static _Noreturn void na_mock_err(int eval, const char *fmt, ...)
{
	(void)fmt;
	na_mock_exit(eval);
}

static _Noreturn void na_mock_errx(int eval, const char *fmt, ...)
{
	(void)fmt;
	na_mock_exit(eval);
}

static int na_quiet_printf(const char *fmt, ...)
{
	(void)fmt;
	return 0;
}

static int na_mock_fprintf(FILE *stream, const char *fmt, ...)
{
	(void)stream;
	va_list ap;
	va_start(ap, fmt);
	int r = vsnprintf(mock_last_stderr, sizeof(mock_last_stderr), fmt, ap);
	va_end(ap);
	mock_stderr_calls++;
	errno = EACCES; /* clobber errno inside fprintf to test saved_errno! */
	return r;
}

static void na_mock_openlog(const char *ident, int opt, int fac)
{
	(void)ident; (void)opt; (void)fac;
}

static void na_mock_syslog(int prio, const char *fmt, ...)
{
	(void)prio;
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(mock_last_syslog, sizeof(mock_last_syslog), fmt, ap);
	va_end(ap);
	mock_syslog_calls++;
}

int fuzz_getrtable(void) { return 0; }

static unsigned int na_mock_if_nametoindex(const char *ifname)
{
	(void)ifname;
	return mock_ifindex;
}

struct fuzz_ether_addr *fuzz_ether_aton(const char *s)
{
	unsigned int b[6];
	char extra;
	if (!s || sscanf(s, "%x:%x:%x:%x:%x:%x%c",
	    &b[0], &b[1], &b[2], &b[3], &b[4], &b[5], &extra) != 6)
		return NULL;
	for (int i = 0; i < 6; i++) {
		if (b[i] > 0xffU)
			return NULL;
		mock_ea.ether_addr_octet[i] = (uint8_t)b[i];
	}
	return &mock_ea;
}

int fuzz_getifaddrs(struct fuzz_ifaddrs **ifap)
{
	*ifap = &mock_ifa_node;
	return 0;
}

void fuzz_freeifaddrs(struct fuzz_ifaddrs *ifa)
{
	(void)ifa;
}

static int na_mock_socket(int domain, int type, int proto)
{
	(void)domain; (void)type; (void)proto;
	mock_sockets_open++;
	return 42;
}

static int na_mock_close(int fd)
{
	if (fd == 42 && mock_sockets_open > 0)
		mock_sockets_open--;
	return 0;
}

static ssize_t na_mock_write(int fd, const void *buf, size_t n)
{
	(void)fd;
	mock_rt_writes++;
	if (mock_rt_fail_first_eexist && mock_rt_writes == 1) {
		errno = EEXIST;
		return -1;
	}
	size_t cp = n < sizeof(mock_rt_buf) ? n : sizeof(mock_rt_buf);
	memcpy(mock_rt_buf, buf, cp);
	mock_rt_len = n;
	return (ssize_t)n;
}

static int na_mock_getchar(void)
{
	if (mock_stdin_pos >= mock_stdin_len)
		return EOF;
	return (int)mock_stdin_ptr[mock_stdin_pos++];
}

int fuzz_pkcs5_pbkdf2(const char *pass, size_t pass_len, const uint8_t *salt,
    size_t salt_len, uint8_t *key, size_t key_len, unsigned int rounds)
{
	(void)pass; (void)pass_len; (void)salt; (void)salt_len; (void)rounds;
	memset(key, 0xaa, key_len);
	return 0;
}

static int na_mock_ioctl(int fd, unsigned long req, ...)
{
	(void)fd; (void)req;
	mock_wifi_ioctl_calls++;
	if (mock_wifi_ioctl_fail_at >= 0 &&
	    mock_wifi_ioctl_calls - 1 == mock_wifi_ioctl_fail_at) {
		errno = EIO;
		return -1;
	}
	return 0;
}

int fuzz_sysctlbyname(const char *name, void *oldp, size_t *oldlenp,
    const void *newp, size_t newlen)
{
	(void)newp; (void)newlen;
	if (mock_sysctl_fail)
		return -1;
	if (!oldp || !oldlenp || *oldlenp < sizeof(u_long))
		return -1;
	u_long val = 0;
	if (strcmp(name, "dev.xen.balloon.current") == 0) val = mock_balloon_cur;
	else if (strcmp(name, "vm.stats.vm.v_free_count") == 0) val = mock_v_free;
	else if (strcmp(name, "vm.stats.vm.v_inactive_count") == 0) val = mock_v_inact;
	else if (strcmp(name, "vm.stats.vm.v_page_count") == 0) val = mock_v_pages;
	else if (strcmp(name, "kstat.zfs.misc.arcstats.size") == 0) val = mock_arc_size;
	else if (strcmp(name, "kstat.zfs.misc.arcstats.c_min") == 0) val = mock_arc_min;
	else return -1;
	memcpy(oldp, &val, sizeof(u_long));
	*oldlenp = sizeof(u_long);
	return 0;
}

kvm_t *fuzz_kvm_openfiles(const char *e, const char *c, const char *s, int f, char *eb)
{
	(void)e; (void)c; (void)s; (void)f; (void)eb;
	return &mock_kvm_obj;
}

int fuzz_kvm_getswapinfo(kvm_t *kd, struct kvm_swap *ary, int max, int f)
{
	(void)kd; (void)f;
	if (max < 1)
		return -1;
	memset(&ary[0], 0, sizeof(ary[0]));
	ary[0].ksw_used = mock_swap_used;
	return 1;
}

struct xs_handle *fuzz_xs_open(unsigned long flags)
{
	(void)flags;
	return &mock_xs_obj;
}

bool fuzz_xs_write(struct xs_handle *h, xs_transaction_t t, const char *path,
    const void *data, unsigned int len)
{
	(void)h; (void)t; (void)path;
	mock_xs_writes++;
	size_t cp = len < sizeof(mock_xs_last_val) - 1 ? len : sizeof(mock_xs_last_val) - 1;
	memcpy(mock_xs_last_val, data, cp);
	mock_xs_last_val[cp] = '\0';
	return true;
}

void fuzz_xs_close(struct xs_handle *h) { (void)h; }

static int na_mock_usleep(useconds_t usec)
{
	mock_last_usleep = usec;
	mock_usleep_calls++;
	if (mock_usleep_calls >= 2)
		na_mock_exit(0);
	return 0;
}

/* =========================================================================
 * Include ALL FIVE real C files unmodified
 * ========================================================================= */
#define exit           na_mock_exit
#define err            na_mock_err
#define errx           na_mock_errx
#define printf         na_quiet_printf
#define fprintf        na_mock_fprintf
#define openlog        na_mock_openlog
#define syslog         na_mock_syslog
#define if_nametoindex na_mock_if_nametoindex
#define socket         na_mock_socket
#define close          na_mock_close
#define write          na_mock_write
#undef getchar
#define getchar        na_mock_getchar
#define ioctl          na_mock_ioctl
#define usleep         na_mock_usleep

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wsign-compare"
#pragma clang diagnostic ignored "-Wunused-parameter"
#endif

#define main gwarp_real_main
#include "qubes-gw-arp.c"
#undef main

#define main proxyarp_real_main
#include "xnb-proxyarp.c"
#undef main

#define main wifikey_real_main
#include "qubes-wifi-key.c"
#undef main

#define main meminfo_real_main
#include "meminfo-writer.c"
#undef main

#include "gui-fatal-stderr.c"

#if defined(__clang__)
#pragma clang diagnostic pop
#endif

#undef exit
#undef err
#undef errx
#undef printf
#undef fprintf
#undef openlog
#undef syslog
#undef if_nametoindex
#undef socket
#undef close
#undef write
#undef getchar
#undef ioctl
#undef usleep

/* Helper for qfile_gui_fatal va_list forwarding */
static void call_qfile_gui_fatal(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	qfile_gui_fatal(fmt, ap);
	va_end(ap);
}

/* ---- Fuzzer entry point ---- */
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t mode = fuzz_u8(&c) % 5;

	na_exited = 0;
	na_exit_code = 0;

	if (mode == 0) {
		/* Sub-target 0: qubes-gw-arp.c */
		uint8_t fl = fuzz_u8(&c);
		uint32_t idx = fuzz_u32(&c);
#ifdef FUZZ_CHECK_CLEAN_PATH
		idx = 1 + (idx % 64);
#else
		if (fl & 1)
			idx = 0x10001U + (idx & 0xffU); /* > UINT16_MAX truncation */
		else
			idx = 1 + (idx % 64);
#endif
		mock_ifindex = idx;
		mock_rt_writes = 0;
		mock_rt_len = 0;
		mock_rt_fail_first_eexist = 0;
		mock_sockets_open = 0;

		/* Construct RFC 5737 IPv4 and symbolic MAC (no literal MACs in source) */
		char ip[32], mac[32];
		uint8_t oct = fuzz_u8(&c);
		if (fl & 2)
			snprintf(ip, sizeof(ip), "192.0.2.%u", (unsigned)(1 + (oct % 254)));
		else
			snprintf(ip, sizeof(ip), "bad.%u.ip", (unsigned)oct);

		uint8_t mb[6];
		fuzz_bytes(&c, mb, 6);
		if (fl & 4)
			snprintf(mac, sizeof(mac), "%02x:%02x:%02x:%02x:%02x:%02x",
			    mb[0], mb[1], mb[2], mb[3], mb[4], mb[5]);
		else
			snprintf(mac, sizeof(mac), "not-a-mac");

		char p0[] = "qubes-gw-arp";
		char p2[] = "xnf0";
		char *argv[5] = { p0, ip, p2, mac, NULL };

		int rc = 0;
		if (setjmp(na_jmp) == 0)
			rc = gwarp_real_main(4, argv);
		else
			rc = na_exit_code;

		if (rc == 0) {
			if (mock_rt_writes != 1 || mock_rt_len > sizeof(struct rt_msghdr) + 512)
				FUZZ_BUG("gwarp_bad_rtmsg_write",
				    "writes=%d len=%zu", mock_rt_writes, mock_rt_len);
			struct rt_msghdr hdr;
			memcpy(&hdr, mock_rt_buf, sizeof(hdr));
			if (hdr.rtm_msglen != mock_rt_len)
				FUZZ_BUG("gwarp_rtm_msglen_mismatch",
				    "rtm_msglen=%u != write len %zu",
				    hdr.rtm_msglen, mock_rt_len);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (idx > UINT16_MAX && hdr.rtm_index != idx)
				FUZZ_BUG("gwarp_ifindex_truncated",
				    "if_nametoindex=%u silently truncated to rtm_index=%u",
				    idx, hdr.rtm_index);
#endif
		}
	} else if (mode == 1) {
		/* Sub-target 1: xnb-proxyarp.c */
		uint8_t fl = fuzz_u8(&c);
		uint8_t alen = fuzz_u8(&c);
		uint8_t nlen = fuzz_u8(&c) & 7;
#ifdef FUZZ_CHECK_CLEAN_PATH
		alen = 6;
		nlen = 4;
#else
		if (fl & 1)
			alen = (uint8_t)(20 + (alen % 64)); /* > sizeof(sdl.sdl_data) -> ASan stack overflow! */
		else
			alen = 6;
#endif
		memset(mock_ifsdl_storage, 0x33, sizeof(mock_ifsdl_storage));
		struct fuzz_sockaddr_dl *ifsdl = (struct fuzz_sockaddr_dl *)mock_ifsdl_storage;
		ifsdl->sdl_len = (uint8_t)(sizeof(*ifsdl) + alen);
		ifsdl->sdl_family = AF_LINK;
		ifsdl->sdl_index = 2;
		ifsdl->sdl_type = IFT_ETHER;
		ifsdl->sdl_nlen = nlen;
		ifsdl->sdl_alen = alen;

		snprintf(mock_ifa_name, sizeof(mock_ifa_name), "xnb1");
		memset(&mock_ifa_node, 0, sizeof(mock_ifa_node));
		mock_ifa_node.ifa_name = mock_ifa_name;
		mock_ifa_node.ifa_addr = (struct sockaddr *)ifsdl;

		mock_rt_writes = 0;
		mock_rt_len = 0;
		mock_rt_fail_first_eexist = (fl & 2) != 0;
		mock_sockets_open = 0;

		char p0[] = "xnb-proxyarp";
		char p1_add[] = "add";
		char p1_del[] = "delete";
		char ip[32];
		snprintf(ip, sizeof(ip), "198.51.100.%u", (unsigned)(1 + (fuzz_u8(&c) % 254)));
		char *argv[5] = { p0, (fl & 4) ? p1_del : p1_add, ip, mock_ifa_name, NULL };

		int rc = 0;
		if (setjmp(na_jmp) == 0)
			rc = proxyarp_real_main(4, argv);
		else
			rc = na_exit_code;

		if (rc == 0 && (fl & 2) && !(fl & 4) && mock_rt_writes != 3)
			FUZZ_BUG("proxyarp_eexist_replace_wrong_writes",
			    "EEXIST replace performed %d writes (expected 3)", mock_rt_writes);
	} else if (mode == 2) {
		/* Sub-target 2: qubes-wifi-key.c */
		uint8_t fl = fuzz_u8(&c);
		uint8_t inbuf[300];
		size_t inlen = 0;
		int has_nul_or_cr = 0;

#ifdef FUZZ_CHECK_CLEAN_PATH
		uint8_t nl = (uint8_t)(1 + (fuzz_u8(&c) % 32));
		uint8_t pl = (fl & 1) ? 0 : (uint8_t)(8 + (fuzz_u8(&c) % 56));
		for (uint8_t i = 0; i < nl; i++)
			inbuf[inlen++] = (uint8_t)('a' + (fuzz_u8(&c) % 26));
		inbuf[inlen++] = '\n';
		for (uint8_t i = 0; i < pl; i++)
			inbuf[inlen++] = (uint8_t)('A' + (fuzz_u8(&c) % 26));
		inbuf[inlen++] = '\n';
#else
		if ((fl & 3) == 0) {
			/* Embedded NUL or \r in valid-length SSID/pass */
			const char *s = (fl & 4) ? "Corp\rNet\nPassWord123\n" : "CorpNet\nPass\rWord123\n";
			inlen = strlen(s);
			memcpy(inbuf, s, inlen);
			if (fl & 8)
				inbuf[3] = '\0'; /* embedded NUL in SSID */
			has_nul_or_cr = 1;
		} else {
			inlen = fuzz_bytes(&c, inbuf, sizeof(inbuf));
			/* Detect embedded NUL or \r in first two lines */
			int lines_seen = 0;
			for (size_t i = 0; i < inlen && lines_seen < 2; i++) {
				if (inbuf[i] == '\n') lines_seen++;
				else if (inbuf[i] == '\0' || inbuf[i] == '\r') has_nul_or_cr = 1;
			}
		}
#endif
		mock_stdin_ptr = inbuf;
		mock_stdin_pos = 0;
		mock_stdin_len = inlen;
		mock_wifi_ioctl_calls = 0;
		mock_wifi_ioctl_fail_at = (fl & 16) ? (int)(fl % 6) : -1;

		char p0[] = "qubes-wifi-key";
		char p1[] = "iwx0";
		char *argv[3] = { p0, p1, NULL };
		int rc = wifikey_real_main(2, argv);

		/* Always-on invariant: static name[] and pass[] MUST be wiped on every path! */
		for (size_t i = 0; i < sizeof(name); i++) {
			if (name[i] != 0)
				FUZZ_BUG("wifikey_name_not_wiped",
				    "qubes-wifi-key left non-zero byte in static name[%zu] (rc=%d)", i, rc);
		}
		for (size_t i = 0; i < sizeof(pass); i++) {
			if (pass[i] != 0)
				FUZZ_BUG("wifikey_pass_not_wiped",
				    "qubes-wifi-key left non-zero byte in static pass[%zu] (rc=%d)", i, rc);
		}
#ifndef FUZZ_CHECK_CLEAN_PATH
		if (rc == 0 && has_nul_or_cr)
			FUZZ_BUG("wifikey_nul_or_cr_accepted",
			    "qubes-wifi-key accepted embedded NUL or CR in stdin lines");
#else
		(void)has_nul_or_cr;
#endif
	} else if (mode == 3) {
		/* Sub-target 3: meminfo-writer.c */
		uint8_t fl = fuzz_u8(&c);
		mock_sysctl_fail = 0;
		mock_balloon_cur = 65536;
		mock_v_pages = 65536;
		mock_v_free = 10000;
		mock_v_inact = 5000;
		mock_arc_size = 2048 * 1024;
		mock_arc_min = 1024 * 1024;
		mock_swap_used = 0;
		mock_xs_writes = 0;
		mock_xs_last_val[0] = '\0';
		mock_usleep_calls = 0;
		mock_last_usleep = 0;

		char thr_s[48], del_s[48];
		int once_mode = (fl & 1) != 0;
		int expect_reject_arg = 0;
		int expect_nonneg_used = 0;
		int expect_narrowing = 0;

#ifdef FUZZ_CHECK_CLEAN_PATH
		snprintf(thr_s, sizeof(thr_s), "%u", (unsigned)(100 + (fuzz_u16(&c) % 4096)));
		snprintf(del_s, sizeof(del_s), "%u", (unsigned)(1000 + (fuzz_u16(&c) % 50000)));
		mock_v_free = fuzz_u16(&c) % 20000;
		mock_v_inact = fuzz_u16(&c) % 20000;
		once_mode = 1;
#else
		uint8_t pat = fuzz_u8(&c) & 3;
		if (pat == 0) {
			/* strtol trailing garbage */
			snprintf(thr_s, sizeof(thr_s), "100garbage");
			snprintf(del_s, sizeof(del_s), "50000");
			expect_reject_arg = 1;
		} else if (pat == 1) {
			/* 64-bit delay narrowing to 0 via (useconds_t)delay */
			snprintf(thr_s, sizeof(thr_s), "1024");
			snprintf(del_s, sizeof(del_s), "4294967296");
			once_mode = 0;
			expect_narrowing = 1;
		} else if (pat == 2) {
			/* Negative used (free + inact > balloon_cur) -> -1 conflated with unreadable */
			snprintf(thr_s, sizeof(thr_s), "1024");
			snprintf(del_s, sizeof(del_s), "50000");
			mock_balloon_cur = 1000;
			mock_v_free = 800;
			mock_v_inact = 800;
			once_mode = 1;
			expect_nonneg_used = 1;
		} else {
			snprintf(thr_s, sizeof(thr_s), "%u", (unsigned)(1 + fuzz_u16(&c)));
			snprintf(del_s, sizeof(del_s), "%u", (unsigned)(1 + fuzz_u16(&c)));
			mock_v_free = fuzz_u16(&c);
			mock_v_inact = fuzz_u16(&c);
		}
#endif
		char p0[] = "meminfo-writer";
		char p_once[] = "-1";
		char *argv[5];
		int argc;
		if (once_mode) {
			argv[0] = p0; argv[1] = p_once; argv[2] = thr_s; argv[3] = del_s; argv[4] = NULL;
			argc = 4;
		} else {
			argv[0] = p0; argv[1] = thr_s; argv[2] = del_s; argv[3] = NULL;
			argc = 3;
		}

		int rc = 0;
		if (setjmp(na_jmp) == 0)
			rc = meminfo_real_main(argc, argv);
		else
			rc = na_exit_code;

		if (once_mode && rc == 0 && mock_xs_writes != 1)
			FUZZ_BUG("meminfo_once_no_xs_write",
			    "meminfo-writer -1 exited 0 with %d xenstore writes", mock_xs_writes);
#ifndef FUZZ_CHECK_CLEAN_PATH
		if (expect_reject_arg && rc == 0)
			FUZZ_BUG("meminfo_strtol_garbage_accepted",
			    "meminfo-writer accepted trailing garbage in '%s'", thr_s);
		if (expect_narrowing && mock_usleep_calls > 0 && mock_last_usleep == 0)
			FUZZ_BUG("meminfo_usleep_narrowed_to_zero",
			    "delay '%s' narrowed to usleep(0)", del_s);
		if (expect_nonneg_used && rc != 0)
			FUZZ_BUG("meminfo_negative_used_treated_as_unreadable",
			    "valid counters with negative computed used failed with rc=%d", rc);
#else
		(void)expect_reject_arg;
		(void)expect_nonneg_used;
		(void)expect_narrowing;
#endif
	} else {
		/* Sub-target 4: gui-fatal-stderr.c */
		char msg[160];
		size_t mn = fuzz_bytes(&c, (uint8_t *)msg, sizeof(msg) - 1);
		msg[mn] = '\0';
		int err_val = (int)(int8_t)fuzz_u8(&c);
		uint8_t which = fuzz_u8(&c) % 3;

		mock_stderr_calls = 0;
		mock_syslog_calls = 0;
		mock_last_stderr[0] = '\0';
		mock_last_syslog[0] = '\0';
		errno = err_val;

		if (which == 0) {
			gui_nonfatal("%s", msg);
			if (mock_stderr_calls != 1 || mock_syslog_calls != 1)
				FUZZ_BUG("guifatal_nonfatal_missing_output",
				    "stderr=%d syslog=%d", mock_stderr_calls, mock_syslog_calls);
		} else if (which == 1) {
			if (setjmp(na_jmp) == 0) {
				gui_fatal("%s", msg);
				FUZZ_BUG("guifatal_returned", "gui_fatal returned!");
			}
			if (na_exit_code != 1 || mock_stderr_calls != 1 || mock_syslog_calls != 1)
				FUZZ_BUG("guifatal_bad_exit",
				    "rc=%d stderr=%d syslog=%d",
				    na_exit_code, mock_stderr_calls, mock_syslog_calls);
		} else {
			if (setjmp(na_jmp) == 0) {
				call_qfile_gui_fatal("%s", msg);
				FUZZ_BUG("qfile_guifatal_returned", "qfile_gui_fatal returned!");
			}
			if (na_exit_code != 1 || mock_stderr_calls != 1 || mock_syslog_calls != 1)
				FUZZ_BUG("qfile_guifatal_bad_exit",
				    "rc=%d stderr=%d syslog=%d",
				    na_exit_code, mock_stderr_calls, mock_syslog_calls);
		}
	}

	return 0;
}
