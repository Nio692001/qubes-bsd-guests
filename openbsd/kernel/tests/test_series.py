#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""test_series.py: checks of the OpenBSD kernel patch series that need Python only.

  python3 -m unittest openbsd/kernel/tests/test_series.py -v
  KSERIES_ROOT=/some/tree python3 -m unittest ...   (the tree to look at; default: this one)

1. The series is well formed and stacks: every hunk's counts are right, every
   patch fits what the patches before it left (kseries.py).
2. openbsd/pins/kernel-series.sha256 is the series: every patch, in order,
   with its sha256, and the errata list of SERIES.
3. openbsd/kernel/qvhci/ is what patch 0031 carries.
4. Review fixes of 2026-12-23 in code of OpenBSD's own files (xbf, xnf, xen),
   of which the series shows only the changed parts, so that they cannot be
   built into a host test: the text of the fix is looked for.  The drivers the
   series creates are tested by running them (run_ctests.py).
"""
import hashlib
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import kseries  # noqa: E402

ROOT = os.environ.get('KSERIES_ROOT') or os.path.normpath(os.path.join(HERE, '..', '..', '..'))
SERIES = os.path.join(ROOT, 'openbsd', 'kernel-patches')
MANIFEST = os.path.join(ROOT, 'openbsd', 'pins', 'kernel-series.sha256')


def sha256(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


def body(src, start, end):
    """The text from the first line containing `start` up to the next line containing `end`."""
    a = src.index(start)
    return src[a:src.index(end, a + len(start))]


class SeriesShape(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.patches = kseries.load_series(SERIES)
        cls.files, cls.snaps, cls.errors = kseries.sparse_apply(cls.patches)

    def test_series_parses_and_stacks(self):
        self.assertEqual(self.errors, [])
        self.assertEqual(len(self.patches), 38)

    def test_no_text_of_a_base_line_is_invented(self):
        # a hunk may only remove or show lines; "unknown" markers of the sparse model never reach a patch
        for p in self.patches:
            with open(p.file, encoding='utf-8', errors='replace') as f:
                self.assertNotIn('UNKNOWN-BASE-LINE', f.read(), p.name)

    def test_patches_end_with_a_newline_and_have_no_cr(self):
        for p in self.patches:
            with open(p.file, 'rb') as f:
                data = f.read()
            self.assertTrue(data.endswith(b'\n'), p.name)
            self.assertNotIn(b'\r', data, p.name)

    def test_qvhci_source_is_what_0031_carries(self):
        for name in ('qvhci.c', 'qvhcivar.h'):
            with open(os.path.join(ROOT, 'openbsd', 'kernel', 'qvhci', name), encoding='utf-8') as f:
                self.assertEqual(f.read(), kseries.source_of(SERIES, 'sys/dev/usb/' + name, patches=self.patches), name)


class Manifest(unittest.TestCase):
    def setUp(self):
        self.assertTrue(os.path.exists(MANIFEST), 'no openbsd/pins/kernel-series.sha256: the build cannot pin its inputs')
        self.entries = []
        self.level = None
        with open(MANIFEST, encoding='utf-8') as f:
            for line in f:
                m = re.match(r'^# errata-level: (\d{3})$', line.rstrip('\n'))
                if m:
                    self.level = m.group(1)
                if line.startswith('#') or not line.strip():
                    continue
                h, name = line.split()
                self.assertRegex(h, r'^[0-9a-f]{64}$')
                self.entries.append((h, name))

    def test_series_patches_match_in_order(self):
        listed = [(h, n) for h, n in self.entries if re.match(r'^00.*\.patch$', n)]
        on_disk = sorted(f for f in os.listdir(SERIES) if re.match(r'^00.*\.patch$', f))
        self.assertEqual([n for h, n in listed], on_disk)
        for h, n in listed:
            self.assertEqual(h, sha256(os.path.join(SERIES, n)), n + ' is not the file the manifest pins')

    def test_qvhci_major_is_pinned(self):
        pinned = dict((n, h) for h, n in self.entries)
        self.assertEqual(pinned.get('QVHCI_MAJOR'), sha256(os.path.join(SERIES, 'QVHCI_MAJOR')))

    def test_errata_are_those_of_series_and_come_first(self):
        with open(os.path.join(SERIES, 'SERIES'), encoding='utf-8') as f:
            doc = re.findall(r'^\s+([0-9a-f]{64})\s+(\d{3}_\w+\.patch\.sig)$', f.read(), re.M)
        listed = [(h, n) for h, n in self.entries if n.endswith('.patch.sig')]
        self.assertEqual(listed, doc)
        self.assertEqual(len(listed), 26)
        self.assertEqual(self.level, '035')
        self.assertEqual(self.entries[:len(listed)], listed, 'errata are applied first: they are listed first')

    def test_nothing_else_is_listed(self):
        for h, n in self.entries:
            self.assertRegex(n, r'^(00.*\.patch|\d{3}_\w+\.patch\.sig|QVHCI_MAJOR)$')


class ReviewFixesInBaseFiles(unittest.TestCase):
    """Fixes in files of which the series shows only parts (see the module text)."""

    @classmethod
    def setUpClass(cls):
        cls.patches = kseries.load_series(SERIES)
        cls.xbf = kseries.known_text(SERIES, 'sys/dev/pv/xbf.c', cls.patches)
        cls.xnf = kseries.known_text(SERIES, 'sys/dev/pv/if_xnf.c', cls.patches)
        cls.xen = kseries.known_text(SERIES, 'sys/dev/pv/xen.c', cls.patches)
        cls.xs = kseries.known_text(SERIES, 'sys/dev/pv/xenstore.c', cls.patches)
        cls.xencons = kseries.source_of(SERIES, 'sys/dev/pv/xencons.c', patches=cls.patches)
        cls.xnb = kseries.source_of(SERIES, 'sys/dev/pv/if_xnb.c', patches=cls.patches)

    def test_t008_xnf_watchdog_leaves_the_reap_to_the_interrupt_task(self):
        w = body(self.xnf, 'tx stuck: prod', '\n}\n')
        self.assertNotIn('xnf_txeof(sc);', w, 'the watchdog reaps the ring beside the interrupt task')
        self.assertIn('xen_intr_schedule(sc->sc_xih);', w)

    def test_t007_xnf_backend_closing_only_quiesces(self):
        f = kseries.c_function(self.xnf, 'xnf_backend_changed')
        self.assertNotIn('xnf_stop(sc);', f, 'the rings are drained while the backend may still hold grants')
        self.assertIn('xnf_stop_keep(sc);', f)

    def test_t007_xnf_detach_asks_the_grant_table_not_the_backend(self):
        d = body(self.xnf, 'struct xnf_softc *sc = (struct xnf_softc *)self;', '\n}\n')
        self.assertNotIn('xnf_backend_closed(sc)', d, 'detach frees by what the backend says its state is')
        self.assertNotIn('xnf_stop(sc);', d)
        self.assertIn('held = xnf_release_grants(sc);', d)
        r = kseries.c_function(self.xnf, 'xnf_release_grants')
        self.assertEqual(r.count('xen_bus_dmamap_tryunload('), 4)
        self.assertNotIn('bus_dmamap_unload(', r.replace('xen_bus_dmamap_tryunload(', ''))

    def test_t009_xbf_init_abort_releases_the_ring_without_panic(self):
        f = kseries.c_function(self.xbf, 'xbf_init_abort')
        self.assertNotIn('xbf_ring_destroy(sc);', f, 'a failed attach frees the ring on the backend\'s word')
        self.assertIn('xbf_ring_release(sc)', f)

    def test_t010_xbf_deferred_detach_cannot_outlive_the_softc(self):
        self.assertNotIn('task_add(systq, &sc->sc_keep_task)', self.xbf,
                         'the deferred detach is queued on systq, beside xen_hotplug')
        self.assertIn('xs_task_add(sc->sc_parent, &sc->sc_keep_task);', kseries.c_function(self.xbf, 'xbf_keep_tick'))
        d = body(self.xbf, 'int ostate = sc->sc_state;', 'if (sc->sc_scsibus)')
        self.assertIn('xs_task_del(sc->sc_parent, &sc->sc_keep_task);', d)
        self.assertLess(d.index('timeout_del_barrier(&sc->sc_keep_to);\n\txs_task_del'), len(d))
        kept = body(d, 'if (sc->sc_kept) {', 'goto release;')
        self.assertIn('DETACH_FORCE', kept, 'a forced detach of a deferred device is refused')
        self.assertIn('if (sc->sc_detaching)\n\t\treturn (EBUSY);', d)
        for fn in ('xs_task_add', 'xs_task_del'):
            self.assertIn('xs->xs_watchtq, task);', kseries.c_function(self.xs, fn))

    def test_t039_console_and_clock(self):
        a = kseries.c_function(self.xencons, 'xencons_attach')
        fail = body(a, 'failed to establish the interrupt', 'return;')
        self.assertIn('km_free((void *)(vaddr_t)sc->sc_ring, PAGE_SIZE, &kv_any,', fail)
        self.assertIn('if (prod - cons > sizeof(r->in))\n\t\tcons = prod;', kseries.c_function(self.xencons, 'xencons_intr'))
        self.assertIn('mtx_enter(&xencons_outmtx);', kseries.c_function(self.xencons, 'xencons_start'))
        self.assertIn('xencons_outlock()', kseries.c_function(self.xencons, 'xencons_cnputc'))
        t = kseries.c_function(self.xen, 'xen_todr_gettime')
        self.assertNotIn('vcpu_info[0]', t, 'the clock pairs vCPU 0\'s time record with a TSC read anywhere')
        self.assertIn('CPU_INFO_UNIT(curcpu())', t)

    def test_t044_xnb_has_full_barriers_on_single_processor_kernels(self):
        self.assertEqual(len(re.findall(r'(?<!virtio_)membar_sync\(\)', self.xnb)), 0)
        self.assertEqual(self.xnb.count('virtio_membar_sync();'), 4)

    def test_t021_xnb_instance_is_freed_after_its_tasks(self):
        f = kseries.c_function(self.xnb, 'xnb_free')
        for t in ('sc_rmtask', 'sc_fataltask'):
            self.assertIn('taskq_del_barrier(systq, &sc->%s);' % t, f)
            self.assertLess(f.index('taskq_del_barrier(systq, &sc->%s);' % t), f.index('free(sc, M_DEVBUF'))
        self.assertNotIn('free(sc,', kseries.c_function(self.xnb, 'xnb_destroy'))


if __name__ == '__main__':
    unittest.main()
