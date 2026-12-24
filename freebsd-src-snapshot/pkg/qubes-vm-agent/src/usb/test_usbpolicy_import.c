/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Unit tests for usbpolicy.h and FreeBSD/OPNsense qvhci-import.c
 * (T-045, T-048, T-056, T-058, T-059, T-075).
 */
#include <assert.h>
#include <sys/stat.h>

#define main qvhci_import_main
#include "qvhci-import.c"
#undef main

static void
write_file_mode(const char *path, const void *data, size_t len, mode_t mode)
{
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, mode);

	assert(fd >= 0);
	if (len > 0)
		assert(write(fd, data, len) == (ssize_t)len);
	assert(close(fd) == 0);
	assert(chmod(path, mode) == 0);
}

static void
test_usbpolicy_load(void)
{
	char dir[] = "/tmp/test-usbpol-XXXXXX";
	char pol[256], def[256], tgt[256];
	uint8_t deny[256];
	char warn[256];
	const char *used;

	assert(mkdtemp(dir) != NULL);
	snprintf(pol, sizeof(pol), "%s/policy", dir);
	snprintf(def, sizeof(def), "%s/default", dir);
	snprintf(tgt, sizeof(tgt), "%s/target", dir);

	/* Both missing -> NULL, nothing denied */
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == NULL);
	assert(deny[3] == 0);

	if (geteuid() != 0) {
		rmdir(dir);
		puts("SKIP root-owned usbpolicy_load tests (not root)");
		return;
	}

	/* Valid default policy (no trailing newline, inline comment) */
	write_file_mode(def, "# default\ndeny-class 03 # HID", 29, 0644);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == def);
	assert(deny[3] == 1);
	assert(deny[8] == 0);

	/* Symlink at pol must be refused (falls back to def) */
	write_file_mode(tgt, "", 0, 0644);
	assert(symlink(tgt, pol) == 0);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == def);
	assert(deny[3] == 1);
	assert(warn[0] != '\0');
	assert(unlink(pol) == 0);

	/* Symlink at pol with NO default must fail closed (deny all) */
	assert(symlink(tgt, pol) == 0);
	used = usbpolicy_load(pol, "/nonexistent-usbpol-default", deny, warn, sizeof(warn));
	assert(used != NULL && strcmp(used, USBPOLICY_ERROR) == 0);
	assert(deny[3] == 1 && deny[8] == 1);
	assert(unlink(pol) == 0);

	/* Directory at pol must be refused (falls back to def) */
	assert(mkdir(pol, 0755) == 0);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == def);
	assert(deny[3] == 1);
	assert(rmdir(pol) == 0);

	/* Group-writable / world-writable pol must be refused */
	write_file_mode(pol, "", 0, 0664);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == def);
	assert(deny[3] == 1);
	write_file_mode(pol, "", 0, 0646);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == def);
	assert(deny[3] == 1);

	/* Malformed directives must be refused */
	const char *bad_lines[] = {
		"deny_class 03\n",
		"deny-class zz\n",
		"deny-class 100\n",
		"deny-class 03 garbage\n",
		"allow-class 08\n",
	};
	for (size_t i = 0; i < sizeof(bad_lines) / sizeof(bad_lines[0]); i++) {
		write_file_mode(pol, bad_lines[i], strlen(bad_lines[i]), 0644);
		used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
		assert(used == def);
		assert(deny[3] == 1);
		used = usbpolicy_load(pol, "/nonexistent-usbpol-default", deny, warn, sizeof(warn));
		assert(used != NULL && strcmp(used, USBPOLICY_ERROR) == 0);
		assert(deny[8] == 1);
	}

	/* Long comment (>255 bytes) with 'deny-class 03' after byte 255 must stay a comment */
	{
		char longline[320];
		memset(longline, 'a', 260);
		longline[0] = '#';
		memcpy(longline + 260, " deny-class 03\n", 15);
		write_file_mode(pol, longline, 275, 0644);
		used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
		assert(used == pol);
		assert(deny[3] == 0);
	}

	/* Valid override policy */
	write_file_mode(pol, "  deny-class 0x0e\n# comment\ndeny-class 03\n", 42, 0600);
	used = usbpolicy_load(pol, def, deny, warn, sizeof(warn));
	assert(used == pol);
	assert(deny[0x0e] == 1 && deny[0x03] == 1 && deny[0x08] == 0);

	unlink(pol);
	unlink(def);
	unlink(tgt);
	rmdir(dir);
	puts("PASS usbpolicy_load");
}

static void
test_usbpolicy_check(void)
{
	uint8_t deny[256];
	uint8_t dev[18] = {
		18, 1, 0x00, 0x02, 0x00, 0x00, 0x00, 64,
		0x34, 0x12, 0x78, 0x56, 0x00, 0x01, 0, 0, 0, 1
	};
	/* Config (9) + Mass Storage Interface (9) = 18 bytes */
	uint8_t cfg_ok[18] = {
		9, 2, 18, 0, 1, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 0x08, 0x06, 0x50, 0
	};
	/* Config (9) + Storage (9) + HID (9) = 27 bytes */
	uint8_t cfg_hid[27] = {
		9, 2, 27, 0, 2, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 0x08, 0x06, 0x50, 0,
		9, 4, 1, 0, 1, 0x03, 0x01, 0x01, 0
	};
	const uint8_t *cfgs[1] = { cfg_ok };
	size_t clens[1] = { sizeof(cfg_ok) };
	char why[160];

	memset(deny, 0, sizeof(deny));
	deny[3] = 1;

	/* Allowed storage device */
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == 0);

	/* Composite storage + HID refused */
	cfgs[0] = cfg_hid;
	clens[0] = sizeof(cfg_hid);
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == 1);

	/* bNumConfigurations == 0 refused */
	dev[17] = 0;
	cfgs[0] = cfg_ok;
	clens[0] = sizeof(cfg_ok);
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 0, why, sizeof(why)) == -1);

	/* bNumConfigurations == 9 refused */
	dev[17] = 9;
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 8, why, sizeof(why)) == -1);
	dev[17] = 1;

	/* Short read (9 bytes of 18-byte config) refused */
	clens[0] = 9;
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == -1);

	/* Zero-byte config refused */
	clens[0] = 0;
	assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == -1);

	/* Trailing 1-byte fragment refused */
	{
		uint8_t cfg_trail[19];
		memcpy(cfg_trail, cfg_ok, sizeof(cfg_ok));
		cfg_trail[2] = 19;
		cfg_trail[18] = 0xff;
		cfgs[0] = cfg_trail;
		clens[0] = sizeof(cfg_trail);
		assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == -1);
	}

	/* Truncated interface descriptor (bLength == 5 < 9) refused */
	{
		uint8_t cfg_short_if[14] = {
			9, 2, 14, 0, 1, 1, 0, 0x80, 50,
			5, 4, 0, 0, 0
		};
		cfgs[0] = cfg_short_if;
		clens[0] = sizeof(cfg_short_if);
		assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == -1);
	}

	/* wTotalLength > 4096 refused */
	{
		uint8_t cfg_big[18];
		memcpy(cfg_big, cfg_ok, sizeof(cfg_ok));
		cfg_big[2] = (uint8_t)(4105 & 0xff);
		cfg_big[3] = (uint8_t)(4105 >> 8);
		cfgs[0] = cfg_big;
		clens[0] = sizeof(cfg_big);
		assert(usbpolicy_check(deny, dev, sizeof(dev), cfgs, clens, 1, why, sizeof(why)) == -1);
	}

	puts("PASS usbpolicy_check");
}

static void
test_post_attach_toctou(void)
{
	struct policy_cache pc;
	char why[160];
	uint8_t dev_ok[18] = {
		18, 1, 0x00, 0x02, 0x00, 0x00, 0x00, 64,
		0x34, 0x12, 0x78, 0x56, 0x00, 0x01, 0, 0, 0, 1
	};
	uint8_t dev_evil[18];
	uint8_t cfg_ok[18] = {
		9, 2, 18, 0, 1, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 0x08, 0x06, 0x50, 0
	};
	uint8_t cfg_evil[18];

	memset(&pc, 0, sizeof(pc));
	pc.active = 1;
	pc.pol = USBPOLICY_DEFAULT;
	pc.deny[3] = 1;
	memcpy(pc.dev, dev_ok, sizeof(dev_ok));
	memcpy(pc.cfg[0], cfg_ok, sizeof(cfg_ok));
	pc.clen[0] = sizeof(cfg_ok);
	pc.ncfg = 1;

	/* Matching 8-byte probe and 18-byte full device descriptor allowed */
	assert(validate_post_attach_desc(&pc, 1, 0, dev_ok, 8, why, sizeof(why)) == 0);
	assert(validate_post_attach_desc(&pc, 1, 0, dev_ok, 18, why, sizeof(why)) == 0);

	/* Bait-and-switch device descriptor rejected */
	memcpy(dev_evil, dev_ok, sizeof(dev_ok));
	dev_evil[4] = 0x03;
	assert(validate_post_attach_desc(&pc, 1, 0, dev_evil, 18, why, sizeof(why)) != 0);

	/* Matching 9-byte probe and 18-byte full config descriptor allowed */
	assert(validate_post_attach_desc(&pc, 2, 0, cfg_ok, 9, why, sizeof(why)) == 0);
	assert(validate_post_attach_desc(&pc, 2, 0, cfg_ok, 18, why, sizeof(why)) == 0);

	/* Bait-and-switch config descriptor (storage -> HID) rejected */
	memcpy(cfg_evil, cfg_ok, sizeof(cfg_ok));
	cfg_evil[14] = 0x03;
	assert(validate_post_attach_desc(&pc, 2, 0, cfg_evil, 18, why, sizeof(why)) != 0);

	/* Out-of-range config index rejected */
	assert(validate_post_attach_desc(&pc, 2, 1, cfg_ok, 18, why, sizeof(why)) != 0);

	/* Other-speed config descriptor with HID interface rejected */
	{
		uint8_t osc_hid[18] = {
			9, 7, 18, 0, 1, 1, 0, 0x80, 50,
			9, 4, 0, 0, 1, 0x03, 0x01, 0x01, 0
		};
		assert(validate_post_attach_desc(&pc, 7, 0, osc_hid, 18, why, sizeof(why)) != 0);
	}

	puts("PASS post-attach GET_DESCRIPTOR TOCTOU validation");
}

static void
test_readline_and_banner(void)
{
	int p[2];
	char line[128], spd[32];
	unsigned long devid = 0;

	/* Valid banner */
	stop = 0;
	assert(pipe(p) == 0);
	assert(write(p[1], "65538 480\n", 10) == 10);
	assert(readline(p[0], line, sizeof(line)) == 0);
	assert(parse_banner(line, &devid, spd) == 0);
	assert(devid == 65538UL && strcmp(spd, "480") == 0);
	close(p[0]);
	close(p[1]);

	/* Overlong banner (>= 128 bytes without newline) rejected */
	assert(pipe(p) == 0);
	{
		char big[140];
		memset(big, 'A', 139);
		big[139] = '\n';
		assert(write(p[1], big, sizeof(big)) == (ssize_t)sizeof(big));
		assert(readline(p[0], line, sizeof(line)) == -1);
	}
	close(p[0]);
	close(p[1]);

	/* Embedded NUL in banner rejected */
	assert(pipe(p) == 0);
	assert(write(p[1], "65538\0 480\n", 11) == 11);
	assert(readline(p[0], line, sizeof(line)) == -1);
	close(p[0]);
	close(p[1]);

	/* Trailing garbage or overflow devid rejected */
	assert(parse_banner("65538 480 extra", &devid, spd) == -1);
	assert(parse_banner("4294967296 480", &devid, spd) == -1);
	assert(parse_banner("-1 480", &devid, spd) == -1);

	/* Stop-aware readn() exits immediately on partial header when stop=1 */
	assert(pipe(p) == 0);
	assert(write(p[1], "X", 1) == 1);
	stop = 1;
	assert(readn(p[0], line, 48) == -1);
	stop = 0;
	close(p[0]);
	close(p[1]);

	puts("PASS readline, banner, and stop-aware readn");
}

static void
test_unlink_slot_release(void)
{
	int p[2], saved_stdout;
	uint32_t seq = 0;

	memset(pend, 0, sizeof(pend));
	stop = 0;
	assert(pipe(p) == 0);
	saved_stdout = dup(1);
	assert(saved_stdout >= 0);
	assert(dup2(p[1], 1) == 1);

	/* 300 submit + unlink + RET_UNLINK cycles (> NPEND=256) must leak 0 slots */
	for (int iter = 0; iter < 300; iter++) {
		int slot = -1;
		uint32_t useq = 0;
		struct usbip_hdr h;

		for (int i = 0; i < NPEND; i++) {
			if (!pend[i].used) {
				slot = i;
				break;
			}
		}
		assert(slot >= 0);
		memset(&pend[slot], 0, sizeof(pend[slot]));
		pend[slot].used = 1;
		pend[slot].seq = next_seq(&seq);
		pend[slot].id = (uint32_t)(iter + 1);
		pend[slot].dir = 1;
		pend[slot].req_len = 64;

		assert(send_unlink(65538U, &seq, pend[slot].seq, &useq) == 0);
		pend[slot].unlinking = 1;
		pend[slot].unlink_seq = useq;

		assert(readn(p[0], &h, sizeof(h)) == 1);
		assert(ntohl(h.command) == USBIP_CMD_UNLINK);
		assert(ntohl(h.seqnum) == useq);
		assert(ntohl(h.u.unlink_cmd.unlink_seqnum) == pend[slot].seq);

		assert(pend_release_unlink(useq) == 1);
	}

	for (int i = 0; i < NPEND; i++)
		assert(pend[i].used == 0);

	assert(dup2(saved_stdout, 1) == 1);
	close(saved_stdout);
	close(p[0]);
	close(p[1]);
	puts("PASS 300 USBIP_CMD_UNLINK / RET_UNLINK slot release cycles");
}

int
main(void)
{
	test_usbpolicy_load();
	test_usbpolicy_check();
	test_post_attach_toctou();
	test_readline_and_banner();
	test_unlink_slot_release();
	puts("ALL USB POLICY + QVHCI-IMPORT TESTS PASSED");
	return 0;
}
