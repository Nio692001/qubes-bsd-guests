/*
 * qubes-wifi-key IFACE  (Development packaging, 2026-12-14; qubes-vm-agent 0.1.6.15, OpenBSD)
 *
 * Sets a Wi-Fi card's network name and WPA passphrase without either ever being a command-line argument
 * (ifconfig nwid/wpakey take them as arguments, which every user of the qube can read with ps while ifconfig
 * runs). Reads two lines from stdin: line 1 the network name (1-32 bytes), line 2 the passphrase (8-63
 * characters; empty = open network). Does what ifconfig's "nwid NAME wpakey PASS up" does (setifnwid,
 * setifwpakey: PSK = PBKDF2-SHA1(passphrase, name, 4096, 32 bytes)), then wipes both from memory.
 * Prints nothing about the name or the passphrase; the only output is one line:
 *   "WIFI-KEY ok IFACE wpa" / "WIFI-KEY ok IFACE open" or "WIFI-KEY FAIL <why>" (exit 1; 2 = bad input).
 * Called by qubes-wifi-join (the passphrase goes in through a pipe from ksh's builtin print; OpenBSD's printf is
 * /usr/bin/printf, whose arguments would show in ps).
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/if_ether.h>
#include <net80211/ieee80211.h>
#include <net80211/ieee80211_ioctl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <util.h>

static char name[128], pass[128];

static void wipe(void) { explicit_bzero(name, sizeof(name)); explicit_bzero(pass, sizeof(pass)); }
static int fail(const char *why, int rc) { wipe(); printf("WIFI-KEY FAIL %s\n", why); return rc; }

static int readline(char *buf, size_t sz, int ascii_only)
{
	size_t n = 0;
	int c;

	while ((c = getchar()) != EOF && c != '\n') {
		unsigned char uc = (unsigned char)c;

		if (uc == '\0' || uc == '\r' || uc < 0x20 || uc == 0x7f)
			return -1;
		if (ascii_only && uc > 0x7e)
			return -1;
		if (n + 1 >= sz)
			return -1;
		buf[n++] = (char)uc;
	}
	if (c != '\n')
		return -1;
	buf[n] = '\0';
	return (int)n;
}

int main(int argc, char **argv)
{
	static int stdin_unbuf;
	struct rlimit rl = { 0, 0 };
	struct ieee80211_nwid nwid;
	struct ieee80211_wpapsk psk;
	struct ieee80211_wpaparams wpa;
	struct ifreq ifr;
	int s = -1, nl, pl;

	(void)setrlimit(RLIMIT_CORE, &rl);
	if (!stdin_unbuf) {
		(void)setvbuf(stdin, NULL, _IONBF, 0);
		stdin_unbuf = 1;
	}
	if (argc != 2 || argv[1][0] == '\0' || strlen(argv[1]) >= IFNAMSIZ)
		return fail("usage: qubes-wifi-key IFACE (name and passphrase on stdin)", 2);
	nl = readline(name, sizeof(name), 0);
	if (nl < 1 || nl > IEEE80211_NWID_LEN)
		return fail("network name must be 1-32 bytes", 2);
	pl = readline(pass, sizeof(pass), 1);
	if (pl < 0 || (pl > 0 && (pl < 8 || pl > 63)))
		return fail("passphrase must be 8-63 printable ASCII characters (or empty)", 2);

	/* Prepare nwid and compute PBKDF2 before touching the interface. */
	memset(&nwid, 0, sizeof(nwid));
	nwid.i_len = (u_int8_t)nl;
	memcpy(nwid.i_nwid, name, (size_t)nl);

	memset(&psk, 0, sizeof(psk));
	strlcpy(psk.i_name, argv[1], sizeof(psk.i_name));
	if (pl > 0) {
		if (pkcs5_pbkdf2(pass, (size_t)pl, (u_int8_t *)name, (size_t)nl,
		    psk.i_psk, sizeof(psk.i_psk), 4096) != 0) {
			explicit_bzero(&nwid, sizeof(nwid));
			explicit_bzero(&psk, sizeof(psk));
			return fail("pbkdf2", 1);
		}
		psk.i_enabled = 1;
	}
	wipe();

	if ((s = socket(AF_INET, SOCK_DGRAM, 0)) < 0) {
		explicit_bzero(&nwid, sizeof(nwid));
		explicit_bzero(&psk, sizeof(psk));
		return fail("socket", 1);
	}

	memset(&ifr, 0, sizeof(ifr));
	strlcpy(ifr.ifr_name, argv[1], sizeof(ifr.ifr_name));
	ifr.ifr_data = (caddr_t)&nwid;
	if (ioctl(s, SIOCS80211NWID, (caddr_t)&ifr) < 0) {
		explicit_bzero(&nwid, sizeof(nwid));
		explicit_bzero(&psk, sizeof(psk));
		close(s);
		return fail("SIOCS80211NWID", 1);
	}
	explicit_bzero(&nwid, sizeof(nwid));

	if (ioctl(s, SIOCS80211WPAPSK, (caddr_t)&psk) < 0) {
		explicit_bzero(&psk, sizeof(psk));
		close(s);
		return fail("SIOCS80211WPAPSK", 1);
	}
	explicit_bzero(&psk, sizeof(psk));

	/* as ifconfig's setifwpakey: WPA on with a key, off without */
	memset(&wpa, 0, sizeof(wpa));
	strlcpy(wpa.i_name, argv[1], sizeof(wpa.i_name));
	if (ioctl(s, SIOCG80211WPAPARMS, (caddr_t)&wpa) < 0) {
		close(s);
		return fail("SIOCG80211WPAPARMS", 1);
	}
	wpa.i_enabled = pl > 0;
	if (ioctl(s, SIOCS80211WPAPARMS, (caddr_t)&wpa) < 0) {
		close(s);
		return fail("SIOCS80211WPAPARMS", 1);
	}

	memset(&ifr, 0, sizeof(ifr));
	strlcpy(ifr.ifr_name, argv[1], sizeof(ifr.ifr_name));
	if (ioctl(s, SIOCGIFFLAGS, (caddr_t)&ifr) < 0) {
		close(s);
		return fail("SIOCGIFFLAGS", 1);
	}
	ifr.ifr_flags |= IFF_UP;
	if (ioctl(s, SIOCSIFFLAGS, (caddr_t)&ifr) < 0) {
		close(s);
		return fail("SIOCSIFFLAGS", 1);
	}
	close(s);
	printf("WIFI-KEY ok %s %s\n", argv[1], pl > 0 ? "wpa" : "open");
	return 0;
}
