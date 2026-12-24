#!/usr/bin/env python3
"""test-firewall-pf-dns.py [QUBES_FIREWALL_PF]: unit tests for BSD qubes-firewall-pf,
qubesagent/firewall.py, and qubesdb.py across OpenBSD, FreeBSD, and OPNsense stacks.
Runs offline with python3 (no root, no pfctl).
Last line: TEST-FIREWALL-PF-DNS: n pass, m fail.
"""
import importlib.machinery
import importlib.util
import io
import ipaddress
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
import types
from unittest.mock import mock_open, patch

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
AGENT = os.path.normpath(os.path.join(HERE, '..', '..'))
PF = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(AGENT, 'flavor/freebsd/opt/qubes/bin/qubes-firewall-pf')
IS_OPENBSD = ('/openbsd/' in PF.replace('\\', '/'))
if IS_OPENBSD:
    PYLIB = os.path.dirname(PF)
else:
    PYLIB = os.path.normpath(os.path.join(os.path.dirname(PF), '..', 'lib', 'python'))

def _load_mod(name, path):
    ldr = importlib.machinery.SourceFileLoader(name, path)
    sp = importlib.util.spec_from_loader(name, ldr)
    m = importlib.util.module_from_spec(sp)
    sys.modules[name] = m
    ldr.exec_module(m)
    return m

real_qdb = _load_mod('qubesdb', os.path.join(PYLIB, 'qubesdb.py'))
qa_pkg = types.ModuleType('qubesagent')
qa_pkg.__path__ = [os.path.join(PYLIB, 'qubesagent')]
sys.modules['qubesagent'] = qa_pkg
fw_mod = _load_mod('qubesagent.firewall', os.path.join(PYLIB, 'qubesagent', 'firewall.py'))
qa_pkg.firewall = fw_mod
mod = _load_mod('qubes_firewall_pf', PF)

# All test addresses use RFC 5737 / Qubes-internal / documentation ranges only.
LOCAL4 = {'127.0.0.1', '10.137.0.1', '198.51.100.5', '192.0.2.20'}
LOCAL6 = {'::1', 'fd09:24ef:4179::a8a:1'}
SRC4, SRC6 = '10.137.0.10', 'fd09:24ef:4179::a89:a'

passed = failed = 0


def check(name, cond, detail=''):
    global passed, failed
    if cond:
        passed += 1
        print('PASS ' + name)
    else:
        failed += 1
        print('FAIL ' + name + (': ' + detail if detail else ''))


def worker(dns):
    w = mod.PfWorker.__new__(mod.PfWorker)
    w.dns_addresses = lambda family=None: iter([d for d in dns if (':' in d) == (family == 6)])
    w.resolve_dns = lambda fqdn, family: [(None, None, None, None, ('198.51.100.7', 0))] if family == 4 else \
        [(None, None, None, None, ('2001:db8::7', 0, 0, 0))]
    return w


LINE = re.compile(r'^(?P<act>pass|block(?: return(?:-icmp6? \([a-z-]+\))?)?) in quick on qubes_vif'
                  r'(?: (?P<fam>inet6?))?(?: proto (?P<proto>\{ [a-z0-9 ]+ \}|[a-z0-9]+))?'
                  r' from (?P<src>\S+) to (?P<dst>\(self\)|self|any|\{ [^}]+ \})'
                  r'(?: port (?P<port>\d+(?::\d+)?))?(?: icmp6?-type (?P<it>\d+))?(?: tagged (?P<tag>\w+))?$')


def parse(text):
    rules = []
    for l in text.strip().splitlines():
        m = LINE.match(l)
        if not m:
            raise AssertionError('rule form not understood: ' + l)
        rules.append(m.groupdict())
    return rules


def matches(r, pkt, local):
    if r['tag'] and r['tag'] != pkt.get('tag'):
        return False
    if r['fam']:
        if (r['fam'] == 'inet6') != (':' in pkt['dst']):
            return False
    if r['proto']:
        protos = r['proto'].strip('{} ').split()
        if pkt['proto'] not in protos:
            return False
    if r['src'] != pkt['src']:
        return False
    d = r['dst']
    a = ipaddress.ip_address(pkt['dst'])
    if d in ('self', '(self)'):
        if pkt['dst'] not in local:
            return False
    elif d != 'any':
        nets = [x.strip() for x in d.strip('{} ').split(',')]
        if not any(n != 'self' and a.version == ipaddress.ip_network(n).version and a in ipaddress.ip_network(n)
                   for n in nets) and not ('self' in nets and pkt['dst'] in local):
            return False
    if r['port']:
        if pkt['proto'] not in ('tcp', 'udp') or pkt.get('port') is None:
            return False
        lo, _, hi = r['port'].partition(':')
        if not int(lo) <= pkt['port'] <= int(hi or lo):
            return False
    if r['it'] and str(pkt.get('it')) != r['it']:
        return False
    return True


def verdict(text, pkt, local):
    for r in parse(text):
        if matches(r, pkt, local):
            return 'pass' if r['act'] == 'pass' else 'block'
    return 'nomatch'


def P(proto, dst, port=None, src=SRC4, tag=None):
    return {'tag': tag, 'proto': proto, 'dst': dst, 'port': port, 'src': src}


def rules_for(dns, src, rules):
    text, _ = worker(dns).prepare_rules(src, [dict(r) for r in rules])
    return text


def from_config(config, rules, db=None, src=SRC4):
    w = mod.PfWorker.__new__(mod.PfWorker)
    w.qdb = types.SimpleNamespace(read=(db or {}).get)
    with patch('builtins.open', mock_open(read_data=config)):
        return w.prepare_rules(src, [dict(r) for r in rules])[0]


DNS_ACCEPT = {'action': 'accept', 'specialtarget': 'dns'}
ICMP_ACCEPT = {'action': 'accept', 'proto': 'icmp'}
WEB_ACCEPT = {'action': 'accept', 'proto': 'tcp', 'dstports': '443-443'}
DROP, ACCEPT = {'action': 'drop'}, {'action': 'accept'}
WALL = [P('tcp', a, p) for a in ('127.0.0.1', '198.51.100.5', '10.137.0.1') for p in (22, 80, 443, 8080)] + \
    [P('udp', '198.51.100.5', 123), P('udp', '127.0.0.1', 5353)]

# ---- OPNsense-specific tagged local-Unbound checks (FreeBSD/OPNsense backend only) ----
if not IS_OPENBSD:
    mod.OPNSENSE = True
    t = rules_for(['127.0.0.1'], SRC4, [DNS_ACCEPT, ICMP_ACCEPT, WEB_ACCEPT, DROP])
    check('1a local resolver: udp 53 to 127.0.0.1 (redirected client DNS) passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
    check('1b local resolver: tcp 53 to 127.0.0.1 passes', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass')
    check('1c direct port 53 to other local addresses blocked', all(verdict(t, P('udp', d, 53), LOCAL4) == 'block' for d in LOCAL4))
    bad = [p for p in WALL if verdict(t, p, LOCAL4) != 'block']
    check('1d to-self SSH/HTTP/GUI 443/8080/NTP/mDNS stay blocked although tcp 443 is accepted for the client', not bad, str(bad))
    check('1e outside DNS (not a resolver of this qube) falls to the policy drop', verdict(t, P('udp', '9.9.9.9', 53), LOCAL4) == 'block')
    check('1f ICMP to self still passes', verdict(t, P('icmp', '198.51.100.5'), LOCAL4) == 'pass')
    check('1g forwarded web traffic passes', verdict(t, P('tcp', '203.0.113.9', 443), LOCAL4) == 'pass')
    check('1h the dynamic to-(self) block and icmp pass are in the anchor',
          'block return in quick on qubes_vif from {} to (self)'.format(SRC4) in t and
          'pass in quick on qubes_vif inet proto icmp from {} to (self)'.format(SRC4) in t)
    local_pass = [line for line in t.splitlines() if line.startswith('pass') and '127.0.0.1' in line]
    check('1i the local exception before the self block requires the redirect tag',
          local_pass and local_pass[0].endswith('port 53 tagged QUBES_DNS') and
          'proto { tcp udp }' in local_pass[0] and ' to self' not in t and ' to (self) port ' not in t, t)

    t = rules_for(['127.0.0.1'], SRC4, [ICMP_ACCEPT, DROP])
    check('2a no specialtarget=dns, policy drop: udp 53 to 127.0.0.1 blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)
    check('2b ... and to an own address', verdict(t, P('udp', '198.51.100.5', 53), LOCAL4) == 'block')

    t = rules_for(['127.0.0.1'], SRC4, [{'action': 'drop', 'proto': 'udp', 'dstports': '53-53'}, DNS_ACCEPT, ACCEPT])
    check('3a earlier drop udp/53 wins for the local resolver', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)
    check('3b tcp 53 still passes (the drop was udp only)', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass')
    check('3c to-self 443 blocked with policy accept', verdict(t, P('tcp', '198.51.100.5', 443), LOCAL4) == 'block')

    t = rules_for(['127.0.0.1'], SRC4, [ACCEPT])
    check('4a policy accept: udp 53 to 127.0.0.1 passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
    bad = [p for p in WALL if verdict(t, p, LOCAL4) != 'block']
    check('4b policy accept: SSH/HTTP/GUI to self blocked', not bad, str(bad))

    t = rules_for(['127.0.0.1'], SRC4, [{'action': 'accept', 'specialtarget': 'dns', 'dst4': '9.9.9.9/32'}, DROP])
    check('6a dns rule with dst4 elsewhere: local resolver blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)

    t = rules_for(['127.0.0.1'], SRC4, [{'action': 'accept', 'proto': 'udp', 'dstports': '50-60'}, DROP])
    check('7a udp 50-60 accept: udp 53 to the local resolver passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
    check('7b udp 50-60 accept: udp 55 to self blocked', verdict(t, P('udp', '127.0.0.1', 55), LOCAL4) == 'block')
    check('7c udp 50-60 accept: tcp 53 to the local resolver blocked (udp only)', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block')

    t_v6 = rules_for(['::1'], SRC6, [DNS_ACCEPT, DROP])
    check('8d IPv6 OPNsense emits dynamic to-(self) block and refuses ::1/443',
          'to (self)' in t_v6 and ' to self' not in t_v6 and
          verdict(t_v6, P('udp', '::1', 53, SRC6), LOCAL6) == 'block' and
          verdict(t_v6, P('tcp', 'fd09:24ef:4179::a8a:1', 443, SRC6), LOCAL6) == 'block', t_v6)

    t = rules_for([], SRC4, [DNS_ACCEPT, ACCEPT])
    check('9a no resolver: udp 53 to 127.0.0.1 blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)

    config = 'nameserver 127.0.0.1.bad\nnameserver\t  127.0.0.1 # Unbound\n'
    for proto in ('tcp', 'udp'):
        direct = P(proto, '127.0.0.1', 53)
        redirected = dict(direct, tag='QUBES_DNS')
        for policy in ([DNS_ACCEPT, DROP], [ACCEPT]):
            t = from_config(config, policy)
            check('10 tagged {} allowed, direct blocked {}'.format(proto, policy),
                  verdict(t, redirected, LOCAL4) == 'pass' and
                  all(verdict(t, dict(direct, dst=d), LOCAL4) == 'block' for d in LOCAL4))
            check('10 tag never opens non-DNS {}'.format(proto),
                  all(verdict(t, dict(p, tag='QUBES_DNS'), LOCAL4) == 'block' for p in WALL))
        for deny in (DROP, dict(DROP, specialtarget='dns'), dict(DROP, dst4='127.0.0.0/8'),
                     dict(DROP, specialtarget='dns', dstports='53-53'),
                     dict(DROP, dstports='50-60')):
            t = from_config(config, [deny, DNS_ACCEPT, ACCEPT])
            check('11 earlier {} drop wins {}'.format(proto, deny), verdict(t, redirected, LOCAL4) == 'block')
        t = from_config('nameserver ::1\n', [DNS_ACCEPT, DROP])
        check('12 ::1 selects IPv4 redirect ' + proto, verdict(t, redirected, LOCAL4) == 'pass')
        for extra, db in [('nameserver 9.9.9.9\n', {}), ('', {'/qubes-primary-dns': b'9.9.9.9'}),
                          ('', {'/qubes-primary-dns': b'9.9.9.9\n'})]:
            t = from_config(config + extra, [DNS_ACCEPT, DROP], db)
            check('13 external resolver takes priority {} {}'.format(proto, db),
                  verdict(t, redirected, LOCAL4) == 'block' and
                  verdict(t, P(proto, '9.9.9.9', 53), LOCAL4) == 'pass')

# ---- Cross-OS (OpenBSD + FreeBSD + OPNsense non-OPNsense mode) checks ----
mod.OPNSENSE = False

# 5 outside resolver
t = rules_for(['9.9.9.9'], SRC4, [DNS_ACCEPT, DROP])
check('5a outside resolver: udp 53 to it passes', verdict(t, P('udp', '9.9.9.9', 53), LOCAL4) == 'pass', t)
check('5b outside resolver: udp 53 to an own address blocked', verdict(t, P('udp', '198.51.100.5', 53), LOCAL4) == 'block')
check('5c outside resolver: tcp 443 to self blocked', verdict(t, P('tcp', '127.0.0.1', 443), LOCAL4) == 'block')

# 8 IPv6 client, resolver ::1 (non-OPNsense)
t = rules_for(['::1'], SRC6, [DNS_ACCEPT, DROP])
check('8a IPv6: udp 53 to ::1 passes', verdict(t, P('udp', '::1', 53, SRC6), LOCAL6) == 'pass', t)
check('8b IPv6: tcp 443 to an own address blocked', verdict(t, P('tcp', 'fd09:24ef:4179::a8a:1', 443, SRC6), LOCAL6) == 'block')
check('8c IPv6: ICMPv6 to self passes', verdict(t, P('icmp6', 'fd09:24ef:4179::a8a:1', None, SRC6), LOCAL6) == 'pass')

config = 'nameserver 127.0.0.1.bad\nnameserver\t  127.0.0.1 # Unbound\n'
t = from_config(config, [DNS_ACCEPT, DROP])
check('14 untagged local resolver passes in non-OPNsense mode', verdict(t, P('udp', '127.0.0.1', 53), LOCAL4) == 'pass')

# T-079: dynamic to (self) + broadcast / multicast / loopback / link-local blocking under policy=accept
t4 = rules_for(['9.9.9.9'], SRC4, [ACCEPT])
check('15a IPv4 uses dynamic to (self) and never static to self',
      'to (self)' in t4 and ' to self' not in t4, t4)
check('15b IPv4 blocks broadcast 255.255.255.255 under policy accept',
      verdict(t4, P('udp', '255.255.255.255', 53), LOCAL4) == 'block', t4)
check('15c IPv4 blocks multicast 224.0.0.251 under policy accept',
      verdict(t4, P('udp', '224.0.0.251', 5353), LOCAL4) == 'block', t4)
check('15d IPv4 blocks loopback 127.0.0.2 under policy accept',
      verdict(t4, P('tcp', '127.0.0.2', 8082), LOCAL4) == 'block', t4)
check('15e IPv4 blocks post-load own address via dynamic (self)',
      verdict(t4, P('tcp', '169.254.0.1', 22), LOCAL4 | {'169.254.0.1'}) == 'block', t4)

t6 = rules_for(['2001:db8::53'], SRC6, [ACCEPT])
check('15f IPv6 uses dynamic to (self) and never static to self',
      'to (self)' in t6 and ' to self' not in t6, t6)
check('15g IPv6 blocks ::1 under policy accept',
      verdict(t6, P('tcp', '::1', 8082, SRC6), LOCAL6) == 'block', t6)
check('15h IPv6 blocks multicast ff02::fb UDP/5353 under policy accept',
      verdict(t6, P('udp', 'ff02::fb', 5353, SRC6), LOCAL6) == 'block', t6)
check('15i IPv6 blocks link-local fe80::1 TCP/22 under policy accept',
      verdict(t6, P('tcp', 'fe80::1', 22, SRC6), LOCAL6) == 'block', t6)

# T-078: strict resolv.conf parsing (tabs, double spaces, comments, scoped IPv6, metacharacters, missing file)
bad_resolv = (
    'nameserver\t192.0.2.53 # resolvd: vio0\n'
    'nameserver  198.51.100.53\n'
    'nameserver fe80::1%em0\n'
    'nameserver 1.2.3.4}to_any#\n'
    'nameserver 2001:db8::53 # v6\n'
)
w_r = mod.PfWorker.__new__(mod.PfWorker)
w_r.qdb = types.SimpleNamespace(read=lambda k: None)
with patch('builtins.open', mock_open(read_data=bad_resolv)):
    d4 = list(w_r.dns_addresses(4))
    d6 = list(w_r.dns_addresses(6))
check('16a resolv.conf strict IPv4 parsing handles tabs, double spaces, comments, metacharacters',
      d4 == ['192.0.2.53', '198.51.100.53'], repr(d4))
check('16b resolv.conf strict IPv6 parsing ignores IPv4-with-colon-comment and scoped link-local',
      d6 == ['2001:db8::53'], repr(d6))
with patch('builtins.open', side_effect=FileNotFoundError('missing')):
    check('16c missing resolv.conf returns empty list without crashing',
          list(w_r.dns_addresses(4)) == [] and list(w_r.dns_addresses(6)) == [])

# T-087: specialtarget validation + unified exact-53 contract
def raises_parse(src, rules):
    try:
        worker(['9.9.9.9']).prepare_rules(src, rules)
        return False
    except fw_mod.RuleParseError:
        return True

check('17a unknown specialtarget raises RuleParseError',
      raises_parse(SRC4, [{'action': 'accept', 'specialtarget': 'unknown'}, DROP]))
check('17b empty specialtarget raises RuleParseError',
      raises_parse(SRC4, [{'action': 'accept', 'specialtarget': ''}, DROP]))
t_dns_range = rules_for(['9.9.9.9'], SRC4, [{'action': 'accept', 'specialtarget': 'dns', 'dstports': '50-60'}, DROP])
check('17c specialtarget=dns with dstports=50-60 skipped per upstream exact-53 contract',
      verdict(t_dns_range, P('udp', '9.9.9.9', 53), LOCAL4) == 'block', t_dns_range)
t_dns_53 = rules_for(['9.9.9.9'], SRC4, [{'action': 'accept', 'specialtarget': 'dns', 'dstports': '53-53'}, DROP])
check('17d specialtarget=dns with dstports=53-53 matches port 53',
      verdict(t_dns_53, P('udp', '9.9.9.9', 53), LOCAL4) == 'pass', t_dns_53)

# T-085 & T-088: strict source, dstports, icmptype, dst6 %scope validation
for label, bad_src in [
    ('injected newline', '10.137.0.5 to any\npass in quick all\n#'),
    ('keyword any', 'any'),
    ('cidr mask', '10.137.0.5/24'),
    ('scoped v6', 'fe80::1%em0'),
    ('empty', ''),
]:
    check('18a invalid source rejected ({})'.format(label), raises_parse(bad_src, [DROP]))

for bad_dp in ('80-', '-80', '100-50', '65536', '0-70000', '53-53-53', '²', '٥٣', ''):
    check('18b invalid dstports rejected ({!r})'.format(bad_dp),
          raises_parse(SRC4, [{'action': 'accept', 'proto': 'tcp', 'dstports': bad_dp}, DROP]))

for bad_it in ('256', '-1', '²', '999', ''):
    check('18c invalid icmptype rejected ({!r})'.format(bad_it),
          raises_parse(SRC4, [{'action': 'accept', 'proto': 'icmp', 'icmptype': bad_it}, DROP]))

check('18d dst6 with %scope rejected',
      raises_parse(SRC6, [{'action': 'accept', 'dst6': 'fe80::1%em0/128'}, DROP]))
check('18e expire option rejected (dom0 owns expiry)',
      raises_parse(SRC4, [{'action': 'accept', 'expire': '9999999999'}, DROP]))

# T-086: integer port range comparison in FirewallWorker.is_blocked()
fw_base = fw_mod.FirewallWorker.__new__(fw_mod.FirewallWorker)
fw_base.dns_addresses = lambda family=None: iter(['9.9.9.9'])
check('19a is_blocked port 90 in 80-100 is allowed (not blocked)',
      fw_base.is_blocked([{'action': 'accept', 'proto': 'tcp', 'dstports': '80-100'}, DROP],
                         ('tcp', '198.51.100.1', '90'), {}) is False)
check('19b is_blocked port 80 in 9-100 is allowed (not blocked)',
      fw_base.is_blocked([{'action': 'accept', 'proto': 'tcp', 'dstports': '9-100'}, DROP],
                         ('tcp', '198.51.100.1', '80'), {}) is False)
check('19c is_blocked port 101 outside 80-100 is blocked',
      fw_base.is_blocked([{'action': 'accept', 'proto': 'tcp', 'dstports': '80-100'}, DROP],
                         ('tcp', '198.51.100.1', '101'), {}) is True)

# T-085: handle_addr fails closed on malformed records and failing /default-user
for label, bad_entries in [
    ('double space', {'/qubes-firewall/10.137.0.10/policy': b'accept', '/qubes-firewall/10.137.0.10/0000': b'action=accept  proto=tcp'}),
    ('missing eq', {'/qubes-firewall/10.137.0.10/policy': b'accept', '/qubes-firewall/10.137.0.10/0000': b'action=accept bad'}),
    ('double eq', {'/qubes-firewall/10.137.0.10/policy': b'accept', '/qubes-firewall/10.137.0.10/0000': b'action=accept a=b=c'}),
    ('bad utf8', {'/qubes-firewall/10.137.0.10/policy': b'\xff\xfe'}),
]:
    w_h = mod.PfWorker.__new__(mod.PfWorker)
    w_h.log = types.SimpleNamespace(error=lambda *a: None, warning=lambda *a: None)
    w_h.qdb = types.SimpleNamespace(
        multiread=lambda p, e=bad_entries: dict(e),
        read=lambda p: (_ for _ in ()).throw(real_qdb.Error('fail /default-user')),
        write=lambda p, v: None,
        rm=lambda p: None,
    )
    applied = []
    w_h.apply_rules = lambda addr, rules, a=applied: a.append((addr, rules))
    w_h.handle_addr(SRC4)
    check('20a handle_addr fails closed ({})'.format(label),
          applied == [(SRC4, [{'action': 'drop'}])], repr(applied))

# T-080: qubesdb.write() raises Error(0, 'Error') and long dsthost does not crash
q_inst = real_qdb.QubesDB()
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-write'], 1, b'', b'')):
    try:
        q_inst.write('/dns/' + SRC6 + '/' + 'a' * 40 + '.example.com', "{'2001:db8::7/128'}")
        check('21a qubesdb.write raises Error(0, "Error")', False)
    except real_qdb.Error as exc:
        check('21a qubesdb.write raises Error(0, "Error")', exc.args == (0, 'Error'), repr(exc.args))

w_dns = fw_mod.FirewallWorker.__new__(fw_mod.FirewallWorker)
w_dns.qdb = q_inst
w_dns.log = types.SimpleNamespace(error=lambda *a: None, warning=lambda *a: None)
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-write'], 1, b'', b'')):
    try:
        w_dns.update_dns_info(SRC6, {'a' * 40 + '.example.com': {'2001:db8::7/128'}})
        check('21b base FirewallWorker.update_dns_info tolerates >64-byte path', True)
    except Exception as exc:
        check('21b base FirewallWorker.update_dns_info tolerates >64-byte path', False, repr(exc))

w_pfdns = mod.PfWorker.__new__(mod.PfWorker)
w_pfdns.qdb = q_inst
w_pfdns.log = types.SimpleNamespace(error=lambda *a: None, warning=lambda *a: None)
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-write'], 1, b'', b'')):
    # Exact 64-byte path: len('/dns/10.137.0.10/') = 17, plus 47 chars = 64
    w_pfdns.update_dns_info(SRC4, {'a' * 47: {'198.51.100.7/32'}})
    check('21c PfWorker.update_dns_info tolerates exact 64-byte path', True)

# T-085 & T-088: qubesdb multiread exit-2, escaped newline, duplicate-key rejection, -- arg
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-multiread'], 2, b'', b'')) as m_run:
    res_mr = q_inst.multiread('/qubes-firewall/10.137.0.10/')
    cmd_mr = m_run.call_args[0][0]
    check('22a multiread maps exit 2 to {} and omits -r with --',
          res_mr == {} and '-r' not in cmd_mr and '--' in cmd_mr, repr(cmd_mr))
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-list'], 2, b'', b'')) as m_run:
    res_ls = q_inst.list('/qubes-firewall/')
    check('22b list maps exit 2 to [] with --', res_ls == [] and '--' in m_run.call_args[0][0])
escaped_payload = b'/qubes-firewall/10.137.0.5/0000 = action=drop\\n/qubes-firewall/10.137.0.5/policy = accept\n/qubes-firewall/10.137.0.5/policy = drop\n'
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-multiread'], 0, escaped_payload, b'')):
    parsed_mr = q_inst.multiread('/qubes-firewall/10.137.0.5/')
    check('22c escaped newline in value does not overwrite policy',
          parsed_mr.get('/qubes-firewall/10.137.0.5/policy') == b'drop', repr(parsed_mr))
dup_payload = b'/qubes-firewall/10.137.0.5/policy = drop\n/qubes-firewall/10.137.0.5/policy = accept\n'
with patch.object(real_qdb.subprocess, 'run', return_value=subprocess.CompletedProcess(['qubesdb-multiread'], 0, dup_payload, b'')):
    try:
        q_inst.multiread('/qubes-firewall/10.137.0.5/')
        check('22d duplicate key in multiread raises Error', False)
    except real_qdb.Error:
        check('22d duplicate key in multiread raises Error', True)

# T-091: watch() buffer reset, signal unmasking, close() idempotency, catch-up pass
q_w = real_qdb.QubesDB()
q_w._buf = b'partial_stale'
kills = []
waits = []
class FakeWatchProc:
    def __init__(self):
        self.stdout = io.BytesIO(b'')
    def kill(self):
        kills.append(1)
    def wait(self, timeout=None):
        waits.append(1)
with patch.object(real_qdb.subprocess, 'Popen', return_value=FakeWatchProc()) as m_popen:
    q_w.watch('/qubes-firewall/')
    kw = m_popen.call_args[1]
    check('23a watch() resets _buf and passes preexec_fn signal unmask',
          q_w._buf == b'' and callable(kw.get('preexec_fn')))
q_w.close()
q_w.close()
check('23b close() kills and waits exactly once (idempotent)', len(kills) == 1 and len(waits) == 1)

# T-091 (N3): post-registration catch-up pass observes an update that landed during watch() registration
import errno as _errno
_fake_now = [100.0]
_targets = [SRC4]
_initial_snapshot = []
_handled_events = []
_connected_calls = []
_watch_paths = []
_read_watch_calls = [0]

class _CatchupQDB:
    def watch(self, path):
        _watch_paths.append(path)
        if path == '/connected-ips6':
            # Update lands while the last watch is registering (no event delivered on watch stdout).
            _targets.append('10.137.0.55')
    def read_watch(self):
        _read_watch_calls[0] += 1
        if _read_watch_calls[0] == 1:
            _fake_now[0] += 1.0
            raise OSError(_errno.EINTR, 'no watch event')
        _catchup_worker.terminate_requested = True
        raise OSError(_errno.EINTR, 'done')

class _CatchupWorker(fw_mod.FirewallWorker):
    def init(self):
        self.qdb = _CatchupQDB()
    def run_firewall_dir(self):
        pass
    def is_custom_persist_enabled(self):
        return True
    def sd_notify(self, msg):
        pass
    def list_targets(self):
        if not _initial_snapshot:
            _initial_snapshot.extend(_targets)
            return [SRC4]
        return list(_targets)
    def handle_addr(self, addr):
        _handled_events.append((_read_watch_calls[0], addr))
    def update_connected_ips(self, family):
        _connected_calls.append((_read_watch_calls[0], family))
    def cleanup(self):
        pass

_catchup_worker = _CatchupWorker.__new__(_CatchupWorker)
with patch.object(fw_mod.time, 'monotonic', side_effect=lambda: _fake_now[0]):
    _catchup_worker.main()
_catchup_addrs = [addr for call_n, addr in _handled_events if call_n == 1]
_initial_addrs = [addr for call_n, addr in _handled_events if call_n == 0]
check('23c post-registration catch-up observes target added during watch() registration',
      '10.137.0.55' not in _initial_addrs and
      '10.137.0.55' in _catchup_addrs and
      _connected_calls.count((0, 4)) == 1 and _connected_calls.count((1, 4)) == 1 and
      _connected_calls.count((0, 6)) == 1 and _connected_calls.count((1, 6)) == 1 and
      _read_watch_calls[0] == 2,
      repr((_handled_events, _connected_calls, _read_watch_calls)))

# T-095: apply_rules digest deduplication calls pfctl -k only on rule change, and handles read-only state dir
with tempfile.TemporaryDirectory() as td:
    orig_state = mod.STATE
    mod.STATE = os.path.join(td, 'fw-rules')
    try:
        w_ap = worker(['9.9.9.9'])
        w_ap.log = types.SimpleNamespace(error=lambda *a: None, warning=lambda *a: None)
        w_ap.qdb = types.SimpleNamespace(rm=lambda p: None, write=lambda p, v: None)
        pf_loads = []
        pf_kills = []
        w_ap.pfctl = lambda *a, rules=None: pf_loads.append((a, rules))
        def fake_subproc_run(cmd, **kw):
            if '-k' in cmd:
                pf_kills.append(cmd)
            return subprocess.CompletedProcess(cmd, 0, b'', b'')
        with patch.object(mod.subprocess, 'run', side_effect=fake_subproc_run):
            w_ap.apply_rules(SRC4, [DNS_ACCEPT, DROP])
            w_ap.apply_rules(SRC4, [DNS_ACCEPT, DROP])
        check('24a double apply_rules with identical rules calls pfctl -k once',
              len(pf_loads) == 2 and len(pf_kills) == 1, 'kills={}'.format(len(pf_kills)))
        # Unwritable state dir must not crash apply_rules
        mod.STATE = '/proc/nonexistent/readonly-state'
        with patch.object(mod.subprocess, 'run', side_effect=fake_subproc_run):
            w_ap.apply_rules(SRC4, [DROP])
        check('24b unwritable state dir does not crash apply_rules', True)
    finally:
        mod.STATE = orig_state

print('TEST-FIREWALL-PF-DNS: {} pass, {} fail'.format(passed, failed))
sys.exit(1 if failed else 0)
