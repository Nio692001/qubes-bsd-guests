/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD net80211/ieee80211.h for portable qubes-wifi-key.c fuzzing. */
#ifndef FUZZ_MOCK_NET80211_IEEE80211_H
#define FUZZ_MOCK_NET80211_IEEE80211_H

#include <stdint.h>

#ifndef IEEE80211_NWID_LEN
#define IEEE80211_NWID_LEN 32
#endif

#endif /* FUZZ_MOCK_NET80211_IEEE80211_H */
