#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""test_xbf_discard_gen.py SERIES_DIR OUT_DIR: the discard code of xbf(4) for test_xbf_discard.c.

xbf.c is a file of OpenBSD's tree: the series shows only parts of it.  This
takes the parts patch 0036 adds, as text, into OUT_DIR/xbf_cut.h:
  - struct xbf_dreq;
  - the "if (operation == XBF_OP_DISCARD)" block of the submit path, wrapped in
    a function with the block's own variable names as parameters;
  - xbf_discard_ok(), if the series has it (XBF_HAVE_DISCARD_OK says so).
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kseries  # noqa: E402

series, out = sys.argv[1], sys.argv[2]
src = kseries.known_text(series, 'sys/dev/pv/xbf.c')
m = re.search(r'^struct xbf_dreq \{\n.*?^\} __packed;\n', src, re.M | re.S)
dreq = m.group(0)
a = src.index('\tif (operation == XBF_OP_DISCARD) {\n')
b = src.index('\t\tgoto queue;\n\t}\n', a) + len('\t\tgoto queue;\n\t}\n')
block = src[a:b]
assert '\n\n\n' not in block, 'the discard block has lines the series does not show'
try:
    ok = kseries.c_function(src, 'xbf_discard_ok')
except KeyError:
    ok = None
with open(os.path.join(out, 'xbf_cut.h'), 'w') as f:
    f.write(dreq + '\n')
    f.write('#define XBF_HAVE_DISCARD_OK %d\n\n' % (ok is not None))
    f.write('static void\nxbf_discard_block(struct xbf_softc *sc, struct xbf_ccb *ccb, uint64_t lba,\n'
            '    uint32_t nblk, uint8_t operation, int *descp, unsigned int *ndescp)\n{\n'
            '\tint desc = -1;\n\tunsigned int ndesc = 0;\n\n')
    f.write(block)
    f.write(' queue:\n\t*descp = desc;\n\t*ndescp = ndesc;\n}\n\n')
    if ok is not None:
        f.write(ok + '\n')
