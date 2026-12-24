/* SPDX-License-Identifier: ISC */
/*
 * test_xbf_discard.c: the discard request of xbf(4), patch 0036, as text out
 * of the series (test_xbf_discard_gen.py).  Review item T-001 of 2026-12-23.
 *
 * A ring slot is a union of the request the frontend writes and the response
 * the backend writes back into it.  A discard request must therefore set every
 * field of its own layout: what it leaves alone is whatever the last response
 * in that slot left there.  And its range, which comes from userland, must be
 * inside the disk.
 */
#include "kmock.h"

#define XBF_OP_DISCARD	5
#define XBF_SEC_SIZE	512
#define DPRINTF(...)	((void)0)
union xbf_ring_desc { uint8_t raw[112]; };
struct xbf_ring { uint32_t xr_prod, xr_prod_event, xr_cons, xr_cons_event; uint32_t pad[12]; union xbf_ring_desc xr_desc[32]; };
struct xbf_ccb { uint32_t ccb_first, ccb_last; uint16_t ccb_want, ccb_seen; };
struct xbf_softc {
	struct device sc_dev; uint32_t sc_unit; uint32_t sc_xr_prod; int sc_xr_ndesc; struct xbf_ring *sc_xr;
	uint64_t sc_disk_size; uint32_t sc_block_size;
};
struct scsi_xfer { struct { uint8_t opcode; uint8_t bytes[15]; } cmd; int cmdlen; };
struct scsi_rw_16 { uint8_t opcode, byte2, addr[8], length[4], byte15, control; };
static uint64_t _8btol(const uint8_t *b) { uint64_t v = 0; int i; for (i = 0; i < 8; i++) v = (v << 8) | b[i]; return (v); }
static uint32_t _4btol(const uint8_t *b) { return ((uint32_t)b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]); }

#include "xbf_cut.h"
#include "kmock.c"
#include "ktest.h"

static struct xbf_ring	ring;
static struct xbf_softc	softc = {
	.sc_unit = 51712, .sc_xr_ndesc = 32, .sc_xr = &ring,
	.sc_disk_size = 1000, .sc_block_size = 512
};

/* T-001: the slot still holds the last response; the discard request must overwrite all of its own fields. */
static void
t001_discard_request_is_whole(void)
{
	struct xbf_ccb ccb;
	struct xbf_dreq *dreq;
	unsigned int ndesc;
	int desc;

	memset(&ring, 0xaa, sizeof(ring));	/* what responses left in the slots */
	memset(&ccb, 0, sizeof(ccb));
	softc.sc_xr_prod = 35;			/* slot 3 of 32 */
	xbf_discard_block(&softc, &ccb, 0x1000, 0x80, XBF_OP_DISCARD, &desc, &ndesc);
	dreq = (struct xbf_dreq *)&ring.xr_desc[3];
	CHECK(desc == 3 && ndesc == 1 && ccb.ccb_first == 3 && ccb.ccb_last == 3 && ccb.ccb_want == 1,
	    "the command's descriptor: %d, %u", desc, ndesc);
	CHECK(dreq->req_op == XBF_OP_DISCARD && dreq->req_unit == 51712 && dreq->req_sector == 0x1000 &&
	    dreq->req_nsect == 0x80, "operation, unit and range");
	CHECK(dreq->req_id == 3, "req_id is %#llx: left as the last response had it, so the answer names no command of ours",
	    (unsigned long long)dreq->req_id);
	CHECK(dreq->req_flag == 0, "req_flag is %#x", dreq->req_flag);
#ifdef __amd64__
	CHECK(dreq->req_pad == 0, "req_pad is %#x: stale bytes of the last response go to the backend", dreq->req_pad);
#endif
}

static int
range_ok_sc(struct xbf_softc *sc, uint64_t lba, uint32_t nblk)
{
#if XBF_HAVE_DISCARD_OK
	struct scsi_xfer xs;
	struct scsi_rw_16 *rw = (struct scsi_rw_16 *)&xs.cmd;
	int i;

	memset(&xs, 0, sizeof(xs));
	xs.cmdlen = 16;
	for (i = 0; i < 8; i++)
		rw->addr[i] = (uint8_t)(lba >> (56 - 8 * i));
	for (i = 0; i < 4; i++)
		rw->length[i] = (uint8_t)(nblk >> (24 - 8 * i));
	return (xbf_discard_ok(sc, &xs));
#else
	(void)sc; (void)lba; (void)nblk;
	return (1);	/* no check: every range goes to the backend */
#endif
}

static int
range_ok(uint64_t lba, uint32_t nblk)
{
	return (range_ok_sc(&softc, lba, nblk));
}

/* T-001: no empty discard and none that ends outside the disk (1000 blocks here). */
static void
t001_discard_range_is_checked(void)
{
	CHECK(range_ok(0, 1000) == 1, "the whole disk is refused");
	CHECK(range_ok(999, 1) == 1, "the last block is refused");
	CHECK(range_ok(10, 0) == 0, "a discard of no blocks is taken");
	CHECK(range_ok(999, 2) == 0, "a discard past the end of the disk is taken");
	CHECK(range_ok(1000, 1) == 0, "a discard that starts at the end of the disk is taken");
	CHECK(range_ok(UINT64_MAX - 1, 8) == 0, "a range that wraps around is taken");
}

/* T-001: 4Kn block scaling, uint32_t scaled nblk overflow, and invalid block sizes. */
static void
t001_discard_4kn_and_overflow(void)
{
	struct xbf_softc sc4k = { .sc_disk_size = 8000, .sc_block_size = 4096 };
	struct xbf_softc scbig = { .sc_disk_size = 0x400000000ULL, .sc_block_size = 4096 };
	struct xbf_softc scbad = { .sc_disk_size = 8000, .sc_block_size = 0 };

	CHECK(range_ok_sc(&sc4k, 0, 1000) == 1, "4Kn whole disk is refused");
	CHECK(range_ok_sc(&sc4k, 999, 1) == 1, "4Kn last block is refused");
	CHECK(range_ok_sc(&sc4k, 999, 2) == 0, "4Kn discard past end is taken");
	CHECK(range_ok_sc(&sc4k, 1000, 1) == 0, "4Kn discard starting at end is taken");
	CHECK(range_ok_sc(&sc4k, 0, 1001) == 0, "4Kn discard larger than disk is taken");

	CHECK(range_ok_sc(&scbig, 0, 0x1fffffffU) == 1, "4Kn max uint32 scaled nblk is refused");
	CHECK(range_ok_sc(&scbig, 0, 0x20000000U) == 0, "4Kn uint32 scaled nblk overflow is taken");

	scbad.sc_block_size = 0;
	CHECK(range_ok_sc(&scbad, 0, 1) == 0, "zero block size is taken");
	scbad.sc_block_size = 256;
	CHECK(range_ok_sc(&scbad, 0, 1) == 0, "sub-sector block size is taken");
	scbad.sc_block_size = 700;
	CHECK(range_ok_sc(&scbad, 0, 1) == 0, "non-multiple block size is taken");
}

int
main(void)
{
	RUN(t001_discard_request_is_whole);
	RUN(t001_discard_range_is_checked);
	RUN(t001_discard_4kn_and_overflow);
	KTEST_END();
}
