/*
 * qvhci-import (OpenBSD): frontend side of qvm-usb attach (Development lab, 2026-12-11).
 * Local end of `qrexec-client-vm BACKEND qubes.USB+BUSID`: stdin/stdout reach the backend's usb-export.
 * Reads "<devid> <speed>\n", plugs the device into qvhci(4) (/dev/qvhci), then relays:
 *   thread: requests from /dev/qvhci -> USBIP CMD_SUBMIT on stdout
 *   main:   USBIP RET_SUBMIT from stdin -> completions written to /dev/qvhci
 * EOF on stdin or SIGTERM -> bounded detach and single-cleanup exit. usage: qvhci-import STATEFILE
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#include <arpa/inet.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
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
#define USBIP_CMD_UNLINK 2
#define USBIP_RET_SUBMIT 3
#define USBIP_RET_UNLINK 4
#define URB_DIR_IN 0x0200
#define QVHCI_DIR_CANCEL 2U

struct usbip_hdr {
	uint32_t command, seqnum, devid, direction, ep;
	union {
		struct { uint32_t flags; int32_t len, start_frame, npackets, interval; uint8_t setup[8]; } cmd;
		struct { int32_t status, actual, start_frame, npackets, error_count; uint8_t pad[8]; } ret;
		struct { uint32_t unlink_seqnum; uint8_t pad[24]; } unlink_cmd;
	} u;
} __attribute__((packed));

#define NPEND 256
struct pend_entry {
	uint32_t seq;
	uint32_t id;
	uint32_t dir;
	uint32_t req_len;
	uint32_t unlink_seq;
	int used;
	int device_desc;
	int unlinking;
};

static struct pend_entry pend[NPEND];
static pthread_mutex_t mtx = PTHREAD_MUTEX_INITIALIZER;
static volatile sig_atomic_t stop;
static volatile sig_atomic_t reqloop_done;
static int devfd = -1;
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
	stop = 1;
}

static void
install_signals(void)
{
	struct sigaction sa;

	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = onsig;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = 0;		/* no SA_RESTART so SIGTERM interrupts I/O */
	(void)sigaction(SIGTERM, &sa, NULL);
	(void)sigaction(SIGINT, &sa, NULL);
	sa.sa_handler = SIG_IGN;
	(void)sigaction(SIGPIPE, &sa, NULL);
}

static int
readn(int fd, void *buf, size_t n)
{
	size_t got = 0;
	struct pollfd pfd;
	ssize_t r;

	while (got < n) {
		if (stop)
			return (-1);
		pfd.fd = fd;
		pfd.events = POLLIN;
		pfd.revents = 0;
		r = poll(&pfd, 1, 250);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		if (r == 0)
			continue;
		r = read(fd, (char *)buf + got, n - got);
		if (r == 0)
			return (0);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		got += (size_t)r;
	}
	return (1);
}

static int
writen(int fd, const void *buf, size_t n)
{
	size_t done = 0;
	struct pollfd pfd;
	ssize_t r;

	while (done < n) {
		if (stop)
			return (-1);
		pfd.fd = fd;
		pfd.events = POLLOUT;
		pfd.revents = 0;
		r = poll(&pfd, 1, 250);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		if (r == 0)
			continue;
		if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL))
			return (-1);
		r = write(fd, (const char *)buf + done, n - done);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return (-1);
		}
		done += (size_t)r;
	}
	return (0);
}

static int
readline(int fd, char *buf, size_t max)
{
	size_t i = 0;
	char c;

	if (max < 2)
		return (-1);
	for (;;) {
		if (readn(fd, &c, 1) != 1)
			return (-1);
		if (c == '\n') {
			buf[i] = '\0';
			return (0);
		}
		if (c == '\0' || i + 1 >= max)
			return (-1);
		buf[i++] = c;
	}
}

static int
parse_banner(const char *line, unsigned long *devidp, char spd[32])
{
	const char *p = line;
	char *end;
	unsigned long v;
	size_t slen;

	if (p == NULL || *p < '0' || *p > '9')
		return (-1);
	errno = 0;
	v = strtoul(p, &end, 10);
	if (errno != 0 || end == p || v >= 4294967296UL)
		return (-1);
	if (*end != ' ')
		return (-1);
	p = end + 1;
	while (*p == ' ')
		p++;
	if (*p == '\0')
		return (-1);
	slen = strlen(p);
	if (slen >= 32)
		return (-1);
	for (size_t i = 0; i < slen; i++) {
		if (p[i] == ' ' || p[i] == '\t' || p[i] == '\r')
			return (-1);
	}
	memcpy(spd, p, slen + 1);
	*devidp = v;
	return (0);
}

static uint32_t
next_seq(uint32_t *seqp)
{
	if (++(*seqp) == 0)
		*seqp = 1;
	return (*seqp);
}

static int
write_state_file(const char *path)
{
	char tmp[PATH_MAX];
	FILE *f;
	int fd, n, e;

	n = snprintf(tmp, sizeof(tmp), "%s.tmp.%ld", path, (long)getpid());
	if (n < 0 || (size_t)n >= sizeof(tmp)) {
		errno = ENAMETOOLONG;
		return (-1);
	}
	fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
	if (fd < 0)
		return (-1);
	if ((f = fdopen(fd, "w")) == NULL) {
		e = errno;
		(void)close(fd);
		(void)unlink(tmp);
		errno = e;
		return (-1);
	}
	if (fprintf(f, "%d\n", (int)getpid()) < 0) {
		e = errno;
		(void)fclose(f);
		(void)unlink(tmp);
		errno = e;
		return (-1);
	}
	if (fclose(f) != 0) {
		e = errno;
		(void)unlink(tmp);
		errno = e;
		return (-1);
	}
	if (rename(tmp, path) != 0) {
		e = errno;
		(void)unlink(tmp);
		errno = e;
		return (-1);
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
	while (!stop) {
		r = read(devfd, rbuf, sizeof(rbuf));
		if (r < 0) {
			if (errno == EINTR) {
				if (stop)
					break;
				continue;
			}
			if (errno == EAGAIN)
				continue;
			syslog(LOG_ERR, "device read: %m");
			break;
		}
		if (r == 0)
			break;
		if (r < (ssize_t)sizeof(*rq) || rq->magic != QVHCI_MAGIC ||
		    rq->len > QVHCI_MAXLEN) {
			syslog(LOG_ERR, "malformed device request (r=%zd len=%u)",
			    r, r >= (ssize_t)sizeof(*rq) ? rq->len : 0U);
			break;
		}
		if (rq->dir == QVHCI_DIR_CANCEL) {
			uint32_t target_seq = 0, useq = 0;

			pthread_mutex_lock(&mtx);
			for (i = 0; i < NPEND; i++) {
				if (pend[i].used && pend[i].id == rq->id && !pend[i].unlinking) {
					target_seq = pend[i].seq;
					useq = next_seq(&seq);
					pend[i].unlinking = 1;
					pend[i].unlink_seq = useq;
					break;
				}
			}
			pthread_mutex_unlock(&mtx);
			if (target_seq != 0) {
				memset(&h, 0, sizeof(h));
				h.command = htonl(USBIP_CMD_UNLINK);
				h.seqnum = htonl(useq);
				h.devid = htonl(gdevid);
				h.u.unlink_cmd.unlink_seqnum = htonl(target_seq);
				if (writen(1, &h, sizeof(h)) != 0) {
					syslog(LOG_ERR, "backend unlink write failed");
					break;
				}
			}
			continue;
		}
		if ((!rq->dir && (size_t)r != sizeof(*rq) + (size_t)rq->len) ||
		    (rq->dir && (size_t)r != sizeof(*rq))) {
			syslog(LOG_ERR, "device request length mismatch (dir=%u len=%u r=%zd)",
			    rq->dir, rq->len, r);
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
		{
			uint32_t s;

			memset(&pend[i], 0, sizeof(pend[i]));
			pend[i].device_desc = superspeed && rq->dir && rq->ep == 0 &&
			    rq->setup[0] == 0x80 && rq->setup[1] == 6 &&
			    rq->setup[2] == 0 && rq->setup[3] == 1;
			pend[i].used = 1;
			s = next_seq(&seq);
			pend[i].seq = s;
			pend[i].id = rq->id;
			pend[i].dir = rq->dir;
			pend[i].req_len = rq->len;
			pthread_mutex_unlock(&mtx);
			memset(&h, 0, sizeof(h));
			h.command = htonl(USBIP_CMD_SUBMIT);
			h.seqnum = htonl(s);
		}
		h.devid = htonl(gdevid);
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
	stop = 1;
	reqloop_done = 1;
	return (NULL);
}

int
main(int argc, char **argv)
{
	static uint8_t ibuf[sizeof(struct qvhci_rsp) + QVHCI_MAXLEN];
	struct qvhci_rsp *rs = (struct qvhci_rsp *)ibuf;
	struct usbip_hdr h;
	char line[128], spd[32];
	const char *statef;
	unsigned long devid;
	int speed, k, rc = 0, state_written = 0;
	pthread_t t;

	openlog("qvhci-import", LOG_PID, LOG_USER);
	if (argc < 2)
		errx(2, "usage: qvhci-import STATEFILE");
	statef = argv[1];
	install_signals();
	if (readline(0, line, sizeof(line)) != 0 || parse_banner(line, &devid, spd) != 0)
		errx(1, "no device info from the backend");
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
	if (ioctl(devfd, QVHCI_ATTACH, &speed) != 0) {
		close(devfd);
		devfd = -1;
		err(1, "QVHCI_ATTACH");
	}
	reqloop_done = 0;
	if (pthread_create(&t, NULL, reqloop, NULL) != 0) {
		ioctl(devfd, QVHCI_DETACH);
		close(devfd);
		devfd = -1;
		err(1, "pthread_create");
	}
	if (write_state_file(statef) != 0) {
		syslog(LOG_ERR, "state file %s: %m", statef);
		rc = 1;
		stop = 1;
		goto cleanup;
	}
	state_written = 1;
	syslog(LOG_INFO, "attached devid %lu speed %s", devid, spd);
	/* v2: qubes.USBAttach waits for the state file written above (no SIGHUP) */

	while (!stop) {
		uint32_t cmd;

		if (readn(0, &h, sizeof(h)) != 1) {
			syslog(LOG_INFO, "backend closed the connection");
			break;
		}
		cmd = ntohl(h.command);
		if (cmd == USBIP_RET_UNLINK) {
			uint32_t s = ntohl(h.seqnum);
			int32_t np = (int32_t)ntohl(h.u.ret.npackets);

			if (np != 0) {
				syslog(LOG_ERR, "unexpected iso packets %d in RET_UNLINK", np);
				break;
			}
			pthread_mutex_lock(&mtx);
			for (k = 0; k < NPEND; k++) {
				if (pend[k].used && (pend[k].unlink_seq == s || pend[k].seq == s)) {
					pend[k].used = 0;
					pend[k].unlinking = 0;
					pend[k].unlink_seq = 0;
					break;
				}
			}
			pthread_mutex_unlock(&mtx);
			continue;
		}
		if (cmd != USBIP_RET_SUBMIT) {
			syslog(LOG_ERR, "unexpected USBIP command %u", cmd);
			break;
		}
		{
			uint32_t s = ntohl(h.seqnum), id = 0, dir = 0, req_len = 0;
			int32_t act = (int32_t)ntohl(h.u.ret.actual);
			int32_t np = (int32_t)ntohl(h.u.ret.npackets);
			int found = 0, device_desc = 0, unlinking = 0;

			if (np != 0) {
				syslog(LOG_ERR, "unexpected iso packets %d", np);
				break;
			}
			pthread_mutex_lock(&mtx);
			for (k = 0; k < NPEND; k++) {
				if (pend[k].used && pend[k].seq == s) {
					device_desc = pend[k].device_desc;
					id = pend[k].id;
					dir = pend[k].dir;
					req_len = pend[k].req_len;
					unlinking = pend[k].unlinking;
					pend[k].used = 0;
					pend[k].unlinking = 0;
					pend[k].unlink_seq = 0;
					found = 1;
					break;
				}
			}
			pthread_mutex_unlock(&mtx);
			if (!found || act < 0 || act > QVHCI_MAXLEN || (uint32_t)act > req_len) {
				syslog(LOG_ERR, "bad RET_SUBMIT seq %u actual %d req %u", s, act, req_len);
				break;
			}
			rs->magic = QVHCI_MAGIC;
			rs->id = id;
			rs->status = (int32_t)ntohl(h.u.ret.status);
			rs->actual = 0;
			if (dir) {
				if (act > 0 && readn(0, ibuf + sizeof(*rs), (size_t)act) != 1)
					break;
				if (device_desc && rs->status == 0)
					adapt_device_desc(ibuf + sizeof(*rs), (size_t)act);
				rs->actual = (uint32_t)act;
			} else {
				/*
				 * OUT completion: qvhciwrite requires rs->actual == uio_resid (0).
				 * Do not silently mask a short successful OUT transfer as full completion.
				 */
				if (rs->status == 0 && (uint32_t)act < req_len) {
					syslog(LOG_WARNING, "short OUT transfer seq %u (%d/%u)",
					    s, act, req_len);
					rs->status = -5;	/* -EIO */
				}
				rs->actual = 0;
			}
			if (!unlinking && write(devfd, ibuf, sizeof(*rs) + rs->actual) < 0)
				syslog(LOG_WARNING, "completion %u: %m", id);
		}
	}

cleanup:
	stop = 1;
	for (k = 0; k < 20 && !reqloop_done; k++) {
		(void)pthread_kill(t, SIGTERM);
		(void)poll(NULL, 0, 50);
	}
	if (reqloop_done)
		(void)pthread_join(t, NULL);
	pthread_mutex_lock(&mtx);
	memset(pend, 0, sizeof(pend));
	pthread_mutex_unlock(&mtx);
	if (devfd >= 0) {
		ioctl(devfd, QVHCI_DETACH);
		close(devfd);
		devfd = -1;
	}
	if (state_written)
		unlink(statef);
	syslog(LOG_INFO, "detached");
	return (rc);
}
