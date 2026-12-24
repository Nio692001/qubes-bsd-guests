/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD net80211/ieee80211_ioctl.h for portable qubes-wifi-key.c fuzzing. */
#ifndef FUZZ_MOCK_NET80211_IOCTL_H
#define FUZZ_MOCK_NET80211_IOCTL_H

#include <stdint.h>
#include <net/if.h>
#include <net80211/ieee80211.h>

#define SIOCS80211NWID     0x800069e6UL
#define SIOCS80211WPAPSK   0x800069f5UL
#define SIOCG80211WPAPARMS 0xc00069f7UL
#define SIOCS80211WPAPARMS 0x800069f6UL

struct ieee80211_nwid {
	uint8_t i_len;
	uint8_t i_nwid[IEEE80211_NWID_LEN];
};

struct ieee80211_wpapsk {
	char    i_name[IFNAMSIZ];
	int     i_enabled;
	uint8_t i_psk[32];
};

struct ieee80211_wpaparams {
	char         i_name[IFNAMSIZ];
	int          i_enabled;
	unsigned int i_protos;
	unsigned int i_akms;
	unsigned int i_ciphers;
	unsigned int i_groupcipher;
};

#endif /* FUZZ_MOCK_NET80211_IOCTL_H */
