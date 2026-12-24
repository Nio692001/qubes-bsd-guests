/*
 * sio_qubes.c: sndio device type "qubes/..." for Qubes OS guests.
 *
 * Sends the guest's audio to the Qubes audio VM (dom0 or sys-audio) over
 * the same two vchans the Linux agent (qubes-gui-agent-linux,
 * pipewire/qubes-pw-module.c and pulse/module-vchan-sink.c) uses:
 *
 *   port 4713  playback  guest is vchan server, writes raw PCM
 *   port 4714  capture   guest is vchan server, reads raw PCM and
 *                        writes 32-bit control commands to the audio VM
 *
 * The stream format is fixed: signed 16-bit little endian, 2 channels,
 * 44100 Hz.  The audio VM's peer is pacat-simple-vchan (qubes-gui-daemon,
 * pulse/pacat-simple-vchan.c), started by qvm-start-daemon for every qube
 * whose audiovm property names it and whose "audio" feature is not false.
 * It finds our vchans through the audio VM's domain id, which dom0 puts
 * into our QubesDB as /qubes-audio-domain-xid.
 *
 * This file is linked into a private build of sndiod (the "qubes audio
 * agent"), which owns the device for the whole guest and mixes all
 * clients, so applications use plain libsndio (and, on FreeBSD,
 * virtual_oss's sndio backend for OSS applications).
 *
 * The vchans live in static storage for the life of the process: sndiod
 * closes and reopens its device when idle, but pacat-simple-vchan quits
 * for good when the guest closes a vchan, so we never close a connected
 * vchan.  When the audio VM goes away (vchan disconnected), the next open
 * makes fresh servers, and the new pacat-simple-vchan connects to them.
 *
 * Device names:
 *   qubes/0     playback only.  A duplex open fails, so sndiod falls back
 *               to play-only and never asks the audio VM for the microphone.
 *   qubes/mic   playback and capture.  Capture is requested from the audio
 *               VM (QUBES_PA_SOURCE_START_CMD) while the device runs; dom0
 *               still decides whether the microphone is attached.
 *
 * Copyright (c) 2026.  Permission to use, copy, modify, and distribute
 * this software for any purpose with or without fee is hereby granted,
 * provided that the above copyright notice and this permission notice
 * appear in all copies.  (ISC, same as sndio.)
 */
#ifdef USE_QUBES
#include <sys/types.h>

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <libvchan.h>
#include <qubesdb-client.h>

#include "debug.h"
#include "sio_priv.h"
#include "bsd-compat.h"

/* Protocol constants: identical to qubes-vchan-sink.h in the Linux agent. */
#define QUBES_PA_SINK_VCHAN_PORT	4713
#define QUBES_PA_SOURCE_VCHAN_PORT	4714
#define QUBES_PA_HELLO_CMD		0x00010004	/* sent first by the PipeWire agent */
#define QUBES_PA_SOURCE_START_CMD	0x00010001
#define QUBES_PA_SOURCE_STOP_CMD	0x00010000
#define QUBES_PA_SINK_CORK_CMD		0x00020000
#define QUBES_PA_SINK_UNCORK_CMD	0x00020001
#define QUBES_AUDIOVM_QUBESDB_ENTRY	"/qubes-audio-domain-xid"

#define QA_RATE		44100
#define QA_PCHAN	2
#define QA_RCHAN	2
#define QA_BPS		2
#define QA_BPF		(QA_BPS * QA_PCHAN)	/* bytes per frame */
#define QA_PLAY_RING	0x10000		/* PipeWire agent default (write_min) */
#define QA_REC_RING	0x10000
#define QA_ROUND	882		/* 20 ms */
#define QA_ROUND_MIN	64
#define QA_ROUND_MAX	4410		/* 100 ms */
#define QA_WAIT_MS	3000		/* wait at open for the audio VM */
#define QA_PLAY_RING_MAX 0x100000	/* 1 MiB sanity cap */
#define QA_DROP_MAX_ITERS 256		/* bound qa_drop_rec against peer flood */
#define QA_DROP_MAX_BYTES (256 * 1024)

#ifndef VCHAN_DISCONNECTED
#define VCHAN_DISCONNECTED	0
#define VCHAN_CONNECTED		1
#define VCHAN_WAITING		2
#endif

/*
 * Process-wide link to the audio VM (see the header comment).
 */
static struct qa_link {
	libvchan_t *play;		/* port 4713 */
	libvchan_t *rec;		/* port 4714, also carries commands */
	int xid;			/* audio VM domain id */
	int play_ring;			/* usable bytes in the play ring */
	int hello_sent;			/* initial commands sent on this link */
	int corked;			/* last sink command sent was CORK */
	int recording;			/* last source command sent was START */
	int ready[2];			/* pipe kept readable: "poll now" */
	int rec_users;			/* sndiod recording clients, -1 unknown */
	int rec_running;		/* a qubes/mic handle is started */
	long long rx_real;		/* capture bytes read from the vchan */
	long long rx_zero;		/* of those, bytes that were all zero */
	long long rx_fill;		/* capture bytes filled with silence */
	long long rx_drop;		/* capture bytes read and thrown away */
	int conn_logged;		/* ring sizes logged for this link */
} qa = { NULL, NULL, -1, 0, 0, 1, 0, { -1, -1 }, -1, 0, 0, 0, 0, 0, 0 };
static int qa_preinited;		/* set by _sio_qubes_preinit in sndiod */

/*
 * QUBES_AUDIO_DEBUG=1 in the agent's environment: log every command and,
 * when capture stops, how much came from the audio VM and how much was
 * filled with silence (tells "no data" from "data of zeros").
 */
/* debug lines carry wall-clock seconds.milliseconds, to line up with dom0 */
static void
qa_ts(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_REALTIME, &ts);
	fprintf(stderr, "%lld.%03ld ", (long long)ts.tv_sec,
	    ts.tv_nsec / 1000000);
}

static int
qa_debug(void)
{
	static int on = -1;

	if (on < 0) {
		const char *e = getenv("QUBES_AUDIO_DEBUG");
		on = (e != NULL && *e != '\0' && *e != '0');
	}
	return on;
}

static void
qa_rxstats(const char *why)
{
	if (!qa_debug())
		return;
	qa_ts(), fprintf(stderr, "qubes-audio: %s: rec from audio VM %lld bytes "
	    "(%lld all-zero), dropped %lld bytes, silence filled %lld bytes\n",
	    why, qa.rx_real, qa.rx_zero, qa.rx_drop, qa.rx_fill);
	qa.rx_real = qa.rx_zero = qa.rx_fill = qa.rx_drop = 0;
}

/*
 * Capture ring size asked for on port 4714: QUBES_AUDIO_REC_RING
 * (decimal or 0x hex, 1024..0x100000), else QA_REC_RING.
 */
static size_t
qa_rec_ring(void)
{
	static long v = -1;

	if (v < 0) {
		const char *e = getenv("QUBES_AUDIO_REC_RING");
		char *end;
		long n;

		v = QA_REC_RING;
		if (e != NULL && *e != '\0') {
			errno = 0;
			n = strtol(e, &end, 0);
			if (errno == 0 && *end == '\0' &&
			    n >= 1024 && n <= 0x100000)
				v = n;
			else if (qa_debug())
				qa_ts(), fprintf(stderr, "qubes-audio: QUBES_AUDIO_REC_RING "
				    "'%s' ignored (1024..0x100000)\n", e);
		}
	}
	return (size_t)v;
}

struct sio_qubes_hdl {
	struct sio_hdl sio;
	int mic;			/* capture allowed (qubes/mic) */
	unsigned int round;		/* frames per block */
	unsigned int bufsz;		/* frames buffered on our side */
	long long owritten;		/* bytes written into the play ring */
	long long oconsumed;		/* bytes the audio VM took, reported */
	int prime;			/* bytes still to write before start */
	int odelta, idelta;		/* frames not yet reported */
	long long iunread;		/* rec bytes reported but not read */
	int events;			/* events asked for in the last pollfd */
};

static void sio_qubes_close(struct sio_hdl *);
static int sio_qubes_setpar(struct sio_hdl *, struct sio_par *);
static int sio_qubes_getpar(struct sio_hdl *, struct sio_par *);
static int sio_qubes_getcap(struct sio_hdl *, struct sio_cap *);
static size_t sio_qubes_read(struct sio_hdl *, void *, size_t);
static size_t sio_qubes_write(struct sio_hdl *, const void *, size_t);
static int sio_qubes_start(struct sio_hdl *);
static int sio_qubes_flush(struct sio_hdl *);
static int sio_qubes_nfds(struct sio_hdl *);
static int sio_qubes_pollfd(struct sio_hdl *, struct pollfd *, int);
static int sio_qubes_revents(struct sio_hdl *, struct pollfd *);

static struct sio_ops sio_qubes_ops = {
	sio_qubes_close,
	sio_qubes_setpar,
	sio_qubes_getpar,
	sio_qubes_getcap,
	sio_qubes_write,
	sio_qubes_read,
	sio_qubes_start,
	NULL,			/* stop: sio_stop() falls back to flush */
	sio_qubes_flush,
	sio_qubes_nfds,
	sio_qubes_pollfd,
	sio_qubes_revents,
	NULL,			/* setvol: volume is the audio VM's */
	NULL,			/* getvol */
};

static int
qa_parse_xid(const char *s)
{
	char *end;
	long xid;

	if (s == NULL || s[0] < '0' || s[0] > '9')
		return -1;
	errno = 0;
	xid = strtol(s, &end, 10);
	if (errno != 0 || end == s || *end != '\0' || xid < 0 || xid >= INT_MAX / 2)
		return -1;
	return (int)xid;
}

static int
qa_audiovm_xid(void)
{
	const char *env;
	qdb_handle_t qdb;
	char *val;
	int xid = -1;

	env = getenv("QUBES_AUDIO_XID");	/* for tests only */
	if (env != NULL && *env != '\0')
		return qa_parse_xid(env);
	qdb = qdb_open(NULL);
	if (qdb == NULL) {
		DPRINTF("sio_qubes: qdb_open failed\n");
		return -1;
	}
	val = qdb_read(qdb, QUBES_AUDIOVM_QUBESDB_ENTRY, NULL);
	if (val != NULL) {
		xid = qa_parse_xid(val);
		free(val);
	} else
		DPRINTF("sio_qubes: no " QUBES_AUDIOVM_QUBESDB_ENTRY "\n");
	qdb_close(qdb);
	return xid;
}

static void
qa_teardown(void)
{
	if (qa.play)
		libvchan_close(qa.play);
	if (qa.rec)
		libvchan_close(qa.rec);
	qa.play = qa.rec = NULL;
	qa.hello_sent = 0;
	qa.corked = 1;
	qa.recording = 0;
}

/*
 * Make sure both vchan servers exist.  Returns 0 on failure.
 */
static int
qa_setup(void)
{
	int flags;

	if (qa.ready[0] == -1) {
		if (pipe(qa.ready) == -1) {
			DPERROR("sio_qubes: pipe");
			return 0;
		}
		flags = fcntl(qa.ready[0], F_GETFD);
		fcntl(qa.ready[0], F_SETFD, flags | FD_CLOEXEC);
		flags = fcntl(qa.ready[1], F_GETFD);
		fcntl(qa.ready[1], F_SETFD, flags | FD_CLOEXEC);
		if (write(qa.ready[1], "", 1) != 1) {
			DPERROR("sio_qubes: pipe write");
			close(qa.ready[0]);
			close(qa.ready[1]);
			qa.ready[0] = qa.ready[1] = -1;
			return 0;
		}
	}

	/* The audio VM went away: drop the old link, its peer is gone. */
	if (qa.play != NULL &&
	    (libvchan_is_open(qa.play) == VCHAN_DISCONNECTED ||
	     libvchan_is_open(qa.rec) == VCHAN_DISCONNECTED)) {
		DPRINTF("sio_qubes: audio VM disconnected, new servers\n");
		if (qa_debug()) {
			qa_ts();
			fprintf(stderr, "qubes-audio: link down (play %d rec %d),"
			    " offering new vchans\n", libvchan_is_open(qa.play),
			    libvchan_is_open(qa.rec));
		}
		qa_teardown();
		if (qa_preinited && geteuid() != 0)
			_exit(1);
	}
	if (qa.play != NULL)
		return 1;

	qa.xid = qa_audiovm_xid();
	if (qa.xid < 0)
		return 0;
	qa.play = libvchan_server_init(qa.xid, QUBES_PA_SINK_VCHAN_PORT,
	    128, QA_PLAY_RING);
	if (qa.play == NULL) {
		DPRINTF("sio_qubes: play vchan server failed\n");
		return 0;
	}
	if (qa_debug())
		qa_ts(), fprintf(stderr, "qubes-audio: rec ring asked %zu bytes "
		    "(play ring %d)\n", qa_rec_ring(), QA_PLAY_RING);
	qa.rec = libvchan_server_init(qa.xid, QUBES_PA_SOURCE_VCHAN_PORT,
	    qa_rec_ring(), 128);
	if (qa.rec == NULL) {
		DPRINTF("sio_qubes: rec vchan server failed\n");
		libvchan_close(qa.play);
		qa.play = NULL;
		return 0;
	}
	qa.conn_logged = 0;
	/* the ring may be larger than asked: use what is really there, clamped */
	qa.play_ring = libvchan_buffer_space(qa.play);
	if (qa.play_ring <= 0)
		qa.play_ring = QA_PLAY_RING;
	if (qa.play_ring > QA_PLAY_RING_MAX)
		qa.play_ring = QA_PLAY_RING_MAX;
	return 1;
}

static int
qa_connected(void)
{
	return qa.play != NULL &&
	    libvchan_is_open(qa.play) == VCHAN_CONNECTED &&
	    libvchan_is_open(qa.rec) == VCHAN_CONNECTED;
}

static long long
qa_now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/*
 * Wait until the audio VM's pacat-simple-vchan is connected to both
 * vchans, at most ms milliseconds.
 */
static int
qa_wait_connected(int ms)
{
	struct pollfd pfd[2];
	long long end = qa_now_ms() + ms, left;

	for (;;) {
		if (qa_connected()) {
			if (qa_debug() && !qa.conn_logged) {
				qa.conn_logged = 1;
				qa_ts(), fprintf(stderr, "qubes-audio: connected: "
				    "buffer space play %d rec %d, "
				    "data ready rec %d\n",
				    libvchan_buffer_space(qa.play),
				    libvchan_buffer_space(qa.rec),
				    libvchan_data_ready(qa.rec));
			}
			return 1;
		}
		if (libvchan_is_open(qa.play) == VCHAN_DISCONNECTED ||
		    libvchan_is_open(qa.rec) == VCHAN_DISCONNECTED)
			return 0;
		left = end - qa_now_ms();
		if (left <= 0)
			return 0;
		pfd[0].fd = libvchan_fd_for_select(qa.play);
		pfd[0].events = POLLIN;
		pfd[1].fd = libvchan_fd_for_select(qa.rec);
		pfd[1].events = POLLIN;
		if (poll(pfd, 2, (int)left) == -1 && errno != EINTR)
			return 0;
		if (pfd[0].revents & POLLIN)
			libvchan_wait(qa.play);
		if (pfd[1].revents & POLLIN)
			libvchan_wait(qa.rec);
	}
}

static int
qa_cmd(uint32_t cmd)
{
	if (qa_debug())
		qa_ts(), fprintf(stderr, "qubes-audio: cmd 0x%08x\n", (unsigned)cmd);
	if (libvchan_buffer_space(qa.rec) < (int)sizeof(cmd)) {
		DPRINTF("sio_qubes: no room for command 0x%08x\n", cmd);
		return 0;
	}
	if (libvchan_send(qa.rec, &cmd, sizeof(cmd)) != (int)sizeof(cmd)) {
		DPRINTF("sio_qubes: command 0x%08x not sent\n", cmd);
		return 0;
	}
	return 1;
}

static int
qa_hello(void)
{
	if (qa.hello_sent)
		return 1;
	if (libvchan_buffer_space(qa.rec) < (int)(3 * sizeof(uint32_t))) {
		DPRINTF("sio_qubes: no room for handshake commands\n");
		return 0;
	}
	/* same order as the PipeWire agent: hello, source state, sink state */
	if (!qa_cmd(QUBES_PA_HELLO_CMD))
		return 0;
	if (!qa_cmd(qa.recording ? QUBES_PA_SOURCE_START_CMD :
	    QUBES_PA_SOURCE_STOP_CMD))
		return 0;
	if (!qa_cmd(qa.corked ? QUBES_PA_SINK_CORK_CMD :
	    QUBES_PA_SINK_UNCORK_CMD))
		return 0;
	qa.hello_sent = 1;
	return 1;
}

static void
qa_set_corked(int corked)
{
	if (qa.corked == corked)
		return;
	if (qa_cmd(corked ? QUBES_PA_SINK_CORK_CMD : QUBES_PA_SINK_UNCORK_CMD))
		qa.corked = corked;
}

static void
qa_set_recording(int on)
{
	if (qa.recording == on)
		return;
	if (qa_cmd(on ? QUBES_PA_SOURCE_START_CMD : QUBES_PA_SOURCE_STOP_CMD))
		qa.recording = on;
}

/* throw away captured data, so a new start doesn't play stale sound */
static void
qa_drop_rec(int keep)
{
	char buf[1024];
	int n, iters = 0, dropped = 0;

	if (keep < 0)
		keep = 0;
	while (iters < QA_DROP_MAX_ITERS && dropped < QA_DROP_MAX_BYTES &&
	    (n = libvchan_data_ready(qa.rec)) > keep) {
		n -= keep;
		if (n > (int)sizeof(buf))
			n = (int)sizeof(buf);
		if (n > QA_DROP_MAX_BYTES - dropped)
			n = QA_DROP_MAX_BYTES - dropped;
		n -= n % QA_BPF;	/* drop whole frames only */
		if (n == 0)
			break;
		if ((n = libvchan_read(qa.rec, buf, (size_t)n)) <= 0)
			break;
		qa.rx_drop += n;
		dropped += n;
		iters++;
	}
}

/*
 * Called once by sndiod at start (before it drops privileges): offer the
 * vchans now, so the audio VM's pacat-simple-vchan connects at once.
 */
void
_sio_qubes_preinit(void)
{
	/* sndiod reports its recording clients (_sio_qubes_recusers) */
	qa_preinited = 1;
	qa.rec_users = 0;
	if (!qa_setup())
		DPRINTF("_sio_qubes_preinit: no link to the audio VM yet\n");
}

struct sio_hdl *
_sio_qubes_open(const char *str, unsigned int mode, int nbio)
{
	struct sio_qubes_hdl *hdl;
	const char *p;
	int mic;

	p = _sndio_parsetype(str, "qubes");
	if (p == NULL) {
		DPRINTF("_sio_qubes_open: %s: \"qubes\" expected\n", str);
		return NULL;
	}
	if (*p != '/') {
		DPRINTF("_sio_qubes_open: %s: '/' expected\n", str);
		return NULL;
	}
	p++;
	mic = (strcmp(p, "mic") == 0);
	if (!mic && strcmp(p, "0") != 0) {
		DPRINTF("_sio_qubes_open: %s: use qubes/0 or qubes/mic\n", str);
		return NULL;
	}
	if ((mode & SIO_REC) && !mic) {
		DPRINTF("_sio_qubes_open: %s: capture not enabled\n", str);
		return NULL;
	}
	if (!qa_setup())
		return NULL;
	if (!qa_wait_connected(QA_WAIT_MS)) {
		DPRINTF("_sio_qubes_open: audio VM (xid %d) not connected\n",
		    qa.xid);
		return NULL;
	}
	if (!qa_hello()) {
		DPRINTF("_sio_qubes_open: audio VM handshake failed\n");
		return NULL;
	}
	if (qa.play_ring < QA_BPF) {
		DPRINTF("_sio_qubes_open: play ring too small (%d)\n", qa.play_ring);
		return NULL;
	}

	hdl = malloc(sizeof(struct sio_qubes_hdl));
	if (hdl == NULL)
		return NULL;
	memset(hdl, 0, sizeof(*hdl));
	_sio_create(&hdl->sio, &sio_qubes_ops, mode, nbio);
	hdl->mic = mic;
	{
		unsigned int maxbuf = (unsigned int)qa.play_ring / QA_BPF;

		hdl->round = QA_ROUND > maxbuf ? maxbuf : QA_ROUND;
		hdl->bufsz = 4 * hdl->round;
		if (hdl->bufsz > maxbuf)
			hdl->bufsz = maxbuf;
	}
	return (struct sio_hdl *)hdl;
}

static void
sio_qubes_close(struct sio_hdl *sh)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;

	if (qa_connected()) {
		if (hdl->sio.mode & SIO_PLAY)
			qa_set_corked(1);
		if (hdl->sio.mode & SIO_REC)
			qa_set_recording(0);
	}
	if (hdl->sio.mode & SIO_REC)
		qa.rec_running = 0;
	free(hdl);
}

static int
sio_qubes_setpar(struct sio_hdl *sh, struct sio_par *par)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;
	unsigned int round, bufsz, maxbuf;

	/* format, channels and rate are fixed; getpar tells the caller */
	round = hdl->round;
	bufsz = hdl->bufsz;
	if (par->round != ~0U)
		round = par->round;
	else if (par->appbufsz != ~0U)
		round = par->appbufsz / 2;
	if (round < QA_ROUND_MIN)
		round = QA_ROUND_MIN;
	if (round > QA_ROUND_MAX)
		round = QA_ROUND_MAX;
	if (par->appbufsz != ~0U)
		bufsz = par->appbufsz;
	if (bufsz < 2 * round)
		bufsz = 2 * round;
	/* everything we buffer must fit in the play ring for the prime */
	maxbuf = (unsigned int)qa.play_ring / QA_BPF;
	if (maxbuf == 0)
		return 0;
	if (round > maxbuf)
		round = maxbuf;
	if (bufsz > maxbuf)
		bufsz = maxbuf;
	bufsz -= bufsz % round;
	if (bufsz < round)
		bufsz = round;
	hdl->round = round;
	hdl->bufsz = bufsz;
	return 1;
}

static int
sio_qubes_getpar(struct sio_hdl *sh, struct sio_par *par)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;

	par->bits = 16;
	par->bps = QA_BPS;
	par->sig = 1;
	par->le = 1;
	par->msb = 1;
	par->rate = QA_RATE;
	par->pchan = (hdl->sio.mode & SIO_PLAY) ? QA_PCHAN : 0;
	par->rchan = (hdl->sio.mode & SIO_REC) ? QA_RCHAN : 0;
	par->round = hdl->round;
	par->appbufsz = par->bufsz = hdl->bufsz;
	par->xrun = SIO_IGNORE;
	return 1;
}

static int
sio_qubes_getcap(struct sio_hdl *sh, struct sio_cap *cap)
{
	memset(cap, 0, sizeof(*cap));
	cap->enc[0].bits = 16;
	cap->enc[0].bps = QA_BPS;
	cap->enc[0].sig = 1;
	cap->enc[0].le = 1;
	cap->enc[0].msb = 1;
	cap->pchan[0] = QA_PCHAN;
	cap->rchan[0] = QA_RCHAN;
	cap->rate[0] = QA_RATE;
	cap->confs[0].enc = 1;
	cap->confs[0].pchan = 1;
	cap->confs[0].rchan = 1;
	cap->confs[0].rate = 1;
	cap->nconf = 1;
	return 1;
}

/*
 * Called by sndiod whenever the number of its recording clients on a
 * qubes/ device changes.  As the Linux agent, ask the audio VM for the
 * microphone only while someone records: a qubes/mic device that only
 * plays sends no capture start (dom0 shows no input request).
 */
void
_sio_qubes_recusers(int n)
{
	if (qa_debug())
		qa_ts(), fprintf(stderr, "qubes-audio: recording clients %d\n", n);
	if (qa.rec_users > 0 && n == 0)
		qa_rxstats("last recorder left");
	qa.rec_users = n;
	if (qa.rec_running && qa.rec != NULL)
		qa_set_recording(n != 0);
}

static void
sio_qubes_go(struct sio_qubes_hdl *hdl)
{
	if (hdl->sio.mode & SIO_PLAY)
		qa_set_corked(0);
	if (hdl->sio.mode & SIO_REC) {
		qa.rec_running = 1;
		/* -1: not run by sndiod (e.g. aucat -f qubes/mic): record */
		qa_set_recording(qa.rec_users != 0);
	}
	_sio_onmove_cb(&hdl->sio, 0);
}

static int
sio_qubes_start(struct sio_hdl *sh)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;

	if (!qa_connected()) {
		hdl->sio.eof = 1;
		return 0;
	}
	hdl->owritten = 0;
	hdl->oconsumed = 0;
	hdl->odelta = 0;
	hdl->idelta = 0;
	hdl->iunread = 0;
	if (hdl->sio.mode & SIO_REC)
		qa_drop_rec(0);
	if (hdl->sio.mode & SIO_PLAY) {
		/*
		 * As sio_sun: stay corked until the buffer is primed, so
		 * the audio VM doesn't start on an empty ring.
		 */
		hdl->prime = hdl->bufsz * QA_BPF;
	} else {
		hdl->prime = 0;
		sio_qubes_go(hdl);
	}
	return 1;
}

static int
sio_qubes_flush(struct sio_hdl *sh)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;

	if (!qa_connected())
		return 1;
	/* the audio VM drains what is in the ring, then corks */
	if (hdl->sio.mode & SIO_PLAY)
		qa_set_corked(1);
	if (hdl->sio.mode & SIO_REC) {
		qa.rec_running = 0;
		qa_set_recording(0);
		qa_rxstats("stop");
	}
	hdl->prime = 0;
	return 1;
}

static size_t
sio_qubes_write(struct sio_hdl *sh, const void *buf, size_t len)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;
	int n, space;

	if (!qa_connected()) {
		hdl->sio.eof = 1;
		return 0;
	}
	space = libvchan_buffer_space(qa.play);
	if (space <= 0)
		return 0;
	if (len > (size_t)space)
		len = (size_t)space;
	if (hdl->prime > 0 && len > (size_t)hdl->prime)
		len = (size_t)hdl->prime;
	if (len > (size_t)INT_MAX)
		len = (size_t)INT_MAX;
	n = libvchan_write(qa.play, buf, len);
	if (n < 0) {
		DPRINTF("sio_qubes_write: vchan write failed\n");
		hdl->sio.eof = 1;
		return 0;
	}
	if ((size_t)n > len)
		n = (int)len;
	hdl->owritten += n;
	if (hdl->prime > 0) {
		hdl->prime -= n;
		if (hdl->prime <= 0) {
			hdl->prime = 0;
			sio_qubes_go(hdl);
		}
	}
	return n;
}

static size_t
sio_qubes_read(struct sio_hdl *sh, void *buf, size_t len)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;
	int avail, n = 0;

	if (!qa_connected()) {
		hdl->sio.eof = 1;
		return 0;
	}
	if (hdl->iunread <= 0)
		return 0;
	if (len > (size_t)hdl->iunread)
		len = (size_t)hdl->iunread;
	if (len > (size_t)INT_MAX)
		len = (size_t)INT_MAX;
	avail = libvchan_data_ready(qa.rec);
	if (avail < 0) {
		hdl->sio.eof = 1;
		return 0;
	}
	/*
	 * Take whole frames only.  The audio VM may leave a partial frame in
	 * the ring (a short vchan write); reading it and then filling silence
	 * would shift every later sample by a byte or two (loud noise).
	 */
	if ((size_t)avail > len)
		avail = (int)len;
	avail -= avail % QA_BPF;
	if (avail > 0) {
		n = libvchan_read(qa.rec, buf, (size_t)avail);
		if (n < 0) {
			hdl->sio.eof = 1;
			return 0;
		}
		if (n > avail)
			n = avail;
		n -= n % QA_BPF;
		if (n > 0) {
			int i, z = 1;

			for (i = 0; i < n; i++) {
				if (((unsigned char *)buf)[i] != 0) {
					z = 0;
					break;
				}
			}
			qa.rx_real += n;
			if (z)
				qa.rx_zero += n;
		}
	}
	if ((hdl->sio.mode & SIO_PLAY) && (size_t)n < len) {
		size_t pad = len - (size_t)n;

		qa.rx_fill += (long long)pad;
		/*
		 * Full duplex runs on the play clock.  While the audio VM
		 * sends nothing (microphone not attached), feed silence.
		 */
		memset((char *)buf + n, 0, pad);
		n = (int)len;
	}
	if ((long long)n > hdl->iunread)
		n = (int)hdl->iunread;
	hdl->iunread -= n;
	return (size_t)n;
}

/*
 * Bytes sndiod may write now: room in the vchan ring, but never more than
 * libsndio itself will accept (bufsz minus what it counts as in flight,
 * see sio_write()).  The ring is larger than bufsz, so without the second
 * limit we would report POLLOUT that only leads to zero-byte writes.
 */
static int
sio_qubes_room(struct sio_qubes_hdl *hdl)
{
	int space, room;

	space = libvchan_buffer_space(qa.play);
	if (space <= 0)
		return 0;
	room = (int)(hdl->bufsz * QA_BPF) - hdl->sio.wused;
	if (hdl->prime > 0 && room > hdl->prime)
		room = hdl->prime;
	return room < space ? (room > 0 ? room : 0) : space;
}

static int
sio_qubes_nfds(struct sio_hdl *sh)
{
	return 3;
}

static int
sio_qubes_pollfd(struct sio_hdl *sh, struct pollfd *pfd, int events)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;
	int nfds = 0, now = 0;

	if (qa.play == NULL)
		return 0;
	/*
	 * The event channels only fire when the audio VM reads or writes
	 * after we asked for it (libvchan_buffer_space/data_ready ask), so
	 * when there is already room or data, wake up at once through the
	 * always-readable pipe.
	 */
	hdl->events = events;
	if (hdl->sio.mode & SIO_PLAY) {
		/* always ask: the play clock drives duplex capture too */
		int space = libvchan_buffer_space(qa.play);

		if (space >= 0) {
			long long consumed;
			int room;

			if (space > qa.play_ring)
				space = qa.play_ring;
			consumed = hdl->owritten - (long long)(qa.play_ring - space);
			if (consumed > hdl->owritten)
				consumed = hdl->owritten;
			room = sio_qubes_room(hdl);
			if ((events & POLLOUT) && (hdl->prime > 0 ? room > 0 :
			    room >= (int)(hdl->round * QA_BPF)))
				now = 1;
			if (hdl->prime == 0 && consumed - hdl->oconsumed >= QA_BPF)
				now = 1;	/* a move to report */
		}
	}
	if ((events & POLLIN) && (hdl->sio.mode & SIO_REC)) {
		if (hdl->iunread > 0)
			now = 1;
		else if (!(hdl->sio.mode & SIO_PLAY)) {
			int avail = libvchan_data_ready(qa.rec);

			if (avail >= 0 && (long long)avail - hdl->iunread >= QA_BPF)
				now = 1;
		}
	}
	pfd[nfds].fd = libvchan_fd_for_select(qa.play);
	pfd[nfds].events = POLLIN;
	nfds++;
	pfd[nfds].fd = libvchan_fd_for_select(qa.rec);
	pfd[nfds].events = POLLIN;
	nfds++;
	if (now) {
		pfd[nfds].fd = qa.ready[0];
		pfd[nfds].events = POLLIN;
		nfds++;
	}
	return nfds;
}

static int
sio_qubes_revents(struct sio_hdl *sh, struct pollfd *pfd)
{
	struct sio_qubes_hdl *hdl = (struct sio_qubes_hdl *)sh;
	int revents = 0, delta, space, avail;
	long long consumed;

	if (qa.play == NULL)
		return POLLHUP;
	if (pfd[0].revents & POLLIN)
		libvchan_wait(qa.play);
	if (pfd[1].revents & POLLIN)
		libvchan_wait(qa.rec);
	if (!qa_connected()) {
		DPRINTF("sio_qubes_revents: audio VM gone\n");
		hdl->sio.eof = 1;
		if (qa_preinited && geteuid() != 0) {
			qa_teardown();
			_exit(1);
		}
		return POLLHUP;
	}

	if (hdl->sio.mode & SIO_PLAY) {
		space = libvchan_buffer_space(qa.play);
		if (space < 0) {
			hdl->sio.eof = 1;
			return POLLHUP;
		}
		if (space > qa.play_ring)
			space = qa.play_ring;
		if (hdl->prime == 0) {
			/* what the audio VM has taken out of the ring */
			consumed = hdl->owritten - (long long)(qa.play_ring - space);
			if (consumed > hdl->owritten)
				consumed = hdl->owritten;
			if (consumed > hdl->oconsumed) {
				long long frames = (consumed - hdl->oconsumed) / QA_BPF;

				if (frames > (long long)(INT_MAX - hdl->odelta))
					frames = (long long)(INT_MAX - hdl->odelta);
				hdl->odelta += (int)frames;
				hdl->oconsumed += frames * QA_BPF;
			}
		}
	}
	if (hdl->sio.mode & SIO_REC) {
		size_t rcap = qa_rec_ring();

		avail = libvchan_data_ready(qa.rec);
		if (avail < 0) {
			hdl->sio.eof = 1;
			return POLLHUP;
		}
		if ((size_t)avail > rcap)
			avail = (int)rcap;
		if (hdl->sio.mode & SIO_PLAY) {
			/* bound capture latency: keep at most the buffer */
			if (avail > (int)(2U * hdl->bufsz * QA_BPF))
				qa_drop_rec((int)(hdl->bufsz * QA_BPF));
		} else if ((long long)avail - hdl->iunread >= QA_BPF) {
			long long frames = ((long long)avail - hdl->iunread) / QA_BPF;

			if (frames > (long long)(INT_MAX - hdl->idelta))
				frames = (long long)(INT_MAX - hdl->idelta);
			hdl->idelta += (int)frames;
		}
	}

	if (hdl->prime > 0) {
		if (sio_qubes_room(hdl) > 0)
			revents |= POLLOUT;
		return revents & hdl->events;
	}

	if ((hdl->sio.mode & (SIO_PLAY | SIO_REC)) == SIO_REC)
		delta = hdl->idelta;
	else
		delta = hdl->odelta;	/* duplex: the play clock leads */
	if (delta > 0) {
		if (hdl->sio.mode & SIO_REC)
			hdl->iunread += (long long)delta * QA_BPF;
		_sio_onmove_cb(&hdl->sio, delta);
		hdl->odelta -= (hdl->sio.mode & SIO_PLAY) ? delta : 0;
		hdl->idelta -= (hdl->sio.mode & SIO_PLAY) ? 0 : delta;
	}
	if ((hdl->sio.mode & SIO_PLAY) && sio_qubes_room(hdl) > 0)
		revents |= POLLOUT;
	if ((hdl->sio.mode & SIO_REC) && hdl->iunread > 0)
		revents |= POLLIN;
	/* like poll(2): report only what was asked for */
	return revents & hdl->events;
}
#endif /* defined USE_QUBES */
