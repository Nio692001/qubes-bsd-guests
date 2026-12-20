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
	assert(physical("wlan0", IFM_IEEE80211));
	puts("PASS FreeBSD scan records and virtual adapter exclusions");

	/* Never ask an associated, non-background-scanning card to scan. */
	assert(scan_flags(0, 0) & IEEE80211_IOC_SCAN_ACTIVE);
	assert(!(scan_flags(0, 1) & IEEE80211_IOC_SCAN_BGSCAN));
	assert(scan_flags(1, 0) == 0);
	assert(scan_flags(1, 1) & IEEE80211_IOC_SCAN_BGSCAN);
	puts("PASS no foreground scan while associated");

	return 0;
}
