#include <assert.h>
#define main controller_main
#include "qubes-network-control.c"
#undef main
int
main(void)
{
	struct result r = {0};
	struct ieee80211req_scan_result node = {
		.isr_len = sizeof(node)+4, .isr_ie_off = sizeof(node),
		.isr_ssid_len = 4, .isr_capinfo = IEEE80211_CAPINFO_PRIVACY
	};
	unsigned char buf[sizeof(node)+4];
	memcpy(buf, &node, sizeof(node));
	memcpy(buf+sizeof(node), "test", 4);
	parse_nodes(&r, buf, sizeof(buf)-1);
	assert(!r.count);
	parse_nodes(&r, buf, sizeof(buf));
	parse_nodes(&r, buf, sizeof(buf));
	assert(r.count == 1 && r.nets[0].locked && !strcmp(r.nets[0].ssid, "test"));
	assert(!physical("xn0", IFM_ETHER) && !physical("vtnet0", IFM_ETHER));
	assert(!physical("ng0", IFM_ETHER) && physical("nge0", IFM_ETHER));
	assert(physical("wlan0", IFM_IEEE80211));
	puts("PASS FreeBSD scan records and virtual adapter exclusions");

	/* Never ask an associated, non-background-scanning card to scan. */
	assert(scan_flags(0, 0) & IEEE80211_IOC_SCAN_ACTIVE);
	assert(!(scan_flags(0, 1) & IEEE80211_IOC_SCAN_BGSCAN));
	assert(scan_flags(1, 0) == 0);
	assert(scan_flags(1, 1) & IEEE80211_IOC_SCAN_BGSCAN);
	puts("PASS no foreground scan while associated");

	assert(wpa_line("wpa_state=COMPLETED\n") == WPA_COMPLETED);
	assert(wpa_line("wpa_state=4WAY_HANDSHAKE\n") == WPA_HANDSHAKE);
	assert(wpa_line("wpa_state=SCANNING\n") == WPA_SEARCHING);
	assert(wpa_line("ssid=wpa_state=COMPLETED\n") == WPA_UNKNOWN);
	assert(wpa_line("wpa_state=COMPLETEDX\n") == WPA_UNKNOWN);
	/* Wrong passphrase: handshake, back to scanning, twice. */
	struct authwatch w = {0};
	enum wpa wrong[] = {WPA_SEARCHING, WPA_HANDSHAKE, WPA_HANDSHAKE, WPA_SEARCHING,
	    WPA_SEARCHING, WPA_HANDSHAKE, WPA_SEARCHING};
	int i, step = AUTH_WAIT;
	for (i = 0; i < 7 && step == AUTH_WAIT; i++) step = auth_step(&w, wrong[i]);
	assert(step == AUTH_REFUSED && i == 7);
	/* One failed handshake, then success: not refused. */
	struct authwatch v = {0};
	enum wpa flaky[] = {WPA_HANDSHAKE, WPA_SEARCHING, WPA_HANDSHAKE, WPA_COMPLETED};
	for (i = 0, step = AUTH_WAIT; i < 4 && step == AUTH_WAIT; i++) step = auth_step(&v, flaky[i]);
	assert(step == AUTH_DONE);
	/* Searching without any handshake (open network, slow AP) never refuses. */
	struct authwatch u = {0};
	for (i = 0, step = AUTH_WAIT; i < 50; i++) step = auth_step(&u, WPA_SEARCHING);
	assert(step == AUTH_WAIT);
	puts("PASS wrong passphrase is reported after two failed handshakes");
	return 0;
}
