"""Offline source checks for BSD patches when the pinned build trees are absent."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[3]
U = ROOT / 'openbsd/user-qrexec'
A = ROOT / 'openbsd/agent-build'


def added(folder, pattern):
    patch, = folder.glob(pattern)
    return '\n'.join(line[1:] for line in patch.read_text().splitlines()
                     if line.startswith(('+', ' ')) and not line.startswith('+++'))


class Patches(unittest.TestCase):
    def test_session(self):
        s = added(ROOT / 'common/qrexec-bsd/series/qubes-core-qrexec', '0008-*')
        self.assertLess(s.index('if (setsid() == -1)'), s.index('setusercontext('))
        self.assertNotIn('!= getuid()', s)
        self.assertIn('"QREXEC_"', s)
        self.assertIn('environ = clean;', s)
        self.assertIn('"/bin/sh"', s)
        self.assertNotIn('pw->', s.split('setusercontext(')[1])
        self.assertEqual(s.count(', 1) != 0'), 5)
        self.assertIn('setenv("PATH",', s)

    def test_child(self):
        s = added(U, '0001-qfile-*')
        self.assertEqual(s.count('seteuid(0)'), 1)
        self.assertLess(s.index('case 0:'), s.index('seteuid(0)'))
        self.assertLess(s.index('seteuid(0)'), s.index('chroot(".")'))

    def test_errno(self):
        for pattern, pairs in [('0002-qrexec-*', [('11', 'EAGAIN'), ('35', 'EDEADLK'), ('< 0', 'EIO')]),
                               ('0001-qrexec-*', [('EAGAIN', '11'), ('EDEADLK', '35'), ('< 0', '5')])]:
            prefix = added(U, pattern).split('if (code <= 34')[0]
            for value, result in pairs:
                self.assertIn(f'code {"" if value.startswith("<") else "== "}{value})\n        return {result};', prefix)

    def test_grants(self):
        s = added(A / 'xen-patches', '0001-*')
        self.assertRegex(s, r'XENGNT_MAXPAGES\s+98304')
        self.assertLess(s.index('count == 0'), s.index('domids[0]'))
        self.assertIn('domids[0] >= DOMID_SELF', s)
        self.assertIn('domid >= DOMID_SELF', s)
        self.assertEqual(s.count('(size_t)count * GNT_PAGE'), 2)
        self.assertEqual(s.count('(uint64_t)count * GNT_PAGE'), 2)

    def test_vchan(self):
        fb = ROOT / 'freebsd-src-snapshot/pkg/qubes-vm-agent/xenvchan'
        opn = ROOT / 'opnsense-src-snapshot/pkg/qubes-vm-agent/xenvchan'
        self.assertEqual(added(fb, '0002-*'), added(opn, '0002-*'))
        for folder in [fb, A / 'xen-patches', A / 'qubes-agents']:
            s = added(folder, '0002-*')
            for side in ('read', 'write'):
                self.assertIn(f'{side}.order >= PAGE_SHIFT', s)
                self.assertIn(f'{side}.order <= 20', s)
                self.assertIn(f'1UL << (ctrl->{side}.order - PAGE_SHIFT)', s)


if __name__ == '__main__':
    unittest.main()
