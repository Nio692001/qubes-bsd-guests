#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
"""test_series.py: checks of the FreeBSD and OPNsense Xen kernel series and of the qvhci module source.

  python3 -m unittest freebsd-src-snapshot/series/tests/test_series.py -v
  SERIES_ROOT=/some/tree python3 -m unittest ...   (the tree to look at; default: this one)

Python only; FreeBSD's source is not in this repository, so nothing is built.

1. Every patch of both series is a well-formed unified diff (hunk line counts).
2. The two systems carry the same code: the shared patches have the same diff,
   and the qvhci driver and its header are the same bytes.
3. Review fixes of 2026-12-23 (T-012, T-013, T-014, T-027, T-028, T-029,
   T-044): the text of each fix is looked for, in the code the patch adds or
   in the driver source.  Building the patched files and the module on a
   FreeBSD machine is the check that they compile; these tests keep the fixes
   from being lost.
"""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get('SERIES_ROOT') or os.path.normpath(os.path.join(HERE, '..', '..', '..'))
FBSD = os.path.join(ROOT, 'freebsd-src-snapshot', 'series', 'freebsd-src')
OPN = os.path.join(ROOT, 'opnsense-src-snapshot', 'pkg', 'opn-kernel', 'series')
USB = ('freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb', 'opnsense-src-snapshot/pkg/qubes-vm-agent/src/usb')
HUNK = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@')


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def patches(d):
    return sorted(f for f in os.listdir(d) if f.endswith('.patch'))


def diff_of(text):
    """The patch from its first file header on (what patch(1) reads): no git index lines, no mail signature."""
    lines = text.split('\n')
    k = next(i for i, l in enumerate(lines) if l.startswith('diff --git ') or
             (l.startswith('--- a/') and lines[i + 1].startswith('+++ b/')))
    end = next((i for i in range(k, len(lines)) if lines[i] == '-- '), len(lines))
    return '\n'.join(l for l in lines[k:end] if not l.startswith('index ')).rstrip('\n') + '\n'


def check_hunks(text):
    """Problems with the hunks of one patch: wrong line counts, stray lines."""
    lines = text.split('\n')
    bad, i, hunks = [], 0, 0
    while i < len(lines):
        m = HUNK.match(lines[i])
        if not m:
            i += 1
            continue
        hunks += 1
        want_old, want_new = int(m.group(2) or 1), int(m.group(4) or 1)
        old = new = 0
        i += 1
        while i < len(lines) and (old < want_old or new < want_new):
            c = lines[i][:1]
            if c == ' ' or lines[i] == '':
                old += 1
                new += 1
            elif c == '-':
                old += 1
            elif c == '+':
                new += 1
            elif c != '\\':
                bad.append('line %d: %r inside a hunk' % (i + 1, lines[i][:30]))
                break
            i += 1
        if (old, new) != (want_old, want_new):
            bad.append('hunk %s: has %d old and %d new lines' % (m.group(0), old, new))
    if hunks == 0:
        bad.append('no hunks')
    return bad


def added(text):
    """The lines a patch adds, as source text."""
    return '\n'.join(l[1:] for l in diff_of(text).split('\n') if l.startswith('+') and not l.startswith('+++'))


def function(src, name):
    m = re.search(r'^' + re.escape(name) + r'\(.*?\n\{\n', src, re.M | re.S)
    return src[m.start():src.index('\n}\n', m.end())]


class Shape(unittest.TestCase):
    def test_every_patch_is_a_well_formed_diff(self):
        for d in (FBSD, OPN):
            for p in patches(d):
                text = read(os.path.join(d, p))
                self.assertTrue(text.endswith('\n'), p)
                self.assertEqual(check_hunks(text), [], os.path.join(d, p))

    def test_series_files_name_the_patches_that_are_there(self):
        for d in (FBSD, OPN):
            listed = [l for l in read(os.path.join(d, 'series')).split('\n') if l and not l.startswith('#')]
            self.assertEqual(listed, patches(d), d)

    def test_shared_patches_carry_the_same_diff(self):
        shared = [p for p in patches(OPN)]
        self.assertGreaterEqual(len(shared), 10)
        for p in shared:
            self.assertEqual(diff_of(read(os.path.join(FBSD, p))), diff_of(read(os.path.join(OPN, p))), p)

    def test_qvhci_is_the_same_on_both_systems(self):
        for name in ('qvhci.c', 'qvhci.h'):
            with open(os.path.join(ROOT, USB[0], name), 'rb') as a, open(os.path.join(ROOT, USB[1], name), 'rb') as b:
                self.assertEqual(a.read(), b.read(), name)

    def test_qvhci_wire_format_is_unchanged(self):
        # qvhci-import.c is built against this header: the two structures are the interface
        h = re.sub(r'/\*.*?\*/', '', read(os.path.join(ROOT, USB[0], 'qvhci.h')), flags=re.S)
        fields = lambda name: re.findall(r'(u?int\d+_t)\s+(\w+)(?:\[(\d+)\])?;', re.search(r'struct %s \{(.*?)\};' % name, h, re.S).group(1))
        self.assertEqual(fields('qvhci_req'), [('uint32_t', n, '') for n in ('magic', 'id', 'dir', 'ep', 'type', 'len', 'interval')] + [('uint8_t', 'setup', '8')])
        self.assertEqual(fields('qvhci_rsp'), [('uint32_t', 'magic', ''), ('uint32_t', 'id', ''), ('int32_t', 'status', ''), ('uint32_t', 'actual', '')])
        self.assertIn("#define\tQVHCI_ATTACH\t_IOW('q', 1, int)", h)
        self.assertIn("#define\tQVHCI_DETACH\t_IO('q', 2)", h)
        self.assertIn('#define\tQVHCI_MAXLEN\t(256 * 1024)', h)


class ReviewFixes(unittest.TestCase):
    def test_t014_netback_hotplug_reads_xenstore_outside_the_mutex(self):
        cb = function(added(read(os.path.join(FBSD, '0007-xen-netback-optionally-wait-for-the-hotplug-script.patch'))), 'xnb_hotplug_cb')
        lock = cb.index('mtx_lock(&xnb->sc_lock);')
        unlock = cb.index('mtx_unlock(&xnb->sc_lock);', lock)
        self.assertLess(cb.index('xenbus_get_otherend_state(dev)'), lock, 'the front end state is read with sc_lock held')
        for sleeper in ('xenbus_get_otherend_state', 'xs_read(', 'xnb_connect('):
            self.assertNotIn(sleeper, cb[lock:unlock], sleeper + ' sleeps and runs under the mutex')

    def test_t014_netback_shutdown_waits_for_the_hotplug_connect(self):
        text = added(read(os.path.join(FBSD, '0007-xen-netback-optionally-wait-for-the-hotplug-script.patch')))
        cb = function(text, 'xnb_hotplug_cb')
        self.assertRegex(cb, r'xnb->hotplug_connecting = fe_connected;\s+mtx_unlock')
        self.assertRegex(cb, r'xnb_connect\(xnb\);\s+mtx_lock\(&xnb->sc_lock\);\s+xnb->hotplug_connecting = false;\s+'
                             r'wakeup\(&xnb->hotplug_connecting\);')
        self.assertRegex(text, r'while \(xnb->hotplug_connecting\) \{\s+mtx_sleep\(&xnb->hotplug_connecting, &xnb->sc_lock,')

    def test_t029_evtchn_read_returns_what_uiomove_reports(self):
        a = added(read(os.path.join(FBSD, '0010-xen-evtchn-fix-lost-wakeup-upstream-0c10a78d-uiomove-fix.patch')))
        self.assertEqual(len(re.findall(r'error = uiomove\(', a)), 2, 'uiomove() is only tested as true or false')
        self.assertNotRegex(a, r'if \(uiomove\(')
        self.assertRegex(a, r'if \(error != 0\)\s+goto unlock_sx;')

    def test_t044_blkfront_tests_its_own_copy_of_the_status(self):
        text = read(os.path.join(FBSD, '0012-xen-blkfront-discard-trim.patch'))
        a = added(text)
        self.assertNotIn('bret->status == BLKIF_RSP_EOPNOTSUPP', a, 'the status is read from the shared ring a second time')
        self.assertIn('cm->cm_status == BLKIF_RSP_EOPNOTSUPP', a)
        self.assertEqual(a.count('cm->cm_status = bret->status;'), 1)
        self.assertEqual(diff_of(text).count('\n-\t\tcm->cm_status = bret->status;'), 1, 'the later second read is still there')

    def qvhci(self):
        return read(os.path.join(ROOT, USB[0], 'qvhci.c'))

    def test_t012_qvhci_request_is_sent_only_when_delivered(self):
        r = function(self.qvhci(), 'qvhci_cdev_read')
        self.assertLess(r.index('error = EMSGSIZE;'), r.index('td->sent = 1;'), 'sent before the size of the buffer is known')
        after = r[r.index('error = uiomove(sc->sc_rbuf, off, uio);'):]
        self.assertRegex(after, re.compile(r'if \(error\) \{.*?qvhci_find\(sc, id\).*?->sent = 0;', re.S))

    def test_t013_qvhci_readers_leave_on_unplug_and_detach(self):
        src = self.qvhci()
        r = function(src, 'qvhci_cdev_read')
        self.assertRegex(r, r'mtx_sleep\(sc, .*?\);\s+if \(error\)\s+goto out_locked;\s+'
                            r'if \(sc->sc_dying \|\| sc->sc_gen != gen\) \{')
        self.assertIn('qvhci_wake_readers(sc);', function(src, 'qvhci_unplug'))
        w = function(src, 'qvhci_wake_readers')
        self.assertIn('sc->sc_gen++;', w)
        self.assertIn('wakeup(sc);', w)
        self.assertIn('selwakeuppri(&sc->sc_rsel, PZERO);', w)
        d = function(src, 'qvhci_detach')
        self.assertLess(d.index('sc->sc_dying = 1;'), d.index('destroy_dev(sc->sc_cdev);'))
        self.assertIn('POLLHUP', function(src, 'qvhci_cdev_poll'))

    def test_t027_qvhci_attach_detach_and_start(self):
        src = self.qvhci()
        plug = function(src, 'qvhci_plug')
        self.assertLess(plug.index('USB_BUS_LOCK(&sc->sc_bus);'), plug.index('sc->p_connected)'))
        self.assertNotIn('p_connected', function(src, 'qvhci_cdev_ioctl'), 'the port is tested outside the bus lock')
        start = function(src, 'qvhci_start')
        self.assertLess(start.index('xfer->frlengths[0] != sizeof(req)'), start.index('usbd_copy_out(xfer->frbuffers, 0, &req'))
        d = function(src, 'qvhci_detach')
        self.assertLess(d.index('bus_generic_detach(dev)'), d.index('destroy_dev(sc->sc_cdev);'))
        self.assertRegex(d, r'if \(sc->sc_mem_ok\) \{\s+usb_bus_mem_free_all')
        self.assertRegex(function(src, 'qvhci_attach'), r'goto fail;\s+\}\s+sc->sc_mem_ok = 1;')

    def test_t028_qvhci_ids_skip_zero_and_ids_in_use(self):
        src = self.qvhci()
        self.assertNotIn('++sc->sc_nextid;\n\ttd->sent', src)
        self.assertIn('td->id = qvhci_newid(sc);', function(src, 'qvhci_start'))
        self.assertRegex(function(src, 'qvhci_newid'), r'while \(id == 0 \|\| qvhci_find\(sc, id\) != NULL\);')


if __name__ == '__main__':
    unittest.main()
