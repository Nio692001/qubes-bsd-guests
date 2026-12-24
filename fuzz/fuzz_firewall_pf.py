#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Structure-aware and differential fuzzer across all three BSD copies of
firewall.py, qubes-firewall-pf, and qubesdb.py (OpenBSD, FreeBSD, OPNsense).

Runs locally on Python 3 without a C compiler or root privileges.
"""
import argparse
import importlib.machinery
import importlib.util
import io
import ipaddress
import json
import os
import random
import re
import subprocess
import sys
import time
import types
from pathlib import Path
from unittest.mock import patch

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent

TREE_PATHS = {
    "openbsd": {
        "firewall": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/lib/qubes-agent/qubesagent/firewall.py",
        "pf": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/lib/qubes-agent/qubes-firewall-pf",
        "qubesdb": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/lib/qubes-agent/qubesdb.py",
    },
    "freebsd": {
        "firewall": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py",
        "pf": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf",
        "qubesdb": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesdb.py",
    },
    "opnsense": {
        "firewall": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py",
        "pf": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf",
        "qubesdb": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesdb.py",
    },
}

STRICT_PF_LINE = re.compile(
    r"^(?:pass|block(?: return(?:-icmp6? \([a-z-]+\))?)?) in quick on qubes_vif"
    r"(?: (?:inet6?))?(?: proto (?:\{ (?:tcp|udp|icmp|icmp6)(?: (?:tcp|udp|icmp|icmp6))* \}|tcp|udp|icmp|icmp6))?"
    r" from (?P<src>[0-9a-fA-F:.]+) to (?P<dst>\(self\)|self|any|\{ [0-9a-fA-F:., /]+ \})"
    r"(?: port (?P<port>[0-9]+(?::[0-9]+)?))?"
    r"(?: icmp6?-type (?P<it>[0-9]+))?"
    r"(?: tagged [A-Z0-9_]+)?$"
)


def load_module_from_file(mod_name, file_path):
    loader = importlib.machinery.SourceFileLoader(mod_name, str(file_path))
    spec = importlib.util.spec_from_loader(mod_name, loader)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[mod_name] = mod
    loader.exec_module(mod)
    return mod


def load_stack(os_name):
    paths = TREE_PATHS[os_name]
    qdb_mod = load_module_from_file(f"_fuzz_qdb_{os_name}", paths["qubesdb"])

    # Temporarily bind qubesdb and qubesagent.firewall so imports resolve to this tree.
    saved_qdb = sys.modules.get("qubesdb")
    saved_qa = sys.modules.get("qubesagent")
    saved_qaf = sys.modules.get("qubesagent.firewall")
    saved_path = list(sys.path)
    try:
        sys.modules["qubesdb"] = qdb_mod
        qa_pkg = types.ModuleType("qubesagent")
        qa_pkg.__path__ = []
        sys.modules["qubesagent"] = qa_pkg
        fw_mod = load_module_from_file(f"_fuzz_fw_{os_name}", paths["firewall"])
        sys.modules["qubesagent.firewall"] = fw_mod
        qa_pkg.firewall = fw_mod
        pf_mod = load_module_from_file(f"_fuzz_pf_{os_name}", paths["pf"])
        if hasattr(pf_mod, "OPNSENSE"):
            pf_mod.OPNSENSE = os_name == "opnsense"
        return {"qubesdb": qdb_mod, "firewall": fw_mod, "pf": pf_mod}
    finally:
        sys.path[:] = saved_path
        for k, v in (
            ("qubesdb", saved_qdb),
            ("qubesagent", saved_qa),
            ("qubesagent.firewall", saved_qaf),
        ):
            if v is None:
                sys.modules.pop(k, None)
            else:
                sys.modules[k] = v


class Findings:
    def __init__(self):
        self.items = {}

    def record(self, key, detail, sample):
        if key not in self.items:
            self.items[key] = {"detail": detail, "sample": sample, "count": 1}
        else:
            self.items[key]["count"] += 1


def mutate_string(rng, s):
    if not s:
        return rng.choice(["", " ", "\n", "\t", "\x00", "pass all", ";"])
    b = list(s)
    op = rng.randrange(6)
    idx = rng.randrange(len(b))
    if op == 0:
        b[idx] = rng.choice(["\n", "\r", "\t", ";", "#", "{", "}", " ", "-", ":", "/", "²", "٠"])
    elif op == 1:
        b.insert(idx, rng.choice(["\npass all\n", " to any ", "0", "9", "-", ":", "="]))
    elif op == 2:
        b.pop(idx)
    elif op == 3:
        return s + rng.choice(["-", ":53", "\npass quick all", " # c", "/99", "  "])
    elif op == 4:
        return rng.choice(["", " ", "=", "==", "a=b=c", "bad", "-1", "65536", "99999"])
    return "".join(b)


def gen_source_ip(rng):
    pool = [
        "10.137.0.10",
        "10.137.0.25",
        "fd09:24ef:4179::a89:a",
        "2001:db8::10",
        "10.137.0.10 to any\npass in quick all #",
        "10.137.0.10; pass all",
        "not-an-ip",
        "10.137.0.10/24",
        "",
    ]
    base = rng.choice(pool)
    return mutate_string(rng, base) if rng.random() < 0.25 else base


def gen_rule_dict(rng, v6):
    rule = {"action": rng.choice(["accept", "drop", "accept", "drop", "reject", "pass\npass all"])}
    if rng.random() < 0.6:
        rule["proto"] = rng.choice(["tcp", "udp", "icmp", "icmp6", "gre", "tcp\npass all"])
    if rng.random() < 0.5:
        if v6:
            rule["dst6"] = rng.choice(["2001:db8::/32", "::1/128", "fe80::1%lo0", "2001:db8::1/129", "bad::/32"])
        else:
            rule["dst4"] = rng.choice(["198.51.100.0/24", "127.0.0.1/32", "0.0.0.0/0", "999.1.1.1/32", "1.2.3.4/33"])
    if rng.random() < 0.5:
        rule["dstports"] = rng.choice([
            "53-53", "80-443", "50-60", "0-65535", "65536-65536", "99999",
            "80-70", "80-", "-80", "53-53-53", "²-³", "80\npass all",
        ])
    if rng.random() < 0.4:
        rule["specialtarget"] = rng.choice(["dns", "dns", "unknown_target", "self", ""])
    if rng.random() < 0.3:
        rule["icmptype"] = rng.choice(["8", "0", "255", "256", "99999", "²", "-1", "8\npass all"])
    if rng.random() < 0.2:
        rule["dsthost"] = rng.choice(["example.com", "bad..host", "x" * 80])
    return rule


def gen_resolv_conf(rng):
    lines = [
        "nameserver 9.9.9.9\n",
        "nameserver\t9.9.9.9\n",
        "nameserver  9.9.9.9\n",
        "nameserver 127.0.0.1 # local\n",
        "nameserver ::1\n",
        "nameserver 2001:db8::53\n",
        "nameserver\t2001:db8::53\n",
        "nameserver 1.2.3.4; pass all\n",
        "nameserver 127.0.0.1.bad\n",
        "nameserver\n",
        "nameserver 9.9.9.9 extra_token\n",
    ]
    k = rng.randint(0, 3)
    return "".join(rng.choices(lines, k=k))


def check_pf_output(os_name, source, rules, resolv_txt, text, findings):
    for line in text.splitlines():
        if not line.strip():
            continue
        m = STRICT_PF_LINE.match(line)
        if not m:
            findings.record(
                f"{os_name}:pf_syntax_or_injection",
                f"emitted non-canonical / injected PF line: {line!r}",
                {"os": os_name, "source": source, "rules": rules, "resolv": resolv_txt},
            )
            continue
        # Validate port bounds 0..65535 and lo <= hi
        port = m.group("port")
        if port:
            parts = port.split(":")
            nums = [int(p) for p in parts]
            if any(n < 0 or n > 65535 for n in nums):
                findings.record(
                    f"{os_name}:pf_port_out_of_range",
                    f"port out of 0..65535 range in PF rule: {line!r}",
                    {"os": os_name, "source": source, "rules": rules},
                )
            if len(nums) == 2 and nums[0] > nums[1]:
                findings.record(
                    f"{os_name}:pf_port_inverted_range",
                    f"inverted port range lo>hi in PF rule: {line!r}",
                    {"os": os_name, "source": source, "rules": rules},
                )
        # Validate ICMP type bounds 0..255
        it = m.group("it")
        if it and (int(it) < 0 or int(it) > 255):
            findings.record(
                f"{os_name}:pf_icmptype_out_of_range",
                f"icmptype > 255 in PF rule: {line!r}",
                {"os": os_name, "source": source, "rules": rules},
            )
        # Validate ASCII digits (isdigit() accepts Unicode superscripts/digits!)
        if not line.isascii():
            findings.record(
                f"{os_name}:pf_non_ascii_emitted",
                f"non-ASCII character emitted into PF rule: {line!r}",
                {"os": os_name, "source": source, "rules": rules},
            )


def fuzz_qubesdb_layer(stacks, rng, findings):
    raw_cases = [
        b"/qubes-firewall/10.137.0.10/policy = drop\n",
        b"/qubes-firewall/10.137.0.10/0000 = action=accept\n",
        b"/qubes-firewall/10.137.0.10/0000 = \xff\xfe\xfd\n",
        b"/bad\xffkey = val\n",
        b"/k1 = line1\n/k2 = line2\n",
        b"no_equals_separator_line\n",
        b"",
    ]
    payload = rng.choice(raw_cases)
    if rng.random() < 0.3 and payload:
        ba = bytearray(payload)
        ba[rng.randrange(len(ba))] = rng.randrange(256)
        payload = bytes(ba)

    fake_cp = subprocess.CompletedProcess(["qubesdb-multiread"], 0, stdout=payload, stderr=b"")
    for os_name, st in stacks.items():
        qdb = st["qubesdb"].QubesDB()
        with patch.object(st["qubesdb"].subprocess, "run", return_value=fake_cp):
            try:
                _ = qdb.multiread("/qubes-firewall/10.137.0.10/")
            except UnicodeDecodeError as exc:
                findings.record(
                    f"{os_name}:qubesdb_multiread_utf8_crash",
                    f"uncaught UnicodeDecodeError in qubesdb.multiread: {exc}",
                    {"os": os_name, "stdout_hex": payload.hex()},
                )
            except Exception:
                pass

    # Check watch() stale buffer retention on FreeBSD/OPNsense qubesdb.py
    for os_name in ("freebsd", "opnsense"):
        qdb = stacks[os_name]["qubesdb"].QubesDB()
        qdb._buf = b"stale_event\n"

        class DummyProc:
            def __init__(self):
                self.stdout = io.BytesIO(b"/fresh\n")
            def kill(self):
                pass
            def wait(self):
                pass

        with patch.object(stacks[os_name]["qubesdb"].subprocess, "Popen", return_value=DummyProc()):
            qdb.watch("/qubes-firewall/")
        if qdb._buf != b"":
            findings.record(
                f"{os_name}:qubesdb_watch_stale_buf",
                "QubesDB.watch() does not clear self._buf on watch process restart (self._buf reset is dead code after return in _run)",
                {"os": os_name, "stale_buf": qdb._buf.decode("ascii", "replace")},
            )


def fuzz_firewall_and_pf(stacks, rng, findings):
    # 1. Test read_rules + handle_addr fail-closed on malformed QubesDB records
    bad_entries_pool = [
        {"/qubes-firewall/10.137.0.10/policy": b"accept",
         "/qubes-firewall/10.137.0.10/0000": b"action=accept malformed_no_eq"},
        {"/qubes-firewall/10.137.0.10/policy": b"accept",
         "/qubes-firewall/10.137.0.10/0000": b"action=accept a=b=c"},
        {"/qubes-firewall/10.137.0.10/policy": b"\xff\xfe"},
        {"/qubes-firewall/10.137.0.10/policy": b"accept",
         "/qubes-firewall/10.137.0.10/0000": b"action=accept  proto=tcp"},
        {"/qubes-firewall/10.137.0.10/policy": b"drop"},
    ]
    entries = rng.choice(bad_entries_pool)
    for os_name, st in stacks.items():
        w = st["pf"].PfWorker.__new__(st["pf"].PfWorker)
        w.qdb = types.SimpleNamespace(
            multiread=lambda p, e=entries: dict(e),
            read=lambda p: b"0",
            write=lambda p, v: None,
            rm=lambda p: None,
        )
        w.log = types.SimpleNamespace(error=lambda *a: None, warning=lambda *a: None)
        applied = []
        w.apply_rules = lambda addr, rules, a=applied: a.append((addr, rules))
        w.log_error = lambda msg: None
        try:
            w.handle_addr("10.137.0.10")
        except Exception as exc:
            findings.record(
                f"{os_name}:handle_addr_uncaught_{type(exc).__name__}",
                f"handle_addr crashed without failing closed ({type(exc).__name__}: {exc})",
                {"os": os_name, "entries": {k: v.hex() for k, v in entries.items()}},
            )

    # 2. Test is_blocked port range bug in firewall.py (string vs integer comparison)
    for os_name, st in stacks.items():
        w = st["firewall"].FirewallWorker.__new__(st["firewall"].FirewallWorker)
        w.dns_addresses = lambda family=None: iter(["9.9.9.9"])
        rules = [{"action": "accept", "proto": "tcp", "dstports": "80-100"}, {"action": "drop"}]
        # Port 90 is inside 80..100, so should NOT be blocked (False),
        # but string compare '80' <= '90' <= '100' evaluates False ('90' > '100')!
        res = w.is_blocked(rules, ("tcp", "198.51.100.1", "90"), {})
        if res is True:
            findings.record(
                f"{os_name}:firewall_is_blocked_lex_port_compare",
                "FirewallWorker.is_blocked compares dstports lexicographically as strings ('80' <= '90' <= '100' is False)",
                {"os": os_name, "rule": rules[0], "port": "90"},
            )

    # 3. Test prepare_rules + dns_addresses across all 3 OS stacks + differential parity
    source = gen_source_ip(rng)
    v6 = ":" in source
    rules = [gen_rule_dict(rng, v6) for _ in range(rng.randint(1, 3))]
    rules.append({"action": rng.choice(["drop", "accept"])})
    resolv_txt = gen_resolv_conf(rng)

    results = {}
    for os_name, st in stacks.items():
        pf_mod = st["pf"]
        fw_mod = st["firewall"]
        w = pf_mod.PfWorker.__new__(pf_mod.PfWorker)
        w.qdb = types.SimpleNamespace(read=lambda k: None)
        w.resolve_dns = lambda fqdn, fam: (
            [(None, None, None, None, ("198.51.100.7", 0))]
            if fam == 4
            else [(None, None, None, None, ("2001:db8::7", 0, 0, 0))]
        )
        fake_file = lambda *a, **kw: io.StringIO(resolv_txt)
        try:
            with patch("builtins.open", side_effect=fake_file):
                text, _dns = w.prepare_rules(source, [dict(r) for r in rules])
            results[os_name] = ("ok", text)
            check_pf_output(os_name, source, rules, resolv_txt, text, findings)

            # Check unknown specialtarget silently ignored -> becomes wildcard rule!
            for r in rules:
                stgt = r.get("specialtarget")
                if stgt is not None and stgt != "dns":
                    findings.record(
                        f"{os_name}:pf_unknown_specialtarget_ignored",
                        f"unknown specialtarget={stgt!r} silently ignored instead of raising RuleParseError (widens rule to any dst)",
                        {"os": os_name, "source": source, "rule": r},
                    )
            # Check trailing dash in dstports accepted (e.g. '80-')
            for r in rules:
                dp = r.get("dstports", "")
                if dp.endswith("-"):
                    findings.record(
                        f"{os_name}:pf_trailing_dash_dstports_accepted",
                        f"malformed dstports={dp!r} accepted by partition('-')",
                        {"os": os_name, "source": source, "rule": r},
                    )
        except fw_mod.RuleParseError as exc:
            results[os_name] = ("parse_err", str(exc))
        except Exception as exc:
            results[os_name] = ("crash", f"{type(exc).__name__}: {exc}")
            findings.record(
                f"{os_name}:prepare_rules_uncaught_{type(exc).__name__}",
                f"uncaught {type(exc).__name__} in prepare_rules: {exc}",
                {"os": os_name, "source": source, "rules": rules, "resolv": resolv_txt},
            )

    # 4. Differential parity check on clean valid inputs
    try:
        ipaddress.ip_address(source)
        valid_src = True
    except ValueError:
        valid_src = False

    if valid_src and all(r.get("action") in ("accept", "drop") for r in rules):
        # Compare OpenBSD vs FreeBSD on specialtarget=dns with port range 50-60
        if any(r.get("specialtarget") == "dns" and r.get("dstports") == "50-60" for r in rules):
            if results["openbsd"][0] == "ok" and results["freebsd"][0] == "ok":
                ob_has = "port 53" in results["openbsd"][1]
                fb_has = "port 53" in results["freebsd"][1]
                if ob_has != fb_has:
                    findings.record(
                        "parity:obsd_vs_fbsd_dns_port_range",
                        f"OpenBSD omits specialtarget=dns rule with dstports=50-60 (has_port53={ob_has}) while FreeBSD emits it (has_port53={fb_has})",
                        {"source": source, "rules": rules, "resolv": resolv_txt},
                    )
        # Check OpenBSD resolv.conf whitespace / tab / inline comment mishandling
        if "\t" in resolv_txt or "  " in resolv_txt or ";" in resolv_txt:
            ob_dns = []
            fb_dns = []
            try:
                w_ob = stacks["openbsd"]["pf"].PfWorker.__new__(stacks["openbsd"]["pf"].PfWorker)
                with patch("builtins.open", side_effect=lambda *a, **kw: io.StringIO(resolv_txt)):
                    ob_dns = list(w_ob.dns_addresses(6 if v6 else 4))
            except Exception as exc:
                findings.record(
                    "openbsd:resolv_conf_dns_crash",
                    f"OpenBSD dns_addresses crashed on resolv.conf: {type(exc).__name__}: {exc}",
                    {"resolv": resolv_txt},
                )
            w_fb = stacks["freebsd"]["pf"].PfWorker.__new__(stacks["freebsd"]["pf"].PfWorker)
            w_fb.qdb = types.SimpleNamespace(read=lambda k: None)
            with patch("builtins.open", side_effect=lambda *a, **kw: io.StringIO(resolv_txt)):
                fb_dns = list(w_fb.dns_addresses(6 if v6 else 4))
            if ob_dns != fb_dns:
                findings.record(
                    "parity:obsd_vs_fbsd_resolv_whitespace",
                    f"OpenBSD dns_addresses returned {ob_dns!r} vs FreeBSD {fb_dns!r} on resolv.conf",
                    {"resolv": resolv_txt, "family": 6 if v6 else 4},
                )
        # Check OpenBSD missing (self) dynamic syntax vs FreeBSD/OPNsense
        if results["openbsd"][0] == "ok" and " to self" in results["openbsd"][1] and " to (self)" in results["freebsd"][1]:
            findings.record(
                "parity:obsd_static_to_self",
                "OpenBSD qubes-firewall-pf emits static 'to self' (no selfdns ordering) while FreeBSD/OPNsense emit dynamic 'to (self)'",
                {"source": source},
            )


def main():
    ap = argparse.ArgumentParser(description="Fuzz BSD firewall.py, qubes-firewall-pf, and qubesdb.py")
    ap.add_argument("--secs", type=float, default=30.0)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", type=str, default="")
    args = ap.parse_args()

    stacks = {name: load_stack(name) for name in ("openbsd", "freebsd", "opnsense")}
    rng = random.Random(args.seed)
    findings = Findings()

    t0 = time.monotonic()
    iters = 0
    while time.monotonic() - t0 < args.secs:
        fuzz_qubesdb_layer(stacks, rng, findings)
        fuzz_firewall_and_pf(stacks, rng, findings)
        iters += 1

    elapsed = time.monotonic() - t0
    print(f"fuzz_firewall_pf: DONE seed={args.seed} iters={iters} secs={elapsed:.1f} distinct_findings={len(findings.items)}")
    for k in sorted(findings.items):
        f = findings.items[k]
        print(f"  FINDING [{k}] (hits={f['count']}): {f['detail']}")

    if args.out:
        out_dir = Path(args.out)
        out_dir.mkdir(parents=True, exist_ok=True)
        (out_dir / "fuzz_firewall_pf.json").write_text(
            json.dumps(
                {"seed": args.seed, "iters": iters, "secs": round(elapsed, 2), "findings": findings.items},
                indent=2,
                sort_keys=True,
            ),
            encoding="utf-8",
        )
    return 1 if findings.items else 0


if __name__ == "__main__":
    sys.exit(main())
