/* SPDX-License-Identifier: BSD-3-Clause */
#ifndef FUZZ_MOCK_SIO_PRIV_H
#define FUZZ_MOCK_SIO_PRIV_H

#include <poll.h>
#include <stddef.h>

#define SIO_PLAY   1U
#define SIO_REC    2U
#define SIO_IGNORE 0U

struct sio_par {
	unsigned int bits;
	unsigned int bps;
	unsigned int sig;
	unsigned int le;
	unsigned int msb;
	unsigned int rchan;
	unsigned int pchan;
	unsigned int rate;
	unsigned int bufsz;
	unsigned int round;
	unsigned int appbufsz;
	unsigned int xrun;
};

struct sio_enc {
	unsigned int bits;
	unsigned int bps;
	unsigned int sig;
	unsigned int le;
	unsigned int msb;
};

struct sio_conf {
	unsigned int enc;
	unsigned int rchan;
	unsigned int pchan;
	unsigned int rate;
};

struct sio_cap {
	struct sio_enc enc[8];
	unsigned int rchan[8];
	unsigned int pchan[8];
	unsigned int rate[16];
	unsigned int nconf;
	struct sio_conf confs[4];
};

struct sio_hdl;

struct sio_ops {
	void (*close)(struct sio_hdl *);
	int (*setpar)(struct sio_hdl *, struct sio_par *);
	int (*getpar)(struct sio_hdl *, struct sio_par *);
	int (*getcap)(struct sio_hdl *, struct sio_cap *);
	size_t (*write)(struct sio_hdl *, const void *, size_t);
	size_t (*read)(struct sio_hdl *, void *, size_t);
	int (*start)(struct sio_hdl *);
	int (*stop)(struct sio_hdl *);
	int (*flush)(struct sio_hdl *);
	int (*nfds)(struct sio_hdl *);
	int (*pollfd)(struct sio_hdl *, struct pollfd *, int);
	int (*revents)(struct sio_hdl *, struct pollfd *);
	int (*setvol)(struct sio_hdl *, unsigned int);
	void (*getvol)(struct sio_hdl *);
};

struct sio_hdl {
	struct sio_ops *ops;
	unsigned int mode;
	int nbio;
	int eof;
	int wused;
};

const char *_sndio_parsetype(const char *str, const char *type);
void _sio_create(struct sio_hdl *hdl, struct sio_ops *ops, unsigned int mode,
    int nbio);
void _sio_onmove_cb(struct sio_hdl *hdl, int delta);

struct sio_hdl *_sio_qubes_open(const char *str, unsigned int mode, int nbio);
void _sio_qubes_preinit(void);
void _sio_qubes_recusers(int n);

#endif /* FUZZ_MOCK_SIO_PRIV_H */
