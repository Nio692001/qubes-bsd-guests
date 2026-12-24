#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""test_build_kern.py: openbsd/kernel/build-kern.sh checks its inputs, and its install step keeps a way back.

  python3 -m unittest openbsd/kernel/tests/test_build_kern.py -v
  KSERIES_ROOT=/some/tree python3 -m unittest ...   (the tree to look at; default: this one)

Nothing is built and nothing outside a temporary directory is written.

1. Inputs (review item T-017 of 2026-12-23).  The script is run with CHECK=1,
   which stops after the input checks, on a copy of the series, two stand-in
   errata files and a manifest made for them.  It must accept exactly that and
   refuse a series or errata set that is short, long, renamed or changed, and
   an errata level the manifest does not cover.  A script without the check
   mode is not run at all: it would start a build.
2. The install step (T-018): the shell text the package runs at install time
   is taken out of the script and run on a stand-in root, with sysctl and,
   where a failure is wanted, cp replaced.
"""
import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get('KSERIES_ROOT') or os.path.normpath(os.path.join(HERE, '..', '..', '..'))
SCRIPT = os.path.join(ROOT, 'openbsd', 'kernel', 'build-kern.sh')
SERIES = os.path.join(ROOT, 'openbsd', 'kernel-patches')
SHELL = shutil.which('ksh') or shutil.which('bash')


def sha256(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


def script_text():
    with open(SCRIPT, encoding='utf-8') as f:
        return f.read()


@unittest.skipUnless(SHELL, 'needs ksh or bash to run build-kern.sh')
class Inputs(unittest.TestCase):
    def setUp(self):
        self.assertIn('BUILD-KERN CHECK OK', script_text(),
                      'build-kern.sh has no check of its inputs (CHECK=1): any 00*.patch found is applied, and any '
                      'non-empty set of errata is enough')
        self.tmp = tempfile.mkdtemp(prefix='bk-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.series = os.path.join(self.tmp, 'series')
        self.errata = os.path.join(self.tmp, 'errata')
        self.out = os.path.join(self.tmp, 'out')
        os.makedirs(self.series)
        os.makedirs(self.errata)
        for f in sorted(os.listdir(SERIES)):
            if re.match(r'^00.*\.patch$', f) or f == 'QVHCI_MAJOR':
                shutil.copy(os.path.join(SERIES, f), self.series)
        for n in ('001_ppp.patch.sig', '003_aesgmac.patch.sig'):
            with open(os.path.join(self.errata, n), 'w') as f:
                f.write('stand-in for %s\n' % n)
        self.manifest = os.path.join(self.tmp, 'manifest')
        self.write_manifest()

    def write_manifest(self, level='003'):
        lines = ['# a test manifest', '# errata-level: ' + level]
        for n in sorted(os.listdir(self.errata)):
            lines.append('%s  %s' % (sha256(os.path.join(self.errata, n)), n))
        names = sorted(f for f in os.listdir(self.series) if f.endswith('.patch')) + ['QVHCI_MAJOR']
        for n in names:
            lines.append('%s  %s' % (sha256(os.path.join(self.series, n)), n))
        with open(self.manifest, 'w') as f:
            f.write('\n'.join(lines) + '\n')

    def check(self, level='003', manifest=None):
        env = dict(os.environ, CHECK='1', MANIFEST=manifest or self.manifest)
        r = subprocess.run([SHELL, SCRIPT, level, self.errata, self.series, self.out],
                           capture_output=True, text=True, env=env, cwd=self.tmp)
        self.assertFalse(os.path.exists(self.out), 'the check wrote to the output directory')
        return r.returncode, (r.stdout + r.stderr).strip()

    def refused(self, why, **kw):
        rc, out = self.check(**kw)
        self.assertNotEqual(rc, 0, out)
        self.assertRegex(out.splitlines()[-1], r'^BUILD-KERN FAIL .*' + why, out)

    def test_the_pinned_inputs_are_accepted(self):
        rc, out = self.check()
        self.assertEqual(rc, 0, out)
        self.assertRegex(out, r'^BUILD-KERN CHECK OK [0-9a-f]{64}$')
        rc, out = self.check(level='001')  # a lower level needs only its errata
        self.assertEqual(rc, 0, out)

    def test_a_missing_series_patch_is_refused(self):
        os.remove(os.path.join(self.series, sorted(os.listdir(self.series))[5]))
        self.refused('series')

    def test_an_empty_series_is_refused(self):
        for f in os.listdir(self.series):
            os.remove(os.path.join(self.series, f))
        self.refused('series')

    def test_a_changed_series_patch_is_refused_and_named(self):
        name = [f for f in sorted(os.listdir(self.series)) if f.startswith('0016')][0]
        with open(os.path.join(self.series, name), 'a') as f:
            f.write('\n')
        self.refused('changed ' + re.escape(name))

    def test_an_extra_series_patch_is_refused(self):
        with open(os.path.join(self.series, '0099-not-in-the-manifest.patch'), 'w') as f:
            f.write('--- a/x\n+++ b/x\n')
        self.refused('series')

    def test_a_missing_erratum_is_refused_and_named(self):
        os.remove(os.path.join(self.errata, '003_aesgmac.patch.sig'))
        self.refused('missing erratum 003_aesgmac')

    def test_a_changed_erratum_is_refused(self):
        with open(os.path.join(self.errata, '001_ppp.patch.sig'), 'a') as f:
            f.write('x')
        self.refused('changed erratum 001_ppp')

    def test_a_level_above_the_manifest_is_refused(self):
        self.refused('manifest lists the errata up to 003', level='004')

    def test_a_missing_manifest_is_refused(self):
        self.refused('manifest', manifest=os.path.join(self.tmp, 'none'))

    def test_a_changed_qvhci_major_is_refused(self):
        with open(os.path.join(self.series, 'QVHCI_MAJOR'), 'w') as f:
            f.write('105\n')
        self.refused('changed QVHCI_MAJOR')

    def test_patches_are_applied_without_fuzz(self):
        text = script_text()
        applies = re.findall(r'^.*\bpatch -s -p[01] .*$', text, re.M)
        self.assertEqual(len(applies), 2, applies)
        for line in applies:
            self.assertIn(' -F 0 ', line, 'patch may place a hunk whose context does not match')


def install_step(level='035'):
    """The shell text of the package's install step, as sh -c would get it."""
    text = script_text()
    m = re.search(r"<<'EOI'\n(.*?)\nEOI\n", text, re.S)
    if m:
        step = m.group(1).replace('\n', ' ').replace('@L@', level)
    else:  # the older form: one line inside the packing list's here-document
        m = re.search(r'^@exec (cmp -s .*)$', text, re.M)
        step = m.group(1).replace('\\$', '$').replace('$L', level)
    return step


class InstallStep(unittest.TestCase):
    NEW = b'new kernel\0OpenBSD 8.0 NEW\0'
    OLD = b'old kernel\0OpenBSD 8.0 OLD\0'
    OLDER = b'older kernel\0OpenBSD 8.0 OLDER\0'

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='bki-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.root = os.path.join(self.tmp, 'root')
        self.pkg = os.path.join(self.tmp, 'pkg')
        self.bin = os.path.join(self.tmp, 'bin')
        for d in (self.root, self.pkg, self.bin):
            os.makedirs(d)
        self.put(os.path.join(self.pkg, 'bsd.xen'), self.NEW)
        self.put(self.path('bsd.xen'), self.OLD)

    def path(self, name):
        return os.path.join(self.root, name)

    def put(self, path, data):
        with open(path, 'wb') as f:
            f.write(data)

    def get(self, name):
        with open(self.path(name), 'rb') as f:
            return f.read()

    def run_step(self, running, fail_cp=None):
        step = install_step()
        step = step.replace('/usr/local/share/qubes/kernel/bsd.xen', '@PKG@')
        step = step.replace('/bsd.xen', self.root + '/bsd.xen').replace('@PKG@', self.pkg + '/bsd.xen')
        with open(os.path.join(self.bin, 'sysctl'), 'w') as f:
            f.write('#!/bin/sh\nprintf \'%%s\\n\' "%s" "second line"\n' % running)
        os.chmod(os.path.join(self.bin, 'sysctl'), 0o755)
        cp = os.path.join(self.bin, 'cp')
        if fail_cp:
            real = shutil.which('cp')
            with open(cp, 'w') as f:
                f.write('#!/bin/sh\nfor a in "$@"; do last=$a; done\ncase $last in %s) echo "cp: no space" >&2; exit 1;; esac\n'
                        'exec %s "$@"\n' % (fail_cp, real))
            os.chmod(cp, 0o755)
        elif os.path.exists(cp):
            os.remove(cp)
        env = dict(os.environ, PATH=self.bin + os.pathsep + os.environ['PATH'])
        r = subprocess.run(['sh', '-c', step], capture_output=True, text=True, env=env)
        return r.returncode, r.stdout + r.stderr

    def test_update_keeps_the_kernel_in_use(self):
        rc, out = self.run_step('OpenBSD 8.0 OLD')
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.get('bsd.xen'), self.NEW)
        self.assertEqual(self.get('bsd.xen.prev'), self.OLD)
        self.assertEqual(sorted(os.listdir(self.root)), ['bsd.xen', 'bsd.xen.prev'], 'a staging file was left')

    def test_no_backup_no_replacement(self):
        self.put(self.path('bsd.xen.prev'), self.OLDER)
        rc, out = self.run_step('OpenBSD 8.0 OLD', fail_cp='*prev*')
        self.assertEqual(self.get('bsd.xen'), self.OLD,
                         'the kernel was replaced although the one in use could not be kept: no way back')
        self.assertEqual(self.get('bsd.xen.prev'), self.OLDER)
        self.assertNotEqual(rc, 0, 'the failed step reports success')
        self.assertIn('NOT replaced', out)
        self.assertEqual(sorted(os.listdir(self.root)), ['bsd.xen', 'bsd.xen.prev'], 'a staging file was left')

    def test_a_cut_off_copy_never_becomes_the_previous_kernel(self):
        # the old form copied straight onto /bsd.xen.prev: a copy that fails half way left a broken way back
        self.put(self.path('bsd.xen.prev'), self.OLDER)
        self.run_step('OpenBSD 8.0 OLD', fail_cp='*prev*')
        self.assertIn(self.get('bsd.xen.prev'), (self.OLDER, self.OLD))

    def test_running_kernel_in_prev_is_kept_also_with_an_odd_version_text(self):
        # /bsd.xen was replaced once already since the last start: the kernel in use is .prev
        running = b'-V OpenBSD 8.0 RUNNING'
        self.put(self.path('bsd.xen.prev'), b'running kernel\0' + running + b'\0')
        rc, out = self.run_step(running.decode())
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.get('bsd.xen'), self.NEW)
        self.assertIn(running, self.get('bsd.xen.prev'),
                      'the kernel in use was overwritten: its version, starting with "-", was read as an option of grep')

    def test_failed_install_leaves_the_kernel_in_use(self):
        rc, out = self.run_step('OpenBSD 8.0 OLD', fail_cp='*bsd.xen.new')
        self.assertEqual(self.get('bsd.xen'), self.OLD)
        self.assertNotEqual(rc, 0, out)

    def test_same_kernel_is_left_alone(self):
        self.put(self.path('bsd.xen'), self.NEW)
        rc, out = self.run_step('OpenBSD 8.0 NEW')
        self.assertEqual((rc, out), (0, ''))
        self.assertEqual(os.listdir(self.root), ['bsd.xen'])


if __name__ == '__main__':
    unittest.main()
