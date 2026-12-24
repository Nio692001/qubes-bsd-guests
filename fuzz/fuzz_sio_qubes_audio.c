/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 5: common/audio-sndio/libsndio/sio_qubes.c fuzzer.
 *
 * Compiles the real sio_qubes.c unmodified against minimal host libvchan,
 * QubesDB, sndio, poll, and monotonic-clock mocks so fuzz runs execute
 * instantaneously and deterministically.
 *
 * Checks handshake error handling, control commands, frame alignment,
 * partial reads/writes, avail == -1 sign conversion, qa_drop_rec iteration
 * bound, empty QubesDB xid, and play ring geometry.
 */
#include <errno.h>
#include <poll.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "fuzz_util.h"
#include "libvchan.h"
#include "qubesdb-client.h"
#include "sio_priv.h"

/* ---- Mock state for libvchan, QubesDB, sndio, poll, and clock ---- */

struct libvchan {
	int is_rec;
	int state;           /* VCHAN_CONNECTED / WAITING / DISCONNECTED */
	int buf_space;
	int data_ready;
	int send_fail;
	int write_fail;
	int read_fail;
	int sticky_flood;    /* data_ready does not decrease on read */
	int drop_reads;
	int fd;
};

struct qdb_handle {
	int dummy;
};

static struct libvchan mock_play_vc;
static struct libvchan mock_rec_vc;
static struct qdb_handle mock_qdb_h;

static int mock_qdb_open_ok = 1;
static int mock_qdb_has_val = 1;
static char mock_qdb_val[64];
static int mock_last_init_xid = -1;
static int mock_init_called;
static int mock_cmds_sent;
static uint32_t mock_last_cmd;
static int mock_onmove_calls;
static long long mock_now_sec = 100;
static int mock_in_read_avail_neg1;
static int mock_read_called_on_neg1;
static int mock_max_drop_iters = 512;

/* Virtual time + instant poll so qa_wait_connected never stalls. */
static int fuzz_audio_clock_gettime(clockid_t clk, struct timespec *ts)
{
	(void)clk;
	ts->tv_sec = (time_t)mock_now_sec;
	ts->tv_nsec = 0;
	return 0;
}

static int fuzz_audio_poll(struct pollfd *fds, nfds_t nfds, int timeout)
{
	(void)fds;
	(void)nfds;
	(void)timeout;
	mock_now_sec += 10; /* advance virtual time past QA_WAIT_MS */
	return 0;
}

/* Mock QubesDB client */
qdb_handle_t qdb_open(const char *vmname)
{
	(void)vmname;
	return mock_qdb_open_ok ? &mock_qdb_h : NULL;
}

void qdb_close(qdb_handle_t h)
{
	(void)h;
}

char *qdb_read(qdb_handle_t h, const char *path, unsigned int *value_len)
{
	(void)h;
	(void)path;
	if (!mock_qdb_has_val)
		return NULL;
	size_t n = strlen(mock_qdb_val);
	char *dup = malloc(n + 1);
	if (!dup)
		return NULL;
	memcpy(dup, mock_qdb_val, n + 1);
	if (value_len)
		*value_len = (unsigned int)n;
	return dup;
}

/* Mock libvchan */
libvchan_t *libvchan_server_init(int domain, int port, size_t read_min,
    size_t write_min)
{
	(void)read_min;
	(void)write_min;
	mock_last_init_xid = domain;
	mock_init_called++;
	if (port == 4713)
		return &mock_play_vc;
	if (port == 4714)
		return &mock_rec_vc;
	return NULL;
}

void libvchan_close(libvchan_t *ctrl)
{
	(void)ctrl;
}

int libvchan_is_open(libvchan_t *ctrl)
{
	return ctrl ? ctrl->state : VCHAN_DISCONNECTED;
}

int libvchan_buffer_space(libvchan_t *ctrl)
{
	return ctrl ? ctrl->buf_space : -1;
}

int libvchan_data_ready(libvchan_t *ctrl)
{
	if (!ctrl)
		return -1;
	if (ctrl->is_rec && ctrl->data_ready == -1)
		mock_in_read_avail_neg1 = 1;
	return ctrl->data_ready;
}

int libvchan_fd_for_select(libvchan_t *ctrl)
{
	return ctrl ? ctrl->fd : -1;
}

int libvchan_wait(libvchan_t *ctrl)
{
	(void)ctrl;
	return 0;
}

int libvchan_send(libvchan_t *ctrl, const void *data, size_t size)
{
	if (!ctrl || ctrl->send_fail)
		return -1;
	if (size == sizeof(uint32_t)) {
		uint32_t cmd = 0;
		memcpy(&cmd, data, sizeof(cmd));
		mock_last_cmd = cmd;
		mock_cmds_sent++;
	}
	if (ctrl->buf_space >= (int)size)
		ctrl->buf_space -= (int)size;
	return (int)size;
}

int libvchan_write(libvchan_t *ctrl, const void *data, size_t size)
{
	(void)data;
	if (!ctrl || ctrl->write_fail)
		return -1;
	int n = (int)size;
	if (ctrl->buf_space >= 0 && n > ctrl->buf_space)
		n = ctrl->buf_space;
	if (n < 0)
		return -1;
	ctrl->buf_space -= n;
	return n;
}

int libvchan_read(libvchan_t *ctrl, void *data, size_t size)
{
	if (!ctrl || ctrl->read_fail)
		return -1;
	if (ctrl->is_rec && mock_in_read_avail_neg1)
		mock_read_called_on_neg1 = 1;
	if (ctrl->sticky_flood) {
		ctrl->drop_reads++;
		if (ctrl->drop_reads > mock_max_drop_iters)
			FUZZ_BUG("audio_qa_drop_rec_unbounded",
			    "qa_drop_rec exceeded %d iterations without bound",
			    mock_max_drop_iters);
	}
	if (size > 0)
		memset(data, 0x11, size);
	if (!ctrl->sticky_flood && ctrl->data_ready >= (int)size)
		ctrl->data_ready -= (int)size;
	return (int)size;
}

/* Mock libsndio helpers */
const char *_sndio_parsetype(const char *str, const char *type)
{
	size_t n = strlen(type);

	if (!str || strncmp(str, type, n) != 0)
		return NULL;
	return str + n;
}

void _sio_create(struct sio_hdl *hdl, struct sio_ops *ops, unsigned int mode,
    int nbio)
{
	hdl->ops = ops;
	hdl->mode = mode;
	hdl->nbio = nbio;
	hdl->eof = 0;
	hdl->wused = 0;
}

void _sio_onmove_cb(struct sio_hdl *hdl, int delta)
{
	(void)hdl;
	(void)delta;
	mock_onmove_calls++;
}

/* Include the real sio_qubes.c unmodified. */
#define poll          fuzz_audio_poll
#define clock_gettime fuzz_audio_clock_gettime
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-parameter"
#endif
#include "sio_qubes.c"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif
#undef poll
#undef clock_gettime

static void reset_qa_state(void)
{
	if (qa.ready[0] != -1) {
		close(qa.ready[0]);
		qa.ready[0] = -1;
	}
	if (qa.ready[1] != -1) {
		close(qa.ready[1]);
		qa.ready[1] = -1;
	}
	qa.play = NULL;
	qa.rec = NULL;
	qa.xid = -1;
	qa.play_ring = 0;
	qa.hello_sent = 0;
	qa.corked = 1;
	qa.recording = 0;
	qa.rec_users = -1;
	qa.rec_running = 0;
	qa.rx_real = qa.rx_zero = qa.rx_fill = qa.rx_drop = 0;
	qa.conn_logged = 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t flags = fuzz_u8(&c);
	uint8_t xid_sel = fuzz_u8(&c);
	uint8_t ring_sel = fuzz_u8(&c);
	uint8_t ops_n = (uint8_t)(1 + (fuzz_u8(&c) % 16));

	reset_qa_state();
	unsetenv("QUBES_AUDIO_XID");
	unsetenv("QUBES_AUDIO_DEBUG");

	memset(&mock_play_vc, 0, sizeof(mock_play_vc));
	memset(&mock_rec_vc, 0, sizeof(mock_rec_vc));
	mock_rec_vc.is_rec = 1;
	mock_play_vc.state = VCHAN_CONNECTED;
	mock_rec_vc.state = VCHAN_CONNECTED;
	mock_play_vc.buf_space = (ring_sel & 3) == 0 ? QA_PLAY_RING :
	    (ring_sel & 3) == 1 ? 128 :
	    (ring_sel & 3) == 2 ? 4096 : 0x20000;
#ifdef FUZZ_CHECK_CLEAN_PATH
	mock_play_vc.buf_space = QA_PLAY_RING;
#endif
	mock_rec_vc.buf_space = (flags & 1) ? 0 : 128;
#ifdef FUZZ_CHECK_CLEAN_PATH
	mock_rec_vc.buf_space = 128;
#endif
	mock_rec_vc.data_ready = (int)(fuzz_u16(&c) % 8192U);
	mock_qdb_open_ok = 1;
	mock_qdb_has_val = 1;
	mock_last_init_xid = -1;
	mock_init_called = 0;
	mock_cmds_sent = 0;
	mock_onmove_calls = 0;
	mock_in_read_avail_neg1 = 0;
	mock_read_called_on_neg1 = 0;

	/* Select QubesDB /qubes-audio-domain-xid value. */
	int xid_is_empty = 0;
	switch (xid_sel % 6) {
	case 0:
		strcpy(mock_qdb_val, "0");
		break;
	case 1:
		strcpy(mock_qdb_val, "4");
		break;
	case 2:
#ifdef FUZZ_CHECK_CLEAN_PATH
		strcpy(mock_qdb_val, "2");
#else
		mock_qdb_val[0] = '\0';
		xid_is_empty = 1;
#endif
		break;
	case 3:
		strcpy(mock_qdb_val, "-1");
		break;
	case 4:
		strcpy(mock_qdb_val, "999999999999");
		break;
	default:
		strcpy(mock_qdb_val, "3abc");
		break;
	}

	const char *dev = (flags & 2) ? "qubes/mic" : "qubes/0";
	unsigned int mode = (flags & 2) ?
	    ((flags & 4) ? (SIO_PLAY | SIO_REC) : SIO_REC) : SIO_PLAY;

	struct sio_hdl *sh = _sio_qubes_open(dev, mode, 1);

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Check 1: empty QubesDB xid must NEVER be parsed as xid 0 (dom0). */
	if (xid_is_empty && mock_init_called > 0)
		FUZZ_BUG("audio_empty_xid_accepted",
		    "empty /qubes-audio-domain-xid accepted as xid=%d",
		    mock_last_init_xid);
#else
	(void)xid_is_empty;
#endif

	if (!sh) {
		reset_qa_state();
		return 0;
	}

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Check 2: qa_hello() must not mark hello_sent=1 when HELLO failed to send. */
	if (mock_cmds_sent == 0 && qa.hello_sent != 0)
		FUZZ_BUG("audio_hello_failed_marked_sent",
		    "qa_hello set hello_sent=1 despite 0 commands transmitted");
#endif

	/* Exercise setpar / getpar / getcap. */
	struct sio_par par;
	memset(&par, 0xff, sizeof(par));
	if (flags & 8) {
		par.round = fuzz_u16(&c);
		par.appbufsz = fuzz_u16(&c);
	}
	(void)sio_qubes_setpar(sh, &par);
	struct sio_par gotpar;
	memset(&gotpar, 0, sizeof(gotpar));
	(void)sio_qubes_getpar(sh, &gotpar);
	if (gotpar.rate != QA_RATE || gotpar.bps != QA_BPS)
		FUZZ_BUG("audio_getpar_corrupt",
		    "unexpected format rate=%u bps=%u", gotpar.rate, gotpar.bps);
	struct sio_cap cap;
	(void)sio_qubes_getcap(sh, &cap);

#ifndef FUZZ_CHECK_CLEAN_PATH
	/* Check 3: ring geometry -- bufsz * QA_BPF must fit inside play_ring,
	 * otherwise prime can never complete. */
	if ((mode & SIO_PLAY) && gotpar.bufsz * QA_BPF > (unsigned int)qa.play_ring)
		FUZZ_BUG("audio_ring_geometry_prime_deadlock",
		    "setpar bufsz*4=%u exceeds play_ring=%d",
		    gotpar.bufsz * QA_BPF, qa.play_ring);
#endif

	/* Start the stream (optionally test qa_drop_rec flood bound). */
#ifndef FUZZ_CHECK_CLEAN_PATH
	if ((mode & SIO_REC) && (flags & 16)) {
		mock_rec_vc.data_ready = 4096;
		mock_rec_vc.sticky_flood = 1;
	}
#endif
	(void)sio_qubes_start(sh);
	mock_rec_vc.sticky_flood = 0;
	mock_rec_vc.drop_reads = 0;

	/* Run fuzzed sequence of write, read, pollfd, revents, recusers, flush. */
	uint8_t iobuf[512];
	memset(iobuf, 0x22, sizeof(iobuf));
	struct pollfd pfds[3];

	for (uint8_t step = 0; step < ops_n && c.n > 0; step++) {
		uint8_t op = fuzz_u8(&c) % 7;
		uint16_t arg = fuzz_u16(&c);

		switch (op) {
		case 0: { /* write */
			size_t wlen = arg % sizeof(iobuf);
			size_t w = sio_qubes_write(sh, iobuf, wlen);

			if (w > wlen)
				FUZZ_BUG("audio_write_over_len",
				    "sio_qubes_write returned %zu > len %zu", w, wlen);
			break;
		}
		case 1: { /* read */
			struct sio_qubes_hdl *qh = (struct sio_qubes_hdl *)sh;
			size_t rlen = 1 + (arg % (sizeof(iobuf) - 1));
			if (qh->iunread == 0)
				qh->iunread = (long long)rlen;
			mock_in_read_avail_neg1 = 0;
			mock_read_called_on_neg1 = 0;
#ifndef FUZZ_CHECK_CLEAN_PATH
			if ((arg & 15) == 1)
				mock_rec_vc.data_ready = -1;
#endif
			size_t r = sio_qubes_read(sh, iobuf, rlen);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (mock_read_called_on_neg1)
				FUZZ_BUG("audio_read_avail_neg1",
				    "sio_qubes_read called libvchan_read when data_ready returned -1");
#endif
			if (r > rlen)
				FUZZ_BUG("audio_read_over_len",
				    "sio_qubes_read returned %zu > len %zu", r, rlen);
			if (qh->iunread < 0)
				FUZZ_BUG("audio_iunread_negative",
				    "iunread went negative: %lld", qh->iunread);
			break;
		}
		case 2: /* pollfd + revents */ {
			memset(pfds, 0, sizeof(pfds));
			int nf = sio_qubes_pollfd(sh, pfds, POLLIN | POLLOUT);

			if (nf < 0 || nf > 3)
				FUZZ_BUG("audio_nfds_oob", "pollfd returned %d", nf);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if ((arg & 15) == 3 && (mode & SIO_PLAY)) {
				struct sio_qubes_hdl *qh = (struct sio_qubes_hdl *)sh;
				long long prev = qh->oconsumed;
				qh->prime = 0;
				mock_play_vc.buf_space = -1;
				(void)sio_qubes_revents(sh, pfds);
				if (qh->oconsumed > prev)
					FUZZ_BUG("audio_revents_neg_space",
					    "sio_qubes_revents advanced oconsumed on buf_space=-1");
				mock_play_vc.buf_space = QA_PLAY_RING;
				break;
			}
#endif
			(void)sio_qubes_revents(sh, pfds);
			break;
		}
		case 3: /* mutate peer ring fill */
			mock_play_vc.buf_space = (int)(arg % (QA_PLAY_RING + 1));
			mock_rec_vc.data_ready = (int)(arg % 8192);
			break;
		case 4: /* recusers */
			_sio_qubes_recusers((int)(arg & 3));
			break;
		case 5: /* flush */
			(void)sio_qubes_flush(sh);
			break;
		default: /* peer disconnect */
			if (arg & 1)
				mock_rec_vc.state = VCHAN_DISCONNECTED;
			else
				mock_play_vc.state = VCHAN_CONNECTED;
			break;
		}
	}

	sio_qubes_close(sh);
	reset_qa_state();
	return 0;
}
