/*
 * usbpolicy.h: which USB devices this qube refuses before they reach its USB stack (2026-12, 2026-12-12 OPNsense 0.1.3.11,
 * block HID in an OPNsense qube, keep USB storage).
 * Policy file: /etc/qubes/usb-policy if it exists, else the flavour default /usr/local/share/qubes/usb-policy.default
 * (shipped by the OPNsense package only: FreeBSD has none, so nothing is refused there). A file is used only when it is
 * root-owned and not group/world writable (otherwise the default applies, with a warning). Lines: "deny-class XX"
 * (hex USB class, e.g. 03 = HID), '#' comments; an empty /etc/qubes/usb-policy denies nothing.
 * A device is refused when its device class, or ANY interface class in ANY configuration, is denied (a composite
 * device with storage + HID is refused too; HID boot keyboards/mice have interface class 03).
 */
#ifndef USBPOLICY_H
#define USBPOLICY_H
#include <sys/stat.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define USBPOLICY_FILE "/etc/qubes/usb-policy"
#define USBPOLICY_DEFAULT "/usr/local/share/qubes/usb-policy.default"

/* deny[c] = 1: class c refused. Returns the path used, or NULL (no policy: nothing denied). */
static const char *
usbpolicy_load(const char *file, const char *deffile, uint8_t deny[256], char *warn, size_t wlen)
{
	const char *cand[2] = { file, deffile };
	struct stat st;
	char line[256];
	unsigned c;
	FILE *f;
	int i;

	memset(deny, 0, 256);
	warn[0] = 0;
	for (i = 0; i < 2; i++) {
		if (stat(cand[i], &st) != 0)
			continue;
		if (st.st_uid != 0 || (st.st_mode & 022) != 0) {
			snprintf(warn, wlen, "%s is not root-owned or is group/world writable: ignored", cand[i]);
			continue;
		}
		if ((f = fopen(cand[i], "r")) == NULL)
			continue;
		while (fgets(line, sizeof(line), f) != NULL)
			if (sscanf(line, " deny-class %x", &c) == 1 && c < 256)
				deny[c] = 1;
		fclose(f);
		return (cand[i]);
	}
	return (NULL);
}

/*
 * dev: the 18-byte device descriptor; cfg[i]/clen[i]: the full configuration descriptors (wTotalLength bytes).
 * Returns 0 to allow, 1 to refuse (why filled in), -1 on malformed descriptors (refused too).
 */
static int
usbpolicy_check(const uint8_t deny[256], const uint8_t *dev, size_t dlen, const uint8_t *const *cfg,
    const size_t *clen, int ncfg, char *why, size_t wlen)
{
	size_t o;
	int i;

	if (dlen < 18 || dev[0] < 18 || dev[1] != 1) {
		snprintf(why, wlen, "malformed device descriptor");
		return (-1);
	}
	if (deny[dev[4]]) {
		snprintf(why, wlen, "device class %02x", dev[4]);
		return (1);
	}
	for (i = 0; i < ncfg; i++) {
		for (o = 0; o + 2 <= clen[i]; o += cfg[i][o]) {
			if (cfg[i][o] < 2 || o + cfg[i][o] > clen[i]) {
				snprintf(why, wlen, "malformed configuration descriptor %d", i);
				return (-1);
			}
			if (cfg[i][o + 1] == 4 && cfg[i][o] >= 9 && deny[cfg[i][o + 5]]) {
				snprintf(why, wlen, "configuration %d interface %u class %02x", i, cfg[i][o + 2],
				    cfg[i][o + 5]);
				return (1);
			}
		}
	}
	return (0);
}
#endif
