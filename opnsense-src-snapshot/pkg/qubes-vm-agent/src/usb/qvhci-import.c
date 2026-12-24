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
 * Post-attach GET_DESCRIPTOR (DEVICE/CONFIG/OTHER_SPEED_CONFIG) replies are re-verified against the
 * inspected descriptors and policy so a rogue device/backend cannot bait-and-switch after attach.
 * usage: qvhci-import STATEFILE   (writes its pid there for qubes.USBDetach;
 * qubes.USBAttach returns once that file exists)
 */
#include <sys/types.h>
#include <sys/ioctl.h>
#ifdef __FreeBSD__
#include <sys/param.h>
#include <sys/linker.h>
#endif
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
#define	QVHCI_DIR_CANCEL 2U

struct usbip_hdr {		/* 48 bytes, big-endian */
	uint32_t command, seqnum, devid, direction, ep;
	union {
		struct { uint32_t flags; int32_t len, start_frame, npackets, interval; uint8_t setup[8]; } cmd;
		struct { int32_t status, actual, start_frame, npackets, error_count; uint8_t pad[8]; } ret;
		struct { uint32_t unlink_seqnum; uint8_t pad[24]; } unlink_cmd;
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

struct pend_entry {
	uint32_t seq;
	uint32_t id;
	uint32_t dir;
	uint32_t req_len;
	uint32_t unlink_seq;
	uint8_t desc_type;
	uint8_t desc_idx;
	int used;
	int device_desc;
	int unlinking;
};

static struct pend_entry pend[NPEND];
static volatile sig_atomic_t stop;
static int devfd = -1;

struct policy_cache {
	int active;
	const char *pol;
	uint8_t deny[256];
	uint8_t dev[18];
	uint8_t cfg[USBPOLICY_MAX_CFGS][USBPOLICY_MAX_CFGLEN];
	size_t clen[USBPOLICY_MAX_CFGS];
	int ncfg;
};

static struct policy_cache polcache;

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
send_unlink(uint32_t devid, uint32_t *seqp, uint32_t unlink_seq, uint32_t *out_seq)
{
	struct usbip_hdr h;
	uint32_t s = next_seq(seqp);

	memset(&h, 0, sizeof(h));
	h.command = htonl(USBIP_CMD_UNLINK);
	h.seqnum = htonl(s);
	h.devid = htonl(devid);
	h.u.unlink_cmd.unlink_seqnum = htonl(unlink_seq);
	if (writen(1, &h, sizeof(h)) != 0)
		return (-1);
	if (out_seq != NULL)
		*out_seq = s;
	return (0);
}

static int
pend_release_unlink(uint32_t ret_seq)
{
	int i;

	for (i = 0; i < NPEND; i++) {
		if (pend[i].used && (pend[i].unlink_seq == ret_seq || pend[i].seq == ret_seq)) {
			pend[i].used = 0;
			pend[i].unlinking = 0;
			pend[i].unlink_seq = 0;
			return (1);
		}
	}
	return (0);
}

/*
 * Re-verify a post-attach GET_DESCRIPTOR reply against the pre-attach inspected descriptors
 * and active policy to eliminate descriptor TOCTOU bait-and-switch.
 * Returns 0 if valid, -1 on mismatch or policy violation.
 */
static int
validate_post_attach_desc(const struct policy_cache *pc, uint8_t desc_type, uint8_t desc_idx,
    const uint8_t *payload, size_t act, char *why, size_t wlen)
{
	if (!pc->active)
		return (0);
	if (desc_type == 1) {
		if (desc_idx != 0 || act > sizeof(pc->dev)) {
			snprintf(why, wlen, "post-attach device descriptor index/len mismatch (idx=%u len=%zu)",
			    desc_idx, act);
			return (-1);
		}
		if (act > 0 && memcmp(payload, pc->dev, act) != 0) {
			snprintf(why, wlen, "post-attach device descriptor changed after policy check");
			return (-1);
		}
		return (0);
	}
	if (desc_type == 2) {
		if (desc_idx >= (uint8_t)pc->ncfg || act > pc->clen[desc_idx]) {
			snprintf(why, wlen, "post-attach config descriptor %u out of checked bounds (len=%zu)",
			    desc_idx, act);
			return (-1);
		}
		if (act > 0 && memcmp(payload, pc->cfg[desc_idx], act) != 0) {
			snprintf(why, wlen, "post-attach config descriptor %u changed after policy check",
			    desc_idx);
			return (-1);
		}
		return (0);
	}
	if (desc_type == 7) {
		size_t wtotal;

		if (act < 9) {
			if (act >= 2 && (payload[0] < 9 || payload[1] != 7)) {
				snprintf(why, wlen, "malformed other-speed config descriptor %u", desc_idx);
				return (-1);
			}
			return (0);
		}
		wtotal = (size_t)payload[2] | ((size_t)payload[3] << 8);
		if (wtotal < 9 || wtotal > USBPOLICY_MAX_CFGLEN) {
			snprintf(why, wlen, "other-speed config descriptor %u length %zu out of range",
			    desc_idx, wtotal);
			return (-1);
		}
		if (act == 9) {
			if (payload[0] < 9 || payload[1] != 7) {
				snprintf(why, wlen, "malformed other-speed config header %u", desc_idx);
				return (-1);
			}
			return (0);
		}
		if (usbpolicy_check_config(pc->deny, payload, act, desc_idx, 7, why, wlen) != 0)
			return (-1);
		return (0);
	}
	return (0);
}

/* one control IN transfer on ep0 over the USBIP stream, before the device is attached (0.1.3.11) */
static int
ctrl_in(unsigned long devid, uint32_t seq, uint8_t type, uint8_t idx, uint16_t len, uint8_t *buf, int32_t *got)
{
	struct usbip_hdr h;
	int32_t act, np;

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
	np = (int32_t)ntohl(h.u.ret.npackets);
	if (np != 0)
		return (-1);
	act = (int32_t)ntohl(h.u.ret.actual);
	if (act < 0 || act > len || (act > 0 && readn(0, buf, (size_t)act) != 1))
		return (-1);
	*got = act;
	return ((int32_t)ntohl(h.u.ret.status) == 0 ? 0 : -1);
}

static int
write_state_file(const char *path)
{
	FILE *f;

	if ((f = fopen(path, "w")) == NULL)
		return (-1);
	if (fprintf(f, "%d\n", (int)getpid()) < 0) {
		(void)fclose(f);
		return (-1);
	}
	if (fclose(f) != 0)
		return (-1);
	return (0);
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
	char line[128], spd[32], warn[256], why[160];
	unsigned long devid;
	uint32_t seq = 0;
	int speed, i, n, superspeed = 0, exit_code = 0, state_written = 0;
	ssize_t r;

	openlog("qvhci-import", LOG_PID, LOG_USER);
	if (argc < 2)
		errx(2, "usage: qvhci-import STATEFILE");
	install_signals();
	if (readline(0, line, sizeof(line)) != 0 || parse_banner(line, &devid, spd) != 0)
		errx(1, "no device info from the backend (connection failed?)");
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
	memset(&polcache, 0, sizeof(polcache));
	{
		const uint8_t *cfg[USBPOLICY_MAX_CFGS];
		int32_t got;
		int c, nc, any = 0;

		polcache.pol = usbpolicy_load(USBPOLICY_FILE, USBPOLICY_DEFAULT, polcache.deny,
		    warn, sizeof(warn));
		if (warn[0])
			syslog(LOG_WARNING, "%s", warn);
		if (polcache.pol != NULL && strcmp(polcache.pol, USBPOLICY_ERROR) == 0)
			errx(3, "refused: USB policy failed to load (%s)",
			    warn[0] ? warn : "invalid policy file");
		for (c = 0; c < 256; c++)
			any |= polcache.deny[c];
		if (polcache.pol != NULL && any) {
			if (ctrl_in(devid, next_seq(&seq), 1, 0, 18, polcache.dev, &got) != 0 || got != 18)
				errx(3, "refused: could not read the device descriptor (policy %s)",
				    polcache.pol);
			if (polcache.dev[0] != 18 || polcache.dev[1] != 1)
				errx(3, "refused: malformed device descriptor (policy %s)", polcache.pol);
			nc = polcache.dev[17];
			if (nc == 0 || nc > USBPOLICY_MAX_CFGS)
				errx(3, "refused: unsupported bNumConfigurations=%d (policy %s)",
				    nc, polcache.pol);
			for (c = 0; c < nc; c++) {
				size_t wtotal;

				if (ctrl_in(devid, next_seq(&seq), 2, (uint8_t)c, 9,
				    polcache.cfg[c], &got) != 0 || got != 9)
					errx(3, "refused: could not read configuration %d header (policy %s)",
					    c, polcache.pol);
				wtotal = (size_t)polcache.cfg[c][2] | ((size_t)polcache.cfg[c][3] << 8);
				if (wtotal < 9 || wtotal > USBPOLICY_MAX_CFGLEN)
					errx(3, "refused: configuration %d wTotalLength=%zu out of range (policy %s)",
					    c, wtotal, polcache.pol);
				if (ctrl_in(devid, next_seq(&seq), 2, (uint8_t)c, (uint16_t)wtotal,
				    polcache.cfg[c], &got) != 0 || (size_t)got != wtotal)
					errx(3, "refused: configuration %d short/failed read %d/%zu (policy %s)",
					    c, got, wtotal, polcache.pol);
				polcache.clen[c] = (size_t)got;
				cfg[c] = polcache.cfg[c];
			}
			polcache.ncfg = nc;
			if (usbpolicy_check(polcache.deny, polcache.dev, sizeof(polcache.dev),
			    cfg, polcache.clen, nc, why, sizeof(why)) != 0) {
				syslog(LOG_WARNING, "refused %04x:%04x (%s; policy %s)",
				    polcache.dev[8] | (polcache.dev[9] << 8),
				    polcache.dev[10] | (polcache.dev[11] << 8), why, polcache.pol);
				errx(3, "refused %04x:%04x: %s (policy %s)",
				    polcache.dev[8] | (polcache.dev[9] << 8),
				    polcache.dev[10] | (polcache.dev[11] << 8), why, polcache.pol);
			}
			polcache.active = 1;
			syslog(LOG_INFO, "allowed %04x:%04x (policy %s)",
			    polcache.dev[8] | (polcache.dev[9] << 8),
			    polcache.dev[10] | (polcache.dev[11] << 8), polcache.pol);
		}
	}
	devfd = open("/dev/qvhci", O_RDWR);
	if (devfd < 0) {
#ifdef __FreeBSD__
		(void)kldload("qvhci");
#endif
		devfd = open("/dev/qvhci", O_RDWR);
	}
	if (devfd < 0)
		err(1, "/dev/qvhci");
	if (ioctl(devfd, QVHCI_ATTACH, &speed) != 0)
		err(1, "QVHCI_ATTACH");
	if (write_state_file(argv[1]) != 0) {
		syslog(LOG_ERR, "state file %s: %m", argv[1]);
		ioctl(devfd, QVHCI_DETACH);
		close(devfd);
		unlink(argv[1]);
		err(1, "%s", argv[1]);
	}
	state_written = 1;
	syslog(LOG_INFO, "attached devid %lu speed %s", devid, spd);
	/* v2: qubes.USBAttach waits for the state file written above (no SIGHUP) */

	pf[0].fd = 0; pf[0].events = POLLIN;
	pf[1].fd = devfd; pf[1].events = POLLIN;
	while (!stop) {
		if (poll(pf, 2, 250) < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		if (pf[1].revents & (POLLERR | POLLHUP | POLLNVAL))
			break;
		if (pf[1].revents & POLLIN) {
			r = read(devfd, rbuf, sizeof(rbuf));
			if (r < 0) {
				if (errno == EINTR || errno == EAGAIN)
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
				for (i = 0; i < NPEND; i++) {
					if (pend[i].used && pend[i].id == rq->id && !pend[i].unlinking) {
						uint32_t useq = 0;

						if (send_unlink((uint32_t)devid, &seq, pend[i].seq, &useq) != 0) {
							syslog(LOG_ERR, "backend unlink write failed");
							stop = 1;
						} else {
							pend[i].unlinking = 1;
							pend[i].unlink_seq = useq;
						}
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
			for (i = 0; i < NPEND && pend[i].used; i++)
				;
			if (i == NPEND) {
				syslog(LOG_ERR, "too many requests in flight");
				break;
			}
			memset(&pend[i], 0, sizeof(pend[i]));
			pend[i].used = 1;
			pend[i].seq = next_seq(&seq);
			pend[i].id = rq->id;
			pend[i].dir = rq->dir;
			pend[i].req_len = rq->len;
			if (rq->dir && rq->ep == 0 && (rq->setup[0] & 0x60) == 0 &&
			    (rq->setup[0] & 0x80) != 0 && rq->setup[1] == 6) {
				pend[i].desc_type = rq->setup[3];
				pend[i].desc_idx = rq->setup[2];
			}
			pend[i].device_desc = superspeed && rq->dir && rq->ep == 0 &&
			    rq->setup[0] == 0x80 && rq->setup[1] == 6 &&
			    rq->setup[2] == 0 && rq->setup[3] == 1;
			memset(&h, 0, sizeof(h));
			h.command = htonl(USBIP_CMD_SUBMIT);
			h.seqnum = htonl(pend[i].seq);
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
		if (pf[0].revents & (POLLIN | POLLHUP | POLLERR)) {
			uint32_t cmd;

			if ((n = readn(0, &h, sizeof(h))) != 1) {
				syslog(LOG_INFO, "backend closed the connection");
				break;
			}
			cmd = ntohl(h.command);
			if (cmd == USBIP_RET_SUBMIT) {
				uint32_t s = ntohl(h.seqnum);
				int32_t act = (int32_t)ntohl(h.u.ret.actual);
				int32_t np = (int32_t)ntohl(h.u.ret.npackets);
				int unlinking;

				if (np != 0) {
					syslog(LOG_ERR, "unexpected iso packets %d", np);
					break;
				}
				for (i = 0; i < NPEND && !(pend[i].used && pend[i].seq == s); i++)
					;
				if (i == NPEND) {
					syslog(LOG_ERR, "RET_SUBMIT for unknown seq %u", s);
					break;
				}
				if (act < 0 || act > QVHCI_MAXLEN || (uint32_t)act > pend[i].req_len) {
					syslog(LOG_ERR, "bad actual length %d (req %u)", act, pend[i].req_len);
					break;
				}
				rs->magic = QVHCI_MAGIC;
				rs->id = pend[i].id;
				rs->status = (int32_t)ntohl(h.u.ret.status);
				rs->actual = 0;
				unlinking = pend[i].unlinking;
				if (pend[i].dir) {
					if (act > 0 && readn(0, ibuf + sizeof(*rs), (size_t)act) != 1)
						break;
					if (polcache.active && rs->status == 0 && pend[i].desc_type != 0 &&
					    validate_post_attach_desc(&polcache, pend[i].desc_type,
					    pend[i].desc_idx, ibuf + sizeof(*rs), (size_t)act,
					    why, sizeof(why)) != 0) {
						syslog(LOG_ERR, "policy violation after attach: %s (policy %s)",
						    why, polcache.pol);
						exit_code = 3;
						break;
					}
					if (pend[i].device_desc && rs->status == 0)
						adapt_device_desc(ibuf + sizeof(*rs), (size_t)act);
					rs->actual = (uint32_t)act;
				} else {
					/*
					 * OUT completion: qvhci_cdev_write requires rs->actual == uio_resid (0).
					 * Do not silently mask a short successful OUT transfer as full completion.
					 */
					if (rs->status == 0 && (uint32_t)act < pend[i].req_len) {
						syslog(LOG_WARNING, "short OUT transfer seq %u (%d/%u)",
						    s, act, pend[i].req_len);
						rs->status = -5;	/* -EIO */
					}
					rs->actual = 0;
				}
				pend[i].used = 0;
				pend[i].unlinking = 0;
				pend[i].unlink_seq = 0;
				if (!unlinking && write(devfd, ibuf, sizeof(*rs) + rs->actual) < 0)
					syslog(LOG_WARNING, "completion %u: %m", rs->id);
			} else if (cmd == USBIP_RET_UNLINK) {
				uint32_t s = ntohl(h.seqnum);
				int32_t np = (int32_t)ntohl(h.u.ret.npackets);

				if (np != 0) {
					syslog(LOG_ERR, "unexpected iso packets %d in RET_UNLINK", np);
					break;
				}
				(void)pend_release_unlink(s);
			} else {
				syslog(LOG_ERR, "unexpected USBIP command %u", cmd);
				break;
			}
		}
	}
	memset(pend, 0, sizeof(pend));
	ioctl(devfd, QVHCI_DETACH);
	close(devfd);
	devfd = -1;
	if (state_written)
		unlink(argv[1]);
	syslog(LOG_INFO, "detached");
	return (exit_code);
}
