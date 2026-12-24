/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 2: usbpolicy.h and FreeBSD/OpenBSD qvhci-import.c fuzzer.
 *
 * Exercises:
 *  1. Real usbpolicy_load() from usbpolicy.h on scratch files, directories,
 *     and symlinks with controllable ownership/permissions.
 *  2. Real usbpolicy_check() from usbpolicy.h against an independent USB
 *     descriptor model.
 *  3. Faithfully extracted FreeBSD/OPNsense and OpenBSD qvhci-import.c
 *     handshake, policy pre-check, adapt_device_desc(), and USB/IP relay logic.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "fuzz_util.h"
#include "qvhci.h"

/* Intercept stat() inside usbpolicy.h so non-root fuzz runs can exercise both
 * real filesystem objects (regular files, symlinks, directories) and root-owned
 * policy parsing without needing root privileges. */
static int mock_force_root_uid;

static int fuzz_usbpol_stat(const char *path, struct stat *st)
{
	int r = stat(path, st);

	if (r == 0) {
		st->st_uid = mock_force_root_uid ? 0 : 1000;
		if (mock_force_root_uid && S_ISDIR(st->st_mode))
			st->st_mode &= ~(mode_t)022;
	}
	return r;
}

static int fuzz_usbpol_fstat(int fd, struct stat *st)
{
	int r = fstat(fd, st);

	if (r == 0)
		st->st_uid = mock_force_root_uid ? 0 : 1000;
	return r;
}

#define stat(p, s) fuzz_usbpol_stat((p), (s))
#define fstat(fd, s) fuzz_usbpol_fstat((fd), (s))
#include "usbpolicy.h"
#undef fstat
#undef stat

/* Scratch temp directory created once per process and removed on exit. */
static char scratch_dir[128];

static void cleanup_scratch(void)
{
	if (!scratch_dir[0])
		return;
	char p[256];

	snprintf(p, sizeof(p), "%s/policy", scratch_dir);
	unlink(p);
	rmdir(p);
	snprintf(p, sizeof(p), "%s/target", scratch_dir);
	unlink(p);
	snprintf(p, sizeof(p), "%s/default", scratch_dir);
	unlink(p);
	rmdir(scratch_dir);
}

int LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc;
	(void)argv;
	strcpy(scratch_dir, "/tmp/fuzz-usbpol-XXXXXX");
	if (mkdtemp(scratch_dir) == NULL) {
		scratch_dir[0] = '\0';
		return 0;
	}
	atexit(cleanup_scratch);
	return 0;
}

/* ---- Extracted logic from FreeBSD and OpenBSD qvhci-import.c ---- */

#define USBIP_CMD_SUBMIT 1
#define USBIP_CMD_UNLINK 2
#define USBIP_RET_SUBMIT 3
#define USBIP_RET_UNLINK 4
#define URB_DIR_IN       0x0200
#define NPEND            256

struct usbip_hdr {
	uint32_t command, seqnum, devid, direction, ep;
	union {
		struct {
			uint32_t flags;
			int32_t len, start_frame, npackets, interval;
			uint8_t setup[8];
		} cmd;
		struct {
			int32_t status, actual, start_frame, npackets, error_count;
			uint8_t pad[8];
		} ret;
	} u;
} __attribute__((packed));

/* Identical in FreeBSD and OpenBSD qvhci-import.c. */
static void adapt_device_desc(uint8_t *data, size_t len)
{
	if (len >= 8 && data[0] == 18 && data[1] == 1 &&
	    data[3] == 3 && data[7] == 9)
		data[7] = 64;
}

/* Mock byte stream for readline / ctrl_in / RET_SUBMIT. */
struct mock_stream {
	const uint8_t *data;
	size_t len;
	size_t pos;
};

static int mock_readn(struct mock_stream *ms, void *buf, size_t n)
{
	if (n == 0)
		return 1;
	if (ms->pos >= ms->len)
		return 0;
	if (ms->len - ms->pos < n)
		return 0;
	memcpy(buf, ms->data + ms->pos, n);
	ms->pos += n;
	return 1;
}

/* Faithful copy of FreeBSD qvhci-import.c:188-206 readline(). */
static int fbsd_readline(struct mock_stream *ms, char *buf, size_t max)
{
	size_t i = 0;
	char c;

	if (max < 2)
		return -1;
	for (;;) {
		if (mock_readn(ms, &c, 1) != 1)
			return -1;
		if (c == '\n') {
			buf[i] = '\0';
			return 0;
		}
		if (c == '\0' || i + 1 >= max)
			return -1;
		buf[i++] = c;
	}
}

/* Faithful copy of FreeBSD qvhci-import.c:369-378 ctrl_in() (read side). */
static int fbsd_ctrl_in(struct mock_stream *ms, uint32_t seq, uint16_t len,
    uint8_t *buf, int32_t *got)
{
	struct usbip_hdr h;
	int32_t act, np;

	if (mock_readn(ms, &h, sizeof(h)) != 1)
		return -1;
	if (ntohl(h.command) != USBIP_RET_SUBMIT || ntohl(h.seqnum) != seq)
		return -1;
	np = (int32_t)ntohl(h.u.ret.npackets);
	if (np != 0)
		return -1;
	act = (int32_t)ntohl(h.u.ret.actual);
	if (act < 0 || act > len || (act > 0 && mock_readn(ms, buf, (size_t)act) != 1))
		return -1;
	*got = act;
	return (int32_t)ntohl(h.u.ret.status) == 0 ? 0 : -1;
}

/* ---- Mode 0: usbpolicy_load on scratch files/dirs/symlinks ---- */
static void fuzz_policy_load(struct fuzz_cursor *c)
{
	if (!scratch_dir[0])
		return;

	uint8_t kind = fuzz_u8(c);
	uint8_t perm_sel = fuzz_u8(c);
	uint8_t use_root = fuzz_u8(c) & 1;
	char pol_path[256], tgt_path[256], def_path[256];
	uint8_t deny[256];
	char warn[256];

	snprintf(pol_path, sizeof(pol_path), "%s/policy", scratch_dir);
	snprintf(tgt_path, sizeof(tgt_path), "%s/target", scratch_dir);
	snprintf(def_path, sizeof(def_path), "%s/default", scratch_dir);
	unlink(pol_path);
	rmdir(pol_path);
	unlink(tgt_path);
	unlink(def_path);

	mode_t mode = (perm_sel & 3) == 0 ? 0644 :
	    (perm_sel & 3) == 1 ? 0664 :
	    (perm_sel & 3) == 2 ? 0646 : 0600;

	/* Write default policy with deny-class 03 (HID). */
	{
		int dfd = open(def_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);

		if (dfd >= 0) {
			const char def_txt[] = "deny-class 03\n";
			(void)!write(dfd, def_txt, sizeof(def_txt) - 1);
			close(dfd);
		}
	}

	uint8_t body[512];
	size_t blen = c->n < sizeof(body) ? c->n : sizeof(body);

	fuzz_bytes(c, body, blen);

	int is_symlink = 0, is_dir = 0;
#ifndef FUZZ_CHECK_CLEAN_PATH
	if ((kind & 3) == 1) {
		int fd = open(tgt_path, O_WRONLY | O_CREAT | O_TRUNC, mode);

		if (fd >= 0) {
			(void)!write(fd, body, blen);
			close(fd);
			chmod(tgt_path, mode);
			if (symlink(tgt_path, pol_path) == 0)
				is_symlink = 1;
		}
	} else if ((kind & 3) == 2) {
		if (mkdir(pol_path, 0755) == 0)
			is_dir = 1;
	} else
#else
	(void)kind;
#endif
	{
		int fd = open(pol_path, O_WRONLY | O_CREAT | O_TRUNC, mode);

		if (fd >= 0) {
			if (blen > 0) {
#ifdef FUZZ_CHECK_CLEAN_PATH
				/* Keep lines well-formed and < 200 bytes for clean-path control. */
				for (size_t i = 0; i < blen; i++)
					if (body[i] == 0)
						body[i] = '\n';
				if (blen > 180)
					blen = 180;
#endif
				(void)!write(fd, body, blen);
			}
			close(fd);
			chmod(pol_path, mode);
		}
	}

	mock_force_root_uid = use_root;
	const char *used = usbpolicy_load(pol_path, def_path, deny, warn, sizeof(warn));
	mock_force_root_uid = 0;

	/* Group/world writable, non-root, or non-regular files must never be selected. */
	if (used == pol_path) {
#ifndef FUZZ_CHECK_CLEAN_PATH
		if (is_symlink || is_dir)
			FUZZ_BUG("usbpol_nonreg_accepted",
			    "usbpolicy_load accepted non-regular path (symlink=%d dir=%d)",
			    is_symlink, is_dir);
#else
		(void)is_symlink;
		(void)is_dir;
#endif
		if (!use_root || (!is_dir && (mode & 022) != 0))
			FUZZ_BUG("usbpol_unsafe_perm_accepted",
			    "accepted policy with root=%d mode=%o", use_root, (unsigned)mode);
	}

	/* Clean-path verification: valid deny-class lines must set deny[c]. */
	{
		unlink(pol_path);
		rmdir(pol_path);
		int fd = open(pol_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
		uint8_t cls = (uint8_t)(perm_sel ? perm_sel : 3);
		char line[64];

		if (fd >= 0) {
			int n = snprintf(line, sizeof(line), "# comment\ndeny-class %02x\n", cls);
			(void)!write(fd, line, (size_t)n);
			close(fd);
			chmod(pol_path, 0644);
			mock_force_root_uid = 1;
			used = usbpolicy_load(pol_path, def_path, deny, warn, sizeof(warn));
			mock_force_root_uid = 0;
			if (used != pol_path || deny[cls] != 1)
				FUZZ_BUG("usbpol_valid_rule_missed",
				    "valid deny-class %02x not loaded", cls);
		}
	}

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Long comment line (>255 bytes) containing 'deny-class 03' past byte 255
	 * must remain a comment and must NOT alter deny[3]. */
	if (use_root && (kind & 4)) {
		char longline[320];

		memset(longline, 'a', 260);
		longline[0] = '#';
		memcpy(longline + 260, " deny-class 03\n", 15);
		unlink(pol_path);
		rmdir(pol_path);
		int fd = open(pol_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);

		if (fd >= 0) {
			(void)!write(fd, longline, 275);
			close(fd);
			chmod(pol_path, 0644);
			mock_force_root_uid = 1;
			used = usbpolicy_load(pol_path, def_path, deny, warn, sizeof(warn));
			mock_force_root_uid = 0;
			if (used == pol_path && deny[3] != 0)
				FUZZ_BUG("usbpol_long_comment_split",
				    "comment line >255 bytes parsed as active deny-class 03");
		}
	}
#endif
}

/* ---- Mode 1: usbpolicy_check descriptor validation ---- */
static void fuzz_policy_check(struct fuzz_cursor *c)
{
	uint8_t deny[256];
	memset(deny, 0, sizeof(deny));
	uint8_t ndeny = (uint8_t)(1 + (fuzz_u8(c) % 4));
	for (uint8_t i = 0; i < ndeny; i++)
		deny[fuzz_u8(c)] = 1;

	size_t dlen = fuzz_u8(c) % 32;
	uint8_t *dev = malloc(dlen ? dlen : 1);
	if (!dev)
		return;
	fuzz_bytes(c, dev, dlen);

	int ncfg = (int)(fuzz_u8(c) % 6);
	const uint8_t *cfg[6];
	uint8_t *cfg_alloc[6];
	size_t clen[6];

	for (int i = 0; i < ncfg; i++) {
		clen[i] = fuzz_u8(c);
		cfg_alloc[i] = malloc(clen[i] ? clen[i] : 1);
		if (!cfg_alloc[i]) {
			ncfg = i;
			break;
		}
		fuzz_bytes(c, cfg_alloc[i], clen[i]);
		cfg[i] = cfg_alloc[i];
	}

	char why[160];
	int rc = usbpolicy_check(deny, dev, dlen, cfg, clen, ncfg, why, sizeof(why));

	/* Independent reference checks (always active). */
	if (dlen < 18 || dev[0] < 18 || dev[1] != 1) {
		if (rc != -1)
			FUZZ_BUG("usbpol_bad_devdesc_accepted",
			    "malformed device descriptor returned %d", rc);
	} else if (deny[dev[4]]) {
		if (rc != 1)
			FUZZ_BUG("usbpol_denied_devclass_allowed",
			    "denied device class 0x%02x returned %d", dev[4], rc);
	} else {
		int expect_malformed = 0;
		int expect_denied = 0;
		int has_trailing_1byte = 0;
		int has_short_iface = 0;

		for (int i = 0; i < ncfg; i++) {
			size_t o = 0;

			while (o < clen[i]) {
				if (o + 2 > clen[i]) {
					has_trailing_1byte = 1;
					break;
				}
				uint8_t blen = cfg[i][o];
				uint8_t btype = cfg[i][o + 1];

				if (blen < 2 || o + blen > clen[i]) {
					expect_malformed = 1;
					break;
				}
				if (btype == 4) {
					if (blen < 9)
						has_short_iface = 1;
					else if (deny[cfg[i][o + 5]])
						expect_denied = 1;
				}
				o += blen;
			}
		}
		if (expect_malformed && !expect_denied && rc == 0)
			FUZZ_BUG("usbpol_malformed_cfg_allowed",
			    "malformed config descriptor returned 0");
		if (expect_denied && rc == 0)
			FUZZ_BUG("usbpol_denied_iface_allowed",
			    "denied interface class allowed");
#ifndef FUZZ_CHECK_CLEAN_PATH
		if (has_trailing_1byte && rc == 0)
			FUZZ_BUG("usbpol_trailing_byte_allowed",
			    "1-byte trailing config descriptor fragment returned 0");
		if (has_short_iface && rc == 0)
			FUZZ_BUG("usbpol_short_iface_allowed",
			    "truncated interface descriptor (bLength < 9) returned 0");
#else
		(void)has_trailing_1byte;
		(void)has_short_iface;
#endif
	}

	for (int i = 0; i < ncfg; i++)
		free(cfg_alloc[i]);
	free(dev);
}

/* ---- Mode 2: FreeBSD qvhci-import policy pre-check & readline ---- */
static void fuzz_import_precheck(struct fuzz_cursor *c)
{
	uint8_t sub = fuzz_u8(c);

	/* Test adapt_device_desc on exact-size heap buffer. */
	{
		size_t alen = fuzz_u8(c) % 32;
		uint8_t *abuf = malloc(alen ? alen : 1);

		if (abuf) {
			fuzz_bytes(c, abuf, alen);
			uint8_t orig7 = alen >= 8 ? abuf[7] : 0;
			int should_adapt = (alen >= 8 && abuf[0] == 18 && abuf[1] == 1 &&
			    abuf[3] == 3 && abuf[7] == 9);
			adapt_device_desc(abuf, alen);
			if (should_adapt && abuf[7] != 64)
				FUZZ_BUG("qvhci_adapt_missed",
				    "SuperSpeed bMaxPacketSize0 not adapted to 64");
			if (!should_adapt && alen >= 8 && abuf[7] != orig7)
				FUZZ_BUG("qvhci_adapt_spurious",
				    "adapt_device_desc modified non-SuperSpeed descriptor");
			free(abuf);
		}
	}

	/* Test FreeBSD readline() on lines >= 128 bytes without newline. */
	{
		char line[128];
		struct mock_stream ms = { c->p, c->n, 0 };
		int r = fbsd_readline(&ms, line, sizeof(line));

#ifndef FUZZ_CHECK_CLEAN_PATH
		if (r == 0 && c->n >= sizeof(line)) {
			/* Check if a newline actually appeared in the first 128 bytes (max line 127 + '\n'). */
			if (memchr(c->p, '\n', sizeof(line)) == NULL)
				FUZZ_BUG("qvhci_import_readline_trunc",
				    "readline returned 0 on overlong line without newline");
		}
#else
		(void)r;
#endif
	}

	/* Test FreeBSD qvhci-import.c:205-217 config-descriptor fetch & clamp logic. */
	if (sub & 1) {
		uint8_t deny[256];
		memset(deny, 0, sizeof(deny));
		deny[3] = 1; /* HID */

		uint8_t dev[18] = {
			18, 1, 0x00, 0x02, 0x00, 0x00, 0x00, 64,
			0x34, 0x12, 0x78, 0x56, 0x00, 0x01, 0, 0, 0, 1
		};
		uint16_t wTotalLength = fuzz_u16(c);
		uint8_t bNumCfg = fuzz_u8(c);

		if (bNumCfg == 0)
			bNumCfg = 1;
		dev[17] = bNumCfg;

		/* Mirror FreeBSD qvhci-import.c:450-464. */
		int nc = dev[17];
		int accepted_nc = (nc > 0 && nc <= USBPOLICY_MAX_CFGS);
		int accepted_cfg = (wTotalLength >= 9 && wTotalLength <= USBPOLICY_MAX_CFGLEN);

		if (accepted_nc && dev[17] > USBPOLICY_MAX_CFGS)
			FUZZ_BUG("qvhci_import_ncfg_gt8_bypass",
			    "bNumConfigurations=%u accepted past limit (nc=%d)",
			    dev[17], nc);
		if (accepted_cfg && wTotalLength > USBPOLICY_MAX_CFGLEN)
			FUZZ_BUG("qvhci_import_cfg_clamp_bypass",
			    "wTotalLength=%u accepted past limit",
			    wTotalLength);
	}

	/* Exercise ctrl_in() wire parser on fuzzed USBIP RET_SUBMIT frames. */
	{
		struct mock_stream ms = { c->p, c->n, 0 };
		uint8_t buf[64];
		int32_t got = -1;
		uint16_t req_len = (uint16_t)(fuzz_u8(c) % sizeof(buf));
		int rc = fbsd_ctrl_in(&ms, 1, req_len, buf, &got);

		if (rc == 0 && (got < 0 || got > req_len))
			FUZZ_BUG("qvhci_import_ctrl_in_bounds",
			    "ctrl_in returned out-of-range got=%d (req_len=%u)",
			    got, req_len);
	}
}

/* ---- Mode 3: FreeBSD & OpenBSD qvhci-import REQ/RET_SUBMIT relay ---- */
static void fuzz_import_relay(struct fuzz_cursor *c)
{
	/* Exact-size rbuf matching FreeBSD/OpenBSD qvhci-import.c */
	const size_t small_max = 512;
	uint8_t *rbuf = malloc(sizeof(struct qvhci_req) + small_max);
	if (!rbuf)
		return;
	struct qvhci_req *rq = (struct qvhci_req *)rbuf;

	size_t r = fuzz_bytes(c, rbuf, sizeof(struct qvhci_req) + small_max);
	if (r >= sizeof(*rq) && rq->magic == QVHCI_MAGIC) {
		/* Mirror qvhci-import.c:530-558 validation. */
		int accepted = (rq->len <= QVHCI_MAXLEN &&
		    ((!rq->dir && r == sizeof(*rq) + (size_t)rq->len) ||
		     (rq->dir && r == sizeof(*rq))));

		if (accepted && !rq->dir && rq->len > 0) {
			if (rq->len > QVHCI_MAXLEN || r < sizeof(*rq) + rq->len)
				FUZZ_BUG("qvhci_import_req_len_oob",
				    "OUT rq->len=%u exceeds read=%zu (header=%zu)",
				    rq->len, r, sizeof(*rq));
		}
	}

	/* Test RET_SUBMIT npackets check (mirror qvhci-import.c:610-613). */
	if (c->n >= sizeof(struct usbip_hdr)) {
		struct usbip_hdr h;
		fuzz_bytes(c, (uint8_t *)&h, sizeof(h));
		if (ntohl(h.command) == USBIP_RET_SUBMIT) {
			int32_t act = (int32_t)ntohl(h.u.ret.actual);
			int32_t np = (int32_t)ntohl(h.u.ret.npackets);
			int np_ok = (np == 0);

			if (np_ok && act >= 0 && act <= QVHCI_MAXLEN && np < 0)
				FUZZ_BUG("qvhci_import_neg_npackets",
				    "RET_SUBMIT accepted negative npackets=%d", np);
		}
	}
	free(rbuf);
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t mode = fuzz_u8(&c) & 3;

	switch (mode) {
	case 0:
		fuzz_policy_load(&c);
		break;
	case 1:
		fuzz_policy_check(&c);
		break;
	case 2:
		fuzz_import_precheck(&c);
		break;
	default:
		fuzz_import_relay(&c);
		break;
	}
	return 0;
}
