#!/usr/bin/env python3
"""test-cross-os-parity.py (T-125): verifies byte-for-byte parity of duplicated
cross-OS Wave 4C files, checks OPNsense qubes-opn-netvm V4SUM matches shipped
vif-route-qubes, and runs test-firewall-pf-dns.py against OpenBSD, FreeBSD, and
OPNsense qubes-firewall-pf stacks.
"""
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[5]
passed = 0
failed = 0


def check(name, cond, detail=''):
    global passed, failed
    if cond:
        passed += 1
        print('PASS ' + name)
    else:
        failed += 1
        print('FAIL ' + name + (': ' + detail if detail else ''))


def read_bytes(rel):
    return (ROOT / rel).read_bytes()


# 1. Byte-identical shared files across trees
identical_groups = [
    (
        'qubesagent/firewall.py (all 3 OSes)',
        [
            'openbsd/agent/qubes-vm-agent/files/usr/local/lib/qubes-agent/qubesagent/firewall.py',
            'freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py',
            'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py',
        ],
    ),
    (
        'qubesdb.py (FreeBSD == OPNsense)',
        [
            'freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesdb.py',
            'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesdb.py',
        ],
    ),
    (
        'qubes-firewall-pf (FreeBSD == OPNsense)',
        [
            'freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf',
            'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf',
        ],
    ),
    (
        'test-firewall-pf-dns.py (FreeBSD == OPNsense)',
        [
            'freebsd-src-snapshot/pkg/qubes-vm-agent/test/unit/test-firewall-pf-dns.py',
            'opnsense-src-snapshot/pkg/qubes-vm-agent/test/unit/test-firewall-pf-dns.py',
        ],
    ),
    (
        'OPNsense 50-qubes (guest == opn-guest)',
        [
            'opnsense-src-snapshot/guest/50-qubes',
            'opnsense-src-snapshot/pkg/qubes-vm-agent/opn-guest/50-qubes',
        ],
    ),
]

for label, rels in identical_groups:
    blobs = [read_bytes(r) for r in rels]
    check('identical ' + label, all(b == blobs[0] for b in blobs[1:]), ', '.join(rels))

# 2. FreeBSD and OPNsense vif-route-qubes executable body parity (ignoring comment lines)
def exec_lines(rel):
    return [l for l in (ROOT / rel).read_text(encoding='utf-8').splitlines() if not l.lstrip().startswith('#')]

check(
    'vif-route-qubes executable body parity (FreeBSD == OPNsense)',
    exec_lines('freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/xen/scripts/vif-route-qubes')
    == exec_lines('opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/share/qubes/netvm/vif-route-qubes'),
)

# 3. OPNsense qubes-opn-netvm V4SUM matches shipped vif-route-qubes SHA-256
opn_vif_path = ROOT / 'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/share/qubes/netvm/vif-route-qubes'
opn_vif_sha = hashlib.sha256(opn_vif_path.read_bytes()).hexdigest()
opn_netvm_txt = (ROOT / 'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/sbin/qubes-opn-netvm').read_text(encoding='utf-8')
m = re.search(r'^V4SUM=([0-9a-f]{64})$', opn_netvm_txt, re.M)
check(
    'qubes-opn-netvm V4SUM matches shipped vif-route-qubes sha256',
    bool(m and m.group(1) == opn_vif_sha),
    'expected={} got={}'.format(opn_vif_sha, m.group(1) if m else None),
)

# 4. Run test-firewall-pf-dns.py against all three OS qubes-firewall-pf implementations
test_script = ROOT / 'freebsd-src-snapshot/pkg/qubes-vm-agent/test/unit/test-firewall-pf-dns.py'
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
for os_name, pf_rel in [
    ('openbsd', 'openbsd/agent/qubes-vm-agent/files/usr/local/lib/qubes-agent/qubes-firewall-pf'),
    ('freebsd', 'freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf'),
    ('opnsense', 'opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf'),
]:
    res = subprocess.run(
        [sys.executable, '-B', str(test_script), str(ROOT / pf_rel)],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    summary = res.stdout.strip().splitlines()[-1] if res.stdout.strip() else res.stderr.strip()
    check(
        'test-firewall-pf-dns.py passes on ' + os_name,
        res.returncode == 0 and '0 fail' in summary,
        summary,
    )

print('TEST-CROSS-OS-PARITY: {} pass, {} fail'.format(passed, failed))
sys.exit(1 if failed else 0)
