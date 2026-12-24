#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""test_xengnt_gen.py SERIES_DIR OUT_DIR: the pool accounting and the notify check of the grant device.

Writes OUT_DIR/xengnt_cut.h with, as text out of the series: xengntio.h, the
XENGNT_* limits of xengnt.c, and the functions xengnt_reserve, xengnt_unreserve,
xengnt_check_notify, xengnt_check_port (if there) and xengnt_notify.
XENGNT_RESERVE_HAS_PEER says whether xengnt_reserve() takes the peer domain.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kseries  # noqa: E402

series, out = sys.argv[1], sys.argv[2]
src = kseries.source_of(series, 'sys/dev/pv/xengnt.c')
io = kseries.source_of(series, 'sys/dev/pv/xengntio.h')
io = re.sub(r'^#include .*\n', '', io, flags=re.M)
defs = ''.join(m.group(0) for m in re.finditer(r'^#define XENGNT_[A-Z_]+\t.*\n', src, re.M))
has_peer = re.search(r'^xengnt_reserve\(u_int \*counter, u_int n, domid_t domid\)$', src, re.M) is not None
with open(os.path.join(out, 'xengnt_cut.h'), 'w') as f:
    f.write(io + '\n' + defs + '\n')
    f.write('#define XENGNT_RESERVE_HAS_PEER %d\n\n' % has_peer)
    for name in ('xengnt_reserve', 'xengnt_unreserve', 'xengnt_check_port', 'xengnt_check_notify', 'xengnt_notify'):
        try:
            fn = kseries.c_function(src, name)
        except KeyError:
            if name != 'xengnt_check_port':
                raise
            continue
        f.write(fn + '\n')
