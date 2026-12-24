/*
 * usbpolicy.h: which USB devices this qube refuses before they reach its USB stack (2026-12, 2026-12-12 OPNsense 0.1.3.11,
 * block HID in an OPNsense qube, keep USB storage).
 * Policy file: /etc/qubes/usb-policy if it exists, else the flavour default /usr/local/share/qubes/usb-policy.default
 * (shipped by the OPNsense package only: FreeBSD has none, so nothing is refused there). A file is used only when it is
 * a regular file (O_NOFOLLOW + fstat S_ISREG), root-owned, not group/world writable, and syntactically valid (otherwise
 * the default applies with a warning, or fail-closed deny-all if no valid policy can be loaded). Lines: "deny-class XX"
 * (hex USB class, e.g. 03 = HID), '#' comments; an empty /etc/qubes/usb-policy denies nothing.
 * A device is refused when its device class, or ANY interface class in ANY configuration, is denied (a composite
 * device with storage + HID is refused too; HID boot keyboards/mice have interface class 03).
 */
#ifndef USBPOLICY_H
#define USBPOLICY_H
#include <sys/stat.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define USBPOLICY_FILE "/etc/qubes/usb-policy"
#define USBPOLICY_DEFAULT "/usr/local/share/qubes/usb-policy.default"
#define USBPOLICY_ERROR "<policy-error>"
#define USBPOLICY_MAX_CFGS 8
#define USBPOLICY_MAX_CFGLEN 4096

static int
usbpolicy_parse_line(const char *line, uint8_t deny[256])
{
	const char *p = line;
	unsigned val = 0;
	int ndig = 0;

	while (*p == ' ' || *p == '\t')
		p++;
	if (*p == '\0' || *p == '#')
		return (0);
	if (strncmp(p, "deny-class", 10) != 0 || (p[10] != ' ' && p[10] != '\t'))
		return (-1);
	p += 10;
	while (*p == ' ' || *p == '\t')
		p++;
	if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X'))
		p += 2;
	if (!isxdigit((unsigned char)*p))
		return (-1);
	while (isxdigit((unsigned char)*p)) {
		unsigned d;

		if (ndig >= 2)
			return (-1);
		if (*p >= '0' && *p <= '9')
			d = (unsigned)(*p - '0');
		else if (*p >= 'a' && *p <= 'f')
			d = (unsigned)(*p - 'a' + 10);
		else
			d = (unsigned)(*p - 'A' + 10);
		val = (val << 4) | d;
		ndig++;
		p++;
	}
	while (*p == ' ' || *p == '\t')
		p++;
	if (*p != '\0' && *p != '#')
		return (-1);
	deny[val] = 1;
	return (0);
}

static int
usbpolicy_parse_stream(FILE *f, uint8_t deny[256])
{
	char line[256];
	int ch;

	for (;;) {
		size_t n = 0;
		int saw_nonws = 0;

		for (;;) {
			ch = fgetc(f);
			if (ch == EOF)
				break;
			if (ch == '\0')
				return (-1);
			if (ch == '\n')
				break;
			if (!saw_nonws && (ch == ' ' || ch == '\t'))
				continue;
			if (!saw_nonws && ch == '#') {
				/* Discard entire comment line regardless of length. */
				while ((ch = fgetc(f)) != EOF && ch != '\n') {
					if (ch == '\0')
						return (-1);
				}
				n = 0;
				break;
			}
			saw_nonws = 1;
			if (n + 1 >= sizeof(line))
				return (-1);
			line[n++] = (char)ch;
		}
		if (ferror(f))
			return (-1);
		if (n > 0 && line[n - 1] == '\r')
			n--;
		line[n] = '\0';
		if (n > 0 && usbpolicy_parse_line(line, deny) != 0)
			return (-1);
		if (ch == EOF)
			break;
	}
	return (0);
}

/*
 * deny[c] = 1: class c refused.
 * Returns the path used, NULL when neither file exists (no policy: nothing denied),
 * or USBPOLICY_ERROR with deny[0..255] = 1 (fail closed) if a configured policy failed to load.
 */
static const char *
usbpolicy_load(const char *file, const char *deffile, uint8_t deny[256], char *warn, size_t wlen)
{
	const char *cand[2] = { file, deffile };
	int i, had_error = 0;

	memset(deny, 0, 256);
	if (warn != NULL && wlen > 0)
		warn[0] = '\0';
	for (i = 0; i < 2; i++) {
		struct stat st, pst;
		uint8_t tmp_deny[256];
		FILE *f;
		int fd;

		if (cand[i] == NULL || cand[i][0] == '\0')
			continue;
		fd = open(cand[i], O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
		if (fd < 0) {
			if (errno == ENOENT)
				continue;
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s could not be opened safely (%s): ignored",
				    cand[i], strerror(errno));
			continue;
		}
		if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s is not a regular file: ignored", cand[i]);
			close(fd);
			continue;
		}
		if (stat(cand[i], &pst) != 0 || pst.st_dev != st.st_dev || pst.st_ino != st.st_ino) {
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s changed while opening: ignored", cand[i]);
			close(fd);
			continue;
		}
		if (st.st_uid != 0 || pst.st_uid != 0 ||
		    (st.st_mode & 022) != 0 || (pst.st_mode & 022) != 0) {
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s is not root-owned or is group/world writable: ignored",
				    cand[i]);
			close(fd);
			continue;
		}
		if ((f = fdopen(fd, "r")) == NULL) {
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s fdopen failed: ignored", cand[i]);
			close(fd);
			continue;
		}
		memset(tmp_deny, 0, sizeof(tmp_deny));
		if (usbpolicy_parse_stream(f, tmp_deny) != 0) {
			had_error = 1;
			if (warn != NULL && wlen > 0)
				snprintf(warn, wlen, "%s has malformed policy syntax: ignored", cand[i]);
			fclose(f);
			continue;
		}
		fclose(f);
		memcpy(deny, tmp_deny, 256);
		return (cand[i]);
	}
	if (had_error) {
		memset(deny, 1, 256);
		return (USBPOLICY_ERROR);
	}
	return (NULL);
}

/*
 * Validate one complete configuration (or other-speed configuration) descriptor against deny[].
 * Returns 0 to allow, 1 to refuse (why filled in), -1 on malformed/truncated descriptor.
 */
static int
usbpolicy_check_config(const uint8_t deny[256], const uint8_t *cfg, size_t clen,
    int cfg_idx, uint8_t expected_type, char *why, size_t wlen)
{
	size_t o, wtotal;

	if (cfg == NULL || clen < 9 || clen > USBPOLICY_MAX_CFGLEN) {
		snprintf(why, wlen, "malformed configuration descriptor %d length %zu", cfg_idx, clen);
		return (-1);
	}
	if (cfg[0] < 9 || cfg[1] != expected_type) {
		snprintf(why, wlen, "malformed configuration descriptor %d header", cfg_idx);
		return (-1);
	}
	wtotal = (size_t)cfg[2] | ((size_t)cfg[3] << 8);
	if (wtotal < 9 || wtotal > USBPOLICY_MAX_CFGLEN || wtotal != clen) {
		snprintf(why, wlen, "configuration descriptor %d length mismatch (%zu vs %zu)",
		    cfg_idx, wtotal, clen);
		return (-1);
	}
	o = 0;
	while (o < clen) {
		uint8_t blen, btype;

		if (o + 2 > clen) {
			snprintf(why, wlen, "truncated descriptor tail in configuration %d", cfg_idx);
			return (-1);
		}
		blen = cfg[o];
		btype = cfg[o + 1];
		if (blen < 2 || (size_t)blen > clen - o) {
			snprintf(why, wlen, "malformed configuration descriptor %d", cfg_idx);
			return (-1);
		}
		if (btype == 4) {
			if (blen < 9) {
				snprintf(why, wlen, "truncated interface descriptor in configuration %d", cfg_idx);
				return (-1);
			}
			if (deny[cfg[o + 5]]) {
				snprintf(why, wlen, "configuration %d interface %u class %02x",
				    cfg_idx, cfg[o + 2], cfg[o + 5]);
				return (1);
			}
		}
		o += blen;
	}
	if (o != clen) {
		snprintf(why, wlen, "trailing bytes in configuration %d", cfg_idx);
		return (-1);
	}
	return (0);
}

/*
 * dev: the 18-byte device descriptor; cfg[i]/clen[i]: the full configuration descriptors (wTotalLength bytes).
 * Returns 0 to allow, 1 to refuse (why filled in), -1 on malformed descriptors (refused too).
 */
static int
usbpolicy_check(const uint8_t deny[256], const uint8_t *dev, size_t dlen, const uint8_t *const *cfg,
    const size_t *clen, int ncfg, char *why, size_t wlen)
{
	int i, rc;

	if (dev == NULL || dlen < 18 || dev[0] < 18 || dev[1] != 1) {
		snprintf(why, wlen, "malformed device descriptor");
		return (-1);
	}
	if (deny[dev[4]]) {
		snprintf(why, wlen, "device class %02x", dev[4]);
		return (1);
	}
	if (dev[0] > dlen) {
		snprintf(why, wlen, "truncated device descriptor");
		return (-1);
	}
	if (dev[17] == 0 || dev[17] > USBPOLICY_MAX_CFGS || ncfg != (int)dev[17] ||
	    cfg == NULL || clen == NULL) {
		snprintf(why, wlen, "unsupported configuration count %u (got %d)", dev[17], ncfg);
		return (-1);
	}
	for (i = 0; i < ncfg; i++) {
		rc = usbpolicy_check_config(deny, cfg[i], clen[i], i, 2, why, wlen);
		if (rc != 0)
			return (rc);
	}
	return (0);
}
#endif
