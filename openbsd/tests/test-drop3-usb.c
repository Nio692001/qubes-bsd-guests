/* Compile with -pthread on each native builder. */
#include <assert.h>
#define main bridge_main
#ifdef __FreeBSD__
#include "../../freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/qvhci-import.c"
#else
#include "../agent/qubes-vm-agent/src/usb/qvhci-import.c"
#endif
#undef main
int
main(void)
{
	uint8_t desc[18] = {18, 1, 0, 3, 0, 0, 0, 9};
	adapt_device_desc(desc, 7);
	assert(desc[7] == 9);
	adapt_device_desc(desc, 8);
	assert(desc[7] == 64);
	desc[7] = 9;
	adapt_device_desc(desc, sizeof(desc));
	assert(desc[7] == 64);
	desc[7] = 9;
	desc[3] = 2;
	adapt_device_desc(desc, sizeof(desc));
	assert(desc[7] == 9);
	desc[3] = 3;
	desc[1] = 2;
	adapt_device_desc(desc, sizeof(desc));
	assert(desc[7] == 9);
	puts("PASS USB 3 device descriptor adaptation");
	return 0;
}
