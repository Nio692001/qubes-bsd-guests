/*
 * qvhci-import: frontend side of qvm-usb attach for FreeBSD guests (2026-12-11).
 * Run by qubes.USBAttach as the local end of `qrexec-client-vm BACKEND qubes.USB+BUSID`:
 * stdin/stdout are the stream to the backend's usb-export (Linux usbip-host).
 *   1. read "<devid> <speed>\n" from the backend;
 *   2. open /dev/qvhci (kldload qvhci first), QVHCI_ATTACH at that speed;
 *   3. relay: requests read from /dev/qvhci -> USBIP CMD_SUBMIT on stdout;
 *      USBIP RET_SUBMIT from stdin -> completions written to /dev/qvhci;
 *   4. stdin EOF or SIGTERM/SIGINT -> QVHCI_DETACH, exit.
 * 0.1.3.11 (OPNsense): before 2., when a USB policy denies classes (usbpolicy.h), the device and
 * configuration descriptors are read over the stream (GET_DESCRIPTOR on ep0) and a denied device (e.g. any HID
 * interface) is refused: logged with VID:PID, exit 3, never attached to this qube's USB stack.
 * usage: qvhci-import STATEFILE   (writes its pid there for qubes.USBDetach;
 * qubes.USBAttach returns once that file exists)
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#include <arpa/inet.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>
#include "qvhci.h"
#include "usbpolicy.h"

#define	USBIP_CMD_SUBMIT 1
#define	USBIP_CMD_UNLINK 2
#define	USBIP_RET_SUBMIT 3
#define	USBIP_RET_UNLINK 4
#define	URB_DIR_IN 0x0200

struct usbip_hdr {		/* 48 bytes, big-endian */
	uint32_t command, seqnum, devid, direction, ep;
	union {
		struct { uint32_t flags; int32_t len, start_frame, npackets, interval; uint8_t setup[8]; } cmd;
		struct { int32_t status, actual, start_frame, npackets, error_count; uint8_t pad[8]; } ret;
	} u;
} __attribute__((packed));

#define	NPEND 256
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

static struct { uint32_t seq, id, dir; int used, device_desc; } pend[NPEND];
static volatile sig_atomic_t stop;
static int devfd = -1;

static void onsig(int s) { (void)s; stop = 1; }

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
			if (errno == EINTR) {
				if (stop)
					return (-1);
				continue;
			}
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

static int
readline(int fd, char *buf, size_t max)
{
	size_t i = 0;
	char c;

	while (i + 1 < max) {
		if (readn(fd, &c, 1) != 1)
			return (-1);
		if (c == '\n')
			break;
		buf[i++] = c;
	}
	buf[i] = 0;
	return (0);
}

/* one control IN transfer on ep0 over the USBIP stream, before the device is attached (0.1.3.11) */
static int
ctrl_in(unsigned long devid, uint32_t seq, uint8_t type, uint8_t idx, uint16_t len, uint8_t *buf, int32_t *got)
{
	struct usbip_hdr h;
	int32_t act;

	memset(&h, 0, sizeof(h));
	h.command = htonl(USBIP_CMD_SUBMIT);
	h.seqnum = htonl(seq);
	h.devid = htonl((uint32_t)devid);
	h.direction = htonl(1);
	h.ep = htonl(0);
	h.u.cmd.flags = htonl(URB_DIR_IN);
	h.u.cmd.len = htonl(len);
	h.u.cmd.setup[0] = 0x80; h.u.cmd.setup[1] = 6;		/* GET_DESCRIPTOR */
	h.u.cmd.setup[2] = idx; h.u.cmd.setup[3] = type;
	h.u.cmd.setup[6] = len & 0xff; h.u.cmd.setup[7] = len >> 8;
	if (writen(1, &h, sizeof(h)) != 0 || readn(0, &h, sizeof(h)) != 1)
		return (-1);
	if (ntohl(h.command) != USBIP_RET_SUBMIT || ntohl(h.seqnum) != seq)
		return (-1);
	act = (int32_t)ntohl(h.u.ret.actual);
	if (act < 0 || act > len || (act > 0 && readn(0, buf, act) != 1))
		return (-1);
	*got = act;
	return ((int32_t)ntohl(h.u.ret.status) == 0 ? 0 : -1);
}

int
main(int argc, char **argv)
{
	static uint8_t rbuf[sizeof(struct qvhci_req) + QVHCI_MAXLEN];
	static uint8_t ibuf[sizeof(struct qvhci_rsp) + QVHCI_MAXLEN];
	struct qvhci_req *rq = (struct qvhci_req *)rbuf;
	struct qvhci_rsp *rs = (struct qvhci_rsp *)ibuf;
	struct usbip_hdr h;
	struct pollfd pf[2];
	char line[128], spd[32];
	unsigned long devid;
	uint32_t seq = 0;
	int speed, i, n, superspeed = 0;
	ssize_t r;
	FILE *f;

	openlog("qvhci-import", LOG_PID, LOG_USER);
	if (argc < 2)
		errx(2, "usage: qvhci-import STATEFILE");
	if (readline(0, line, sizeof(line)) != 0 || sscanf(line, "%lu %31s", &devid, spd) != 2)
		errx(1, "no device info from the backend (connection failed?)");
	if (devid >= 4294967296UL)
		errx(1, "bad devid");
	if (strcmp(spd, "1.5") == 0) speed = QVHCI_SPEED_LOW;
	else if (strcmp(spd, "12") == 0) speed = QVHCI_SPEED_FULL;
	else if (strcmp(spd, "480") == 0 || strcmp(spd, "53.3-480") == 0) speed = QVHCI_SPEED_HIGH;
	else if (strcmp(spd, "5000") == 0 || strcmp(spd, "10000") == 0 || strcmp(spd, "20000") == 0) {
		superspeed = 1;
		speed = QVHCI_SPEED_HIGH;	/* no USB 3 root hub yet: offered as high speed */
		syslog(LOG_WARNING, "USB 3 device (%s) offered at high speed", spd);
	} else
		errx(1, "bad speed \"%s\"", spd);

	/* 0.1.3.11: the USB policy (usbpolicy.h), checked before the device reaches this qube's USB stack */
	{
		static uint8_t dev[18], cbuf[8][4096];
		const uint8_t *cfg[8];
		size_t clen[8];
		uint8_t deny[256];
		char warn[256], why[160];
		const char *pol;
		int32_t got;
		int c, nc, any = 0;

		pol = usbpolicy_load(USBPOLICY_FILE, USBPOLICY_DEFAULT, deny, warn, sizeof(warn));
		if (warn[0])
			syslog(LOG_WARNING, "%s", warn);
		for (c = 0; c < 256; c++)
			any |= deny[c];
		if (pol != NULL && any) {
			if (ctrl_in(devid, ++seq, 1, 0, 18, dev, &got) != 0 || got < 18)
				errx(3, "refused: could not read the device descriptor (policy %s)", pol);
			nc = dev[17] > 8 ? 8 : dev[17];
			for (c = 0; c < nc; c++) {
				if (ctrl_in(devid, ++seq, 2, c, 9, cbuf[c], &got) != 0 || got < 9)
					errx(3, "refused: could not read configuration %d (policy %s)", c, pol);
				clen[c] = cbuf[c][2] | cbuf[c][3] << 8;
				if (clen[c] > sizeof(cbuf[c]))
					clen[c] = sizeof(cbuf[c]);
				if (ctrl_in(devid, ++seq, 2, c, clen[c], cbuf[c], &got) != 0)
					errx(3, "refused: could not read configuration %d (policy %s)", c, pol);
				clen[c] = got;
				cfg[c] = cbuf[c];
			}
			if (usbpolicy_check(deny, dev, sizeof(dev), cfg, clen, nc, why, sizeof(why)) != 0) {
				syslog(LOG_WARNING, "refused %04x:%04x (%s; policy %s)", dev[8] | dev[9] << 8,
				    dev[10] | dev[11] << 8, why, pol);
				errx(3, "refused %04x:%04x: %s (policy %s)", dev[8] | dev[9] << 8, dev[10] | dev[11] << 8,
				    why, pol);
			}
			syslog(LOG_INFO, "allowed %04x:%04x (policy %s)", dev[8] | dev[9] << 8, dev[10] | dev[11] << 8, pol);
		}
	}
	devfd = open("/dev/qvhci", O_RDWR);
	if (devfd < 0) {
		system("kldload -n qvhci >/dev/null 2>&1");
		devfd = open("/dev/qvhci", O_RDWR);
	}
	if (devfd < 0)
		err(1, "/dev/qvhci");
	signal(SIGTERM, onsig);
	signal(SIGINT, onsig);
	signal(SIGPIPE, SIG_IGN);
	if (ioctl(devfd, QVHCI_ATTACH, &speed) != 0)
		err(1, "QVHCI_ATTACH");
	if ((f = fopen(argv[1], "w")) != NULL) {
		fprintf(f, "%d\n", (int)getpid());
		fclose(f);
	}
	syslog(LOG_INFO, "attached devid %lu speed %s", devid, spd);
	/* v2: qubes.USBAttach waits for the state file written above (no SIGHUP) */

	pf[0].fd = 0; pf[0].events = POLLIN;
	pf[1].fd = devfd; pf[1].events = POLLIN;
	while (!stop) {
		if (poll(pf, 2, 1000) < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		if (pf[1].revents & POLLIN) {
			r = read(devfd, rbuf, sizeof(rbuf));
			if (r >= (ssize_t)sizeof(*rq) && rq->magic == QVHCI_MAGIC) {
				for (i = 0; i < NPEND && pend[i].used; i++)
					;
				if (i == NPEND) {
					syslog(LOG_ERR, "too many requests in flight");
					break;
				}
				pend[i].device_desc = superspeed && rq->dir && rq->ep == 0 &&
				    rq->setup[0] == 0x80 && rq->setup[1] == 6 &&
				    rq->setup[2] == 0 && rq->setup[3] == 1;
				pend[i].used = 1; pend[i].seq = ++seq; pend[i].id = rq->id; pend[i].dir = rq->dir;
				memset(&h, 0, sizeof(h));
				h.command = htonl(USBIP_CMD_SUBMIT);
				h.seqnum = htonl(seq);
				h.devid = htonl((uint32_t)devid);
				h.direction = htonl(rq->dir);
				h.ep = htonl(rq->ep);
				h.u.cmd.flags = htonl(rq->dir ? URB_DIR_IN : 0);
				h.u.cmd.len = htonl(rq->len);
				h.u.cmd.npackets = htonl(0);
				h.u.cmd.interval = htonl(rq->interval);
				memcpy(h.u.cmd.setup, rq->setup, 8);
				if (writen(1, &h, sizeof(h)) != 0 ||
				    (!rq->dir && rq->len && writen(1, rbuf + sizeof(*rq), rq->len) != 0)) {
					syslog(LOG_ERR, "backend write failed");
					break;
				}
			}
		}
		if (pf[0].revents & (POLLIN | POLLHUP)) {
			if ((n = readn(0, &h, sizeof(h))) != 1) {
				syslog(LOG_INFO, "backend closed the connection");
				break;
			}
			if (ntohl(h.command) == USBIP_RET_SUBMIT) {
				uint32_t s = ntohl(h.seqnum);
				int32_t act = (int32_t)ntohl(h.u.ret.actual);
				int32_t np = (int32_t)ntohl(h.u.ret.npackets);
				for (i = 0; i < NPEND && !(pend[i].used && pend[i].seq == s); i++)
					;
				if (act < 0 || act > QVHCI_MAXLEN) {
					syslog(LOG_ERR, "bad actual length %d", act);
					break;
				}
				rs->magic = QVHCI_MAGIC;
				rs->status = (int32_t)ntohl(h.u.ret.status);
				rs->actual = 0;
				if (i < NPEND && pend[i].dir && act > 0) {
					if (readn(0, ibuf + sizeof(*rs), act) != 1)
						break;
					if (pend[i].device_desc && rs->status == 0)
						adapt_device_desc(ibuf + sizeof(*rs), act);
					rs->actual = act;
				} else if (i == NPEND && act > 0) {
					/* unknown seqnum: cannot know the direction; give up rather than desync */
					syslog(LOG_ERR, "RET_SUBMIT for unknown seq %u", s);
					break;
				} else if (i < NPEND && !pend[i].dir) {
					rs->actual = 0;	/* OUT: the kernel counts what it sent */
				}
				if (np > 0) {
					/* iso descriptors: not requested, so not expected */
					syslog(LOG_ERR, "unexpected iso packets");
					break;
				}
				if (i < NPEND) {
					rs->id = pend[i].id;
					pend[i].used = 0;
					if (write(devfd, ibuf, sizeof(*rs) + rs->actual) < 0)
						syslog(LOG_WARNING, "completion %u: %m", rs->id);
				}
			} else if (ntohl(h.command) == USBIP_RET_UNLINK) {
				/* nothing to do: no unlinks are sent */
			} else {
				syslog(LOG_ERR, "unexpected USBIP command %u", ntohl(h.command));
				break;
			}
		}
	}
	ioctl(devfd, QVHCI_DETACH);
	close(devfd);
	unlink(argv[1]);
	syslog(LOG_INFO, "detached");
	return (0);
}
