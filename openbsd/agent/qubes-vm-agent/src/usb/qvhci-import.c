/*
 * qvhci-import (OpenBSD): frontend side of qvm-usb attach (Development lab, 2026-12-11).
 * Local end of `qrexec-client-vm BACKEND qubes.USB+BUSID`: stdin/stdout reach the backend's usb-export.
 * Reads "<devid> <speed>\n", plugs the device into qvhci(4) (/dev/qvhci), then relays:
 *   thread: requests from /dev/qvhci -> USBIP CMD_SUBMIT on stdout
 *   main:   USBIP RET_SUBMIT from stdin -> completions written to /dev/qvhci
 * EOF on stdin or SIGTERM -> unplug, exit. usage: qvhci-import STATEFILE
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#include <arpa/inet.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>
#include "qvhcivar.h"

#define USBIP_CMD_SUBMIT 1
#define USBIP_RET_SUBMIT 3
#define USBIP_RET_UNLINK 4
#define URB_DIR_IN 0x0200

struct usbip_hdr {
	uint32_t command, seqnum, devid, direction, ep;
	union {
		struct { uint32_t flags; int32_t len, start_frame, npackets, interval; uint8_t setup[8]; } cmd;
		struct { int32_t status, actual, start_frame, npackets, error_count; uint8_t pad[8]; } ret;
	} u;
} __attribute__((packed));

#define NPEND 256
static struct { uint32_t seq, id, dir; int used, device_desc; } pend[NPEND];
static pthread_mutex_t mtx = PTHREAD_MUTEX_INITIALIZER;
static int devfd = -1;
static const char *statef;
static uint32_t gdevid;
static int superspeed;

/* qvhci is a USB 2 high-speed bus. SuperSpeed encodes endpoint zero's
 * packet size as an exponent. Present the high-speed control packet size
 * on both the eight-byte probe and the full device descriptor read.
 * The backend still manages packetization on the physical bus. */
static void
adapt_device_desc(uint8_t *data, size_t len)
{
	if (len >= 8 && data[0] == 18 && data[1] == 1 &&
	    data[3] == 3 && data[7] == 9)
		data[7] = 64;
}

static void
onsig(int s)
{
	(void)s;
	if (devfd >= 0)
		ioctl(devfd, QVHCI_DETACH);
	if (statef)
		unlink(statef);
	_exit(0);
}

static int
readn(int fd, void *buf, size_t n)
{
	size_t got = 0;
	ssize_t r;

	while (got < n) {
		r = read(fd, (char *)buf + got, n - got);
		if (r == 0)
			return (0);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		got += r;
	}
	return (1);
}

static int
writen(int fd, const void *buf, size_t n)
{
	size_t done = 0;
	ssize_t r;

	while (done < n) {
		r = write(fd, (const char *)buf + done, n - done);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		done += r;
	}
	return (0);
}

static void *
reqloop(void *arg)
{
	static uint8_t rbuf[sizeof(struct qvhci_req) + QVHCI_MAXLEN];
	struct qvhci_req *rq = (struct qvhci_req *)rbuf;
	struct usbip_hdr h;
	uint32_t seq = 0;
	ssize_t r;
	int i;

	(void)arg;
	for (;;) {
		r = read(devfd, rbuf, sizeof(rbuf));
		if (r < 0 && (errno == EINTR || errno == EAGAIN))
			continue;
		if (r < (ssize_t)sizeof(*rq) || rq->magic != QVHCI_MAGIC) {
			syslog(LOG_ERR, "device read: %zd", r);
			break;
		}
		pthread_mutex_lock(&mtx);
		for (i = 0; i < NPEND && pend[i].used; i++)
			;
		if (i == NPEND) {
			pthread_mutex_unlock(&mtx);
			syslog(LOG_ERR, "too many requests in flight");
			break;
		}
		pend[i].device_desc = superspeed && rq->dir && rq->ep == 0 &&
		    rq->setup[0] == 0x80 && rq->setup[1] == 6 &&
		    rq->setup[2] == 0 && rq->setup[3] == 1;
		pend[i].used = 1; pend[i].seq = ++seq; pend[i].id = rq->id; pend[i].dir = rq->dir;
		pthread_mutex_unlock(&mtx);
		memset(&h, 0, sizeof(h));
		h.command = htonl(USBIP_CMD_SUBMIT);
		h.seqnum = htonl(seq);
		h.devid = htonl(gdevid);
		h.direction = htonl(rq->dir);
		h.ep = htonl(rq->ep);
		h.u.cmd.flags = htonl(rq->dir ? URB_DIR_IN : 0);
		h.u.cmd.len = htonl(rq->len);
		h.u.cmd.interval = htonl(rq->interval);
		memcpy(h.u.cmd.setup, rq->setup, 8);
		if (writen(1, &h, sizeof(h)) != 0 ||
		    (!rq->dir && rq->len && writen(1, rbuf + sizeof(*rq), rq->len) != 0)) {
			syslog(LOG_ERR, "backend write failed");
			break;
		}
	}
	onsig(0);
	return (NULL);
}

int
main(int argc, char **argv)
{
	static uint8_t ibuf[sizeof(struct qvhci_rsp) + QVHCI_MAXLEN];
	struct qvhci_rsp *rs = (struct qvhci_rsp *)ibuf;
	struct usbip_hdr h;
	char line[128], spd[32], c;
	unsigned long devid;
	size_t i;
	int speed, k;
	pthread_t t;
	FILE *f;

	openlog("qvhci-import", LOG_PID, LOG_USER);
	if (argc < 2)
		errx(2, "usage: qvhci-import STATEFILE");
	statef = argv[1];
	for (i = 0; i + 1 < sizeof(line); i++) {
		if (readn(0, &c, 1) != 1)
			errx(1, "no device info from the backend");
		if (c == '\n')
			break;
		line[i] = c;
	}
	line[i] = 0;
	if (sscanf(line, "%lu %31s", &devid, spd) != 2 || devid >= 4294967296UL)
		errx(1, "bad device info \"%s\"", line);
	gdevid = (uint32_t)devid;
	if (strcmp(spd, "1.5") == 0) speed = QVHCI_SPEED_LOW;
	else if (strcmp(spd, "12") == 0) speed = QVHCI_SPEED_FULL;
	else if (strcmp(spd, "480") == 0 || strcmp(spd, "53.3-480") == 0) speed = QVHCI_SPEED_HIGH;
	else if (strcmp(spd, "5000") == 0 || strcmp(spd, "10000") == 0 || strcmp(spd, "20000") == 0) {
		superspeed = 1;
		speed = QVHCI_SPEED_HIGH;
	} else
		errx(1, "bad speed \"%s\"", spd);
	if ((devfd = open("/dev/qvhci", O_RDWR)) < 0)
		err(1, "/dev/qvhci");
	signal(SIGTERM, onsig);
	signal(SIGINT, onsig);
	signal(SIGPIPE, SIG_IGN);
	if (ioctl(devfd, QVHCI_ATTACH, &speed) != 0)
		err(1, "QVHCI_ATTACH");
	if ((f = fopen(statef, "w")) != NULL) {
		fprintf(f, "%d\n", (int)getpid());
		fclose(f);
	}
	syslog(LOG_INFO, "attached devid %lu speed %s", devid, spd);
	/* v2: qubes.USBAttach waits for the state file written above (no SIGHUP) */
	if (pthread_create(&t, NULL, reqloop, NULL) != 0)
		err(1, "pthread_create");
	for (;;) {
		if (readn(0, &h, sizeof(h)) != 1) {
			syslog(LOG_INFO, "backend closed the connection");
			break;
		}
		if (ntohl(h.command) == USBIP_RET_UNLINK)
			continue;
		if (ntohl(h.command) != USBIP_RET_SUBMIT) {
			syslog(LOG_ERR, "unexpected USBIP command %u", ntohl(h.command));
			break;
		}
		{
			uint32_t s = ntohl(h.seqnum), id = 0, dir = 0;
			int32_t act = (int32_t)ntohl(h.u.ret.actual);
			int found = 0, device_desc = 0;

			pthread_mutex_lock(&mtx);
			for (k = 0; k < NPEND; k++)
				if (pend[k].used && pend[k].seq == s) {
					device_desc = pend[k].device_desc;
					id = pend[k].id; dir = pend[k].dir; pend[k].used = 0; found = 1;
					break;
				}
			pthread_mutex_unlock(&mtx);
			if (!found || act < 0 || act > QVHCI_MAXLEN || (int32_t)ntohl(h.u.ret.npackets) > 0) {
				syslog(LOG_ERR, "bad RET_SUBMIT seq %u actual %d", s, act);
				break;
			}
			rs->magic = QVHCI_MAGIC;
			rs->id = id;
			rs->status = (int32_t)ntohl(h.u.ret.status);
			rs->actual = 0;
			if (dir && act > 0) {
				if (readn(0, ibuf + sizeof(*rs), act) != 1)
					break;
				if (device_desc && rs->status == 0)
					adapt_device_desc(ibuf + sizeof(*rs), act);
				rs->actual = act;
			}
			if (write(devfd, ibuf, sizeof(*rs) + rs->actual) < 0)
				syslog(LOG_WARNING, "completion %u: %m", id);
		}
	}
	onsig(0);
	return (0);
}
