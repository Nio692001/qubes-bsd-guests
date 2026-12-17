#!/usr/bin/env python3
"""test-firewall-pf-dns.py [QUBES_FIREWALL_PF] (2026-12-16): the rules qubes-firewall-pf writes
for a client's anchor, checked with a small first-match evaluator of the pf rule forms the worker emits. Runs anywhere with
python3 (FreeBSD or Linux): upstream's qubesagent/firewall.py from this tree with a stand-in qubesdb module, the resolvers
and name lookups stubbed. Cases: local Unbound (resolv.conf 127.0.0.1, client DNS redirected to 127.0.0.1 with a PF tag) and an outside resolver; to-self traffic other than DNS (SSH 22, HTTP 80, the web GUI 443, ...) stays
blocked whatever the client's rules say; the client's rule order still decides DNS (an earlier drop wins); IPv6 likewise.
Last line: TEST-FIREWALL-PF-DNS: n pass, m fail.
"""
import importlib.machinery
import importlib.util
import ipaddress
import os
import re
import sys
from unittest.mock import mock_open, patch
import types

HERE = os.path.dirname(os.path.abspath(__file__))
AGENT = os.path.normpath(os.path.join(HERE, '..', '..'))
PF = sys.argv[1] if len(sys.argv) > 1 else os.path.join(AGENT, 'flavor/freebsd/opt/qubes/bin/qubes-firewall-pf')
PYLIB = os.path.join(AGENT, 'flavor/freebsd/opt/qubes/lib/python')

# stand-in qubesdb (FirewallWorker's constructor is not run; the module only has to import)
qdb = types.ModuleType('qubesdb')
qdb.QubesDB = type('QubesDB', (), {})
sys.modules['qubesdb'] = qdb
sys.path.insert(0, PYLIB)
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader('qubes_firewall_pf', PF)
spec = importlib.util.spec_from_loader('qubes_firewall_pf', loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
mod.OPNSENSE = True

LOCAL4 = {'127.0.0.1', '10.137.0.1', '10.138.7.5', '192.0.2.20'}      # what pf's "self" covers in these cases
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


DNS_ACCEPT = {'action': 'accept', 'specialtarget': 'dns'}
ICMP_ACCEPT = {'action': 'accept', 'proto': 'icmp'}
WEB_ACCEPT = {'action': 'accept', 'proto': 'tcp', 'dstports': '443-443'}
DROP, ACCEPT = {'action': 'drop'}, {'action': 'accept'}
WALL = [P('tcp', a, p) for a in ('127.0.0.1', '10.138.7.5', '10.137.0.1') for p in (22, 80, 443, 8080)] + \
    [P('udp', '10.138.7.5', 123), P('udp', '127.0.0.1', 5353)]

# 1 local Unbound, the usual restricted list: DNS + ICMP + web, policy drop
t = rules_for(['127.0.0.1'], SRC4, [DNS_ACCEPT, ICMP_ACCEPT, WEB_ACCEPT, DROP])
check('1a local resolver: udp 53 to 127.0.0.1 (redirected client DNS) passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
check('1b local resolver: tcp 53 to 127.0.0.1 passes', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass')
check('1c direct port 53 to other local addresses blocked', all(verdict(t, P('udp', d, 53), LOCAL4) == 'block' for d in LOCAL4))
bad = [p for p in WALL if verdict(t, p, LOCAL4) != 'block']
check('1d to-self SSH/HTTP/GUI 443/8080/NTP/mDNS stay blocked although tcp 443 is accepted for the client', not bad, str(bad))
check('1e outside DNS (not a resolver of this qube) falls to the policy drop', verdict(t, P('udp', '9.9.9.9', 53), LOCAL4) == 'block')
check('1f ICMP to self still passes', verdict(t, P('icmp', '10.138.7.5'), LOCAL4) == 'pass')
check('1g forwarded web traffic passes', verdict(t, P('tcp', '203.0.113.9', 443), LOCAL4) == 'pass')
check('1h the dynamic to-(self) block and icmp pass are in the anchor',
      'block return in quick on qubes_vif from {} to (self)'.format(SRC4) in t and
      'pass in quick on qubes_vif inet proto icmp from {} to (self)'.format(SRC4) in t)
local_pass = [line for line in t.splitlines() if line.startswith('pass') and '127.0.0.1' in line]
check('1i the local exception before the self block requires the redirect tag',
      local_pass and local_pass[0].endswith('port 53 tagged QUBES_DNS') and
      'proto { tcp udp }' in local_pass[0] and ' to self' not in t and ' to (self) port ' not in t, t)

# 2 no DNS rule, policy drop: DNS to the local resolver is refused
t = rules_for(['127.0.0.1'], SRC4, [ICMP_ACCEPT, DROP])
check('2a no specialtarget=dns, policy drop: udp 53 to 127.0.0.1 blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)
check('2b ... and to an own address', verdict(t, P('udp', '10.138.7.5', 53), LOCAL4) == 'block')

# 3 the client's order decides: an earlier udp 53 drop wins over the later DNS accept
t = rules_for(['127.0.0.1'], SRC4, [{'action': 'drop', 'proto': 'udp', 'dstports': '53-53'}, DNS_ACCEPT, ACCEPT])
check('3a earlier drop udp/53 wins for the local resolver', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)
check('3b tcp 53 still passes (the drop was udp only)', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass')
check('3c to-self 443 blocked with policy accept', verdict(t, P('tcp', '10.138.7.5', 443), LOCAL4) == 'block')

# 4 policy accept, no rules: DNS to the local resolver allowed, everything else to self refused
t = rules_for(['127.0.0.1'], SRC4, [ACCEPT])
check('4a policy accept: udp 53 to 127.0.0.1 passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
bad = [p for p in WALL if verdict(t, p, LOCAL4) != 'block']
check('4b policy accept: SSH/HTTP/GUI to self blocked', not bad, str(bad))

# 5 outside resolver (resolv.conf 9.9.9.9): unchanged behaviour, own-address DNS not opened
t = rules_for(['9.9.9.9'], SRC4, [DNS_ACCEPT, DROP])
check('5a outside resolver: udp 53 to it passes', verdict(t, P('udp', '9.9.9.9', 53), LOCAL4) == 'pass', t)
check('5b outside resolver: udp 53 to an own address blocked', verdict(t, P('udp', '10.138.7.5', 53), LOCAL4) == 'block')
check('5c outside resolver: tcp 443 to self blocked', verdict(t, P('tcp', '127.0.0.1', 443), LOCAL4) == 'block')

# 6 a DNS rule limited to another address does not open the local resolver
t = rules_for(['127.0.0.1'], SRC4, [{'action': 'accept', 'specialtarget': 'dns', 'dst4': '9.9.9.9/32'}, DROP])
check('6a dns rule with dst4 elsewhere: local resolver blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)

# 7 a port range rule covering 53 opens DNS to the resolver only (as it would for a forwarded resolver)
t = rules_for(['127.0.0.1'], SRC4, [{'action': 'accept', 'proto': 'udp', 'dstports': '50-60'}, DROP])
check('7a udp 50-60 accept: udp 53 to the local resolver passes', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'pass', t)
check('7b udp 50-60 accept: udp 55 to self blocked', verdict(t, P('udp', '127.0.0.1', 55), LOCAL4) == 'block')
check('7c udp 50-60 accept: tcp 53 to the local resolver blocked (udp only)', verdict(t, P('tcp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block')

# 8 FreeBSD (no OPNsense tag), IPv6 client, resolver ::1
mod.OPNSENSE = False
t = rules_for(['::1'], SRC6, [DNS_ACCEPT, DROP])
check('8a IPv6: udp 53 to ::1 passes', verdict(t, P('udp', '::1', 53, SRC6), LOCAL6) == 'pass', t)
check('8b IPv6: tcp 443 to an own address blocked', verdict(t, P('tcp', 'fd09:24ef:4179::a8a:1', 443, SRC6), LOCAL6) == 'block')
check('8c IPv6: ICMPv6 to self passes', verdict(t, P('icmp6', 'fd09:24ef:4179::a8a:1', None, SRC6), LOCAL6) == 'pass')

mod.OPNSENSE = True
t_v6 = rules_for(['::1'], SRC6, [DNS_ACCEPT, DROP])
check('8d IPv6 OPNsense emits dynamic to-(self) block and refuses ::1/443',
      'to (self)' in t_v6 and ' to self' not in t_v6 and
      verdict(t_v6, P('udp', '::1', 53, SRC6), LOCAL6) == 'block' and
      verdict(t_v6, P('tcp', 'fd09:24ef:4179::a8a:1', 443, SRC6), LOCAL6) == 'block', t_v6)
# 9 no resolver known at all: nothing to self but ICMP
t = rules_for([], SRC4, [DNS_ACCEPT, ACCEPT])
check('9a no resolver: udp 53 to 127.0.0.1 blocked', verdict(t, P('udp', '127.0.0.1', 53, tag='QUBES_DNS'), LOCAL4) == 'block', t)

# Exercise the actual resolver reader, including whitespace, malformed lines,
# the OPNsense QubesDB override and the IPv4 redirect for IPv6-only localhost.
def from_config(config, rules, db=None):
    w = mod.PfWorker.__new__(mod.PfWorker)
    w.qdb = types.SimpleNamespace(read=(db or {}).get)
    with patch('builtins.open', mock_open(read_data=config)):
        return w.prepare_rules(SRC4, rules)[0]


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
                 dict(DROP, specialtarget='dns', dstports='50-60')):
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
mod.OPNSENSE = False
t = from_config(config, [DNS_ACCEPT, DROP])
check('14 FreeBSD untagged local resolver', verdict(t, P('udp', '127.0.0.1', 53), LOCAL4) == 'pass')

print('TEST-FIREWALL-PF-DNS: {} pass, {} fail'.format(passed, failed))
sys.exit(1 if failed else 0)
