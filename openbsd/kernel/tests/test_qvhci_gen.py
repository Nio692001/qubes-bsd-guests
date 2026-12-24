#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""test_qvhci_gen.py SERIES_DIR OUT_DIR: qvhci(4)'s transfer and device-node code for test_qvhci.c.

Writes OUT_DIR/qvhci_cut.c: qvhci.c as patch 0031 carries it, without the root
hub (its descriptors and its control and interrupt transfers), which the test
does not exercise and whose USB descriptor types it would otherwise have to
supply.  Everything else is the series' text, unchanged.  The kernel headers
the source includes are written as files that include the test's mock.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kseries  # noqa: E402

series, out = sys.argv[1], sys.argv[2]
src = kseries.source_of(series, 'sys/dev/usb/qvhci.c')
hdr = kseries.source_of(series, 'sys/dev/usb/qvhcivar.h')


def cut(text, start, end):
    a = text.index(start)
    b = text.index(end, a)
    return text[:a] + text[b:]


src = cut(src, 'static const usb_device_descriptor_t qvhci_devd', 'int\nqvhci_match(')
a = src.index('root hub */')
a = src.rindex('\n', 0, a) + 1
b = src.index('device transfers */')
b = src.rindex('\n', 0, b) + 1
src = src[:a] + src[b:]
shadow = os.path.join(out, 'shadow')
for text in (src, hdr):
    for inc in re.findall(r'^#include\s+[<"]([^>"]+)[>"]', text, re.M):
        p = os.path.join(shadow, inc)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, 'w') as f:
            f.write('#include "kmock.h"\n#include "usbmock.h"\n' if inc != 'dev/usb/qvhcivar.h' else hdr)
with open(os.path.join(out, 'qvhci_cut.c'), 'w') as f:
    f.write(src)
