/*
 * meminfo-writer: report this qube's used memory to dom0's qmemman (FreeBSD, 2026-12-11).
 *
 * dom0 (qubesd, when the qube's maxmem > 0) makes /local/domain/<id>/memory/meminfo writable by the
 * qube and sets /qubes-service/meminfo-writer in qubesdb. qmemman reads the key as a decimal number
 * of KiB in use and sets memory/target from it; the kernel's xenballoon(4) follows memory/target.
 *
 * Interface behaviour as in qubes-linux-utils qmemman/meminfo-writer.c (read as documentation only,
 * no code taken): one decimal KiB value, written when it moved more than THRESHOLD KiB (or half of it
 * while growing above 10/13 of the total), polled every DELAY microseconds.
 *
 * Used = balloon's current allocation - free - inactive (clean, reclaimable) - ZFS ARC above its
 * minimum + swap in use. The total is dev.xen.balloon.current (what Xen gives us now), not
 * v_page_count: pages the balloon handed back stay in the VM's page count as wired.
 *
 * usage: meminfo-writer [-1] THRESHOLD_KB DELAY_US
 * Named as the Linux binary (meminfo-writer): the FreeBSD process name keeps 19 characters.
 *   -1  compute and write once, print the value, exit (for tests)
 * Runs in the foreground (rc.d puts it under daemon(8)). Needs XENSTORED_PATH or /dev/xen/xenstore.
 */
#include <sys/types.h>
#include <sys/sysctl.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <kvm.h>
#include <limits.h>
#include <paths.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>
#include <xenstore.h>

#define MEMINFO_MAX_DELAY_US	60000000L	/* 60 s upper bound */
#define MEMINFO_USLEEP_CHUNK	500000L		/* < 1s per usleep() call */

static u_long pagekb;

static int
parse_pos_long(const char *s, long maxval, long *out)
{
	char *end;
	long v;

	if (s == NULL || s[0] < '0' || s[0] > '9')
		return (-1);
	errno = 0;
	v = strtol(s, &end, 10);
	if (errno != 0 || end == s || *end != '\0' || v <= 0 || v > maxval)
		return (-1);
	*out = v;
	return (0);
}

static void
sleep_us(long delay)
{
	long rem = delay;

	while (rem > 0) {
		useconds_t step = rem > MEMINFO_USLEEP_CHUNK ?
		    (useconds_t)MEMINFO_USLEEP_CHUNK : (useconds_t)rem;
		(void)usleep(step);
		rem -= (long)step;
	}
}

static int
sysctl_ul(const char *name, u_long *v)
{
	union {
		u_long ul;
		uint64_t u64;
		u_int u32;
	} buf;
	size_t len = sizeof(buf);

	memset(&buf, 0, sizeof(buf));
	if (sysctlbyname(name, &buf, &len, NULL, 0) != 0)
		return (-1);
	if (len == sizeof(buf.ul)) {
		*v = buf.ul;
		return (0);
	}
	if (len == sizeof(buf.u64)) {
		*v = (u_long)buf.u64;
		return (0);
	}
	if (len == sizeof(buf.u32)) {
		*v = buf.u32;
		return (0);
	}
	return (-1);
}

static long long
swap_used_kb(kvm_t *kd)
{
	struct kvm_swap ks[1];

	if (kd == NULL || kvm_getswapinfo(kd, ks, 1, 0) < 0 || ks[0].ksw_used < 0)
		return (0);
	return ((long long)ks[0].ksw_used * (long long)pagekb);
}

/* Used KiB (>= 0), or -1 if the counters could not be read. */
static long long
used_kb(kvm_t *kd, long long *totalp)
{
	u_long cur1, cur2, freep, inact, pages, arc, arcmin;
	long long total, used;
	int tries;

	for (tries = 0; tries < 4; tries++) {
		if (sysctl_ul("dev.xen.balloon.current", &cur1) != 0)
			cur1 = 0;
		if (sysctl_ul("vm.stats.vm.v_free_count", &freep) != 0 ||
		    sysctl_ul("vm.stats.vm.v_inactive_count", &inact) != 0 ||
		    sysctl_ul("vm.stats.vm.v_page_count", &pages) != 0)
			return (-1);
		if (sysctl_ul("dev.xen.balloon.current", &cur2) != 0)
			cur2 = 0;
		if (cur1 == cur2)	/* balloon did not move while we read */
			break;
	}
	total = (long long)(cur2 ? cur2 : pages) * (long long)pagekb;
	used = total - ((long long)freep + (long long)inact) * (long long)pagekb;
	if (sysctl_ul("kstat.zfs.misc.arcstats.size", &arc) == 0 &&
	    sysctl_ul("kstat.zfs.misc.arcstats.c_min", &arcmin) == 0 && arc > arcmin)
		used -= (long long)((arc - arcmin) / 1024);
	used += swap_used_kb(kd);
	if (totalp)
		*totalp = total;
	return (used < 0 ? 0 : used);
}

int
main(int argc, char **argv)
{
	struct xs_handle *xs;
	kvm_t *kd;
	char errbuf[_POSIX2_LINE_MAX], buf[32];
	long long used, prev = 0, diff, total;
	long threshold, delay, ps;
	int once = 0, have_prev = 0;

	if (argc > 1 && strcmp(argv[1], "-1") == 0) {
		once = 1;
		argc--;
		argv++;
	}
	if (argc != 3)
		errx(2, "usage: meminfo-writer [-1] THRESHOLD_KB DELAY_US");
	if (parse_pos_long(argv[1], LONG_MAX / 2, &threshold) != 0 ||
	    parse_pos_long(argv[2], MEMINFO_MAX_DELAY_US, &delay) != 0)
		errx(2, "THRESHOLD_KB and DELAY_US must be valid positive integers");
	ps = getpagesize();
	if (ps < 1024)
		errx(1, "invalid page size");
	pagekb = (u_long)ps / 1024;

	openlog("meminfo-writer", LOG_PID, LOG_DAEMON);
	kd = kvm_openfiles(NULL, _PATH_DEVNULL, NULL, O_RDONLY, errbuf);
	if (kd == NULL)
		syslog(LOG_WARNING, "kvm_openfiles: %s (swap not counted)", errbuf);
	xs = xs_open(0);
	if (xs == NULL)
		err(1, "xs_open");

	for (;;) {
		used = used_kb(kd, &total);
		if (used >= 0) {
			diff = used - prev;
			if (diff < 0)
				diff = -diff;
			if (once || !have_prev || diff > threshold ||
			    (used > prev && used / 10 > (total + 12) / 13 && diff > threshold / 2)) {
				snprintf(buf, sizeof(buf), "%lld", used);
				if (!xs_write(xs, XBT_NULL, "memory/meminfo", buf, (unsigned int)strlen(buf))) {
					syslog(LOG_ERR, "xenstore write memory/meminfo failed");
					err(1, "xs_write memory/meminfo");
				}
				prev = used;
				have_prev = 1;
				if (once) {
					printf("%s\n", buf);
					break;
				}
			}
		} else if (once)
			errx(1, "counters unreadable");
		sleep_us(delay);
	}
	xs_close(xs);
	return (0);
}
