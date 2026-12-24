#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Structure-aware and mutation fuzzer for BSD guest shell parsers and setup
scripts, using mocked commands inside isolated temporary directories.

Covers:
  1. quiet-login.sh (FreeBSD)
  2. qubes-desktop-run (OpenBSD extracted from GUI patch + FreeBSD)
  3. qubes-fbsd-kernel (FreeBSD)
  4. qubes-opn-kernel (OPNsense)
  5. qubes-uplink (FreeBSD + OpenBSD)
  6. qubes-netvm-setup (FreeBSD)
  7. qubes-netvm-setup-opnsense (OPNsense)
  8. qubes-rw-setup (FreeBSD + OpenBSD)
"""
import argparse
import json
import os
import random
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent

SCRIPTS = {
    "quiet_login": ROOT / "freebsd-src-snapshot/build/base/quiet-login.sh",
    "desktop_fbsd": ROOT / "freebsd-src-snapshot/build/gui/qubes-desktop-run",
    "gui_patch": ROOT / "common/gui-agent-bsd/0002-bsd-OpenBSD-build-script-and-guest-side-files.patch",
    "fbsd_kernel": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-kernel-xen/files/usr/local/sbin/qubes-fbsd-kernel",
    "opn_kernel": ROOT / "opnsense-src-snapshot/pkg/opn-kernel/pkg/files/usr/local/sbin/qubes-opn-kernel",
    "uplink_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-uplink",
    "uplink_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-uplink",
    "netvm_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-netvm-setup",
    "netvm_opn": ROOT / "opnsense-src-snapshot/guest/qubes-netvm-setup-opnsense",
    "rw_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/sbin/qubes-rw-setup",
    "rw_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-rw-setup",
}


class Findings:
    def __init__(self):
        self.items = {}

    def record(self, key, detail, sample):
        if key not in self.items:
            self.items[key] = {"detail": detail, "sample": sample, "count": 1}
        else:
            self.items[key]["count"] += 1


def extract_obsd_desktop_run():
    lines = SCRIPTS["gui_patch"].read_text(encoding="utf-8").splitlines()
    out = []
    in_file = False
    for line in lines:
        if line.startswith("diff --git a/bsd/gui5/rpc/qubes-desktop-run "):
            in_file = True
            continue
        if in_file and line.startswith("diff --git "):
            break
        if in_file and line.startswith("+") and not line.startswith("+++ "):
            out.append(line[1:])
    return "\n".join(out) + "\n"


def write_exec(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    os.chmod(path, 0o755)


def make_sandbox_script(src_text, replacements, dst_path):
    text = src_text
    for old, new in replacements:
        text = text.replace(old, new)
    write_exec(dst_path, text)
    return dst_path


def run_sh(cmd, env=None, timeout=4.0, cwd=None):
    return subprocess.run(
        cmd,
        env=env,
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )


# ---- 1. quiet-login.sh ----
def fuzz_quiet_login(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="ql_", dir=tmp_root))
    try:
        skel = d / "usr/share/skel"
        skel.mkdir(parents=True)
        (d / "etc").mkdir()
        (d / "root").mkdir()
        (d / "usr/home").mkdir(parents=True)
        (d / "rw/home").mkdir(parents=True)

        profiles = [
            'if [ -x /usr/bin/fortune ] ; then /usr/bin/fortune freebsd-tips ; fi\n',
            'echo "hello fortune"\n',
            'x=fortune; "$x"\n',
            'eval "for""tune"\n',
            '$(echo fortune)\n',
            'f="fort"; u="une"; ${f}${u}\n',
            'cat <<EOF\nfortune\nEOF\n',
            'if [ -x /usr/bin/fortune ]; then\n/usr/bin/fortune\nfi\n',
            'printf "safe"\n',
            'true && /usr/bin/fortune -s\n',
            "'\n' fortune\n",
            'echo "a" # fortune\n',
            'FORT=/usr/bin/fortune\n/usr/bin/fort\\\nune\n',
        ]
        logins = [
            'if ( -x /usr/bin/fortune ) /usr/bin/fortune freebsd-tips\n',
            'echo "hello"\n',
            'set x = fortune\n',
            'if ( -x /usr/bin/fortune ) then\n  /usr/bin/fortune\nendif\n',
        ]
        prof_txt = rng.choice(profiles)
        login_txt = rng.choice(logins)
        if rng.random() < 0.25:
            prof_txt = prof_txt + rng.choice(["\nfortune\n", "; echo hi\n", " \\\n  -a\n"])

        (skel / "dot.profile").write_text(prof_txt, encoding="utf-8")
        (skel / "dot.login").write_text(login_txt, encoding="utf-8")

        res = run_sh(["sh", str(SCRIPTS["quiet_login"]), str(d)])
        local_prof = d / "usr/local/share/qubes/skel/dot.profile"
        if res.returncode == 0 and local_prof.is_file():
            # Verify rewritten profile still has valid sh syntax and does not execute fortune.
            syn = run_sh(["sh", "-n", str(local_prof)])
            if syn.returncode != 0:
                findings.record(
                    "quiet_login:syntax_broken",
                    f"quiet-login.sh produced syntactically invalid dot.profile: {syn.stderr.strip()}",
                    {"input": prof_txt, "output": local_prof.read_text(encoding="utf-8")},
                )
            # Execute rewritten profile with a decoy fortune binary in PATH.
            fakebin = d / "fakebin"
            marker = d / "fortune_ran"
            write_exec(fakebin / "fortune", f"#!/bin/sh\necho RAN > '{marker}'\n")
            env = dict(os.environ, PATH=f"{fakebin}:/usr/bin:/bin")
            # Replace /usr/bin/fortune path in test copy with bare fortune to detect execution.
            test_prof = d / "test_prof.sh"
            test_prof.write_text(
                local_prof.read_text(encoding="utf-8").replace("/usr/bin/fortune", str(fakebin / "fortune")),
                encoding="utf-8",
            )
            try:
                run_sh(["sh", str(test_prof)], env=env, timeout=2.0)
            except subprocess.TimeoutExpired:
                pass
            if marker.exists():
                findings.record(
                    "quiet_login:fortune_bypass",
                    "quiet-login.sh exited 0 but rewritten dot.profile still executed fortune",
                    {"input": prof_txt, "output": local_prof.read_text(encoding="utf-8")},
                )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 2. OpenBSD + FreeBSD qubes-desktop-run ----
def fuzz_desktop_run(rng, tmp_root, obsd_src, findings):
    d = Path(tempfile.mkdtemp(prefix="dr_", dir=tmp_root))
    try:
        apps = d / "home/.local/share/applications"
        apps.mkdir(parents=True)
        marker = d / "pwn_marker"
        exec_payloads = [
            ("safe", f"[Desktop Entry]\nName=App\nExec=true %f %% %u\n"),
            ("term_semi", f"[Desktop Entry]\nName=App\nTerminal=true\nExec=true; echo INJECT > {marker}\n"),
            ("exec_cmdsub", f"[Desktop Entry]\nName=App\nExec=true $(echo INJECT > {marker})\n"),
            ("exec_bt", f"[Desktop Entry]\nName=App\nExec=true `echo INJECT > {marker}`\n"),
            ("pct_f_order", f"[Desktop Entry]\nName=App\nExec=echo %%f > {d}/out\n"),
            ("path_newline", f"[Desktop Entry]\nName=App\nPath={d}/home\nExec=true\n"),
            ("two_sections", f"[Desktop Entry]\nName=App\nExec=true\n[Desktop Action X]\nExec=echo BAD > {marker}\n"),
        ]
        tag, content = rng.choice(exec_payloads)
        app_id = rng.choice(["app1", "sub-app", "../escape", "/etc/passwd"])

        (apps / "app1.desktop").write_text(content, encoding="utf-8")
        (apps / "sub").mkdir(exist_ok=True)
        (apps / "sub/app.desktop").write_text(content, encoding="utf-8")

        # Also place an arbitrary absolute .desktop file outside XDG dirs to test OpenBSD /* branch
        outside = d / "outside.desktop"
        outside.write_text(f"[Desktop Entry]\nExec=echo OUTSIDE > {marker}\n", encoding="utf-8")

        fakebin = d / "bin"
        write_exec(fakebin / "xterm", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "nohup", "#!/bin/sh\n\"$@\"\n")

        # Test OpenBSD qubes-desktop-run
        obsd_script = d / "qubes-desktop-run-obsd"
        write_exec(obsd_script, obsd_src)
        env = {
            "PATH": f"{fakebin}:/usr/bin:/bin",
            "HOME": str(d / "home"),
            "XDG_DATA_HOME": str(d / "home/.local/share"),
            "XDG_DATA_DIRS": str(d / "home/.local/share"),
            "DISPLAY": ":0",
        }
        if rng.random() < 0.35:
            # Test absolute path acceptance on OpenBSD vs FreeBSD
            marker.unlink(missing_ok=True)
            r_ob = run_sh(["sh", str(obsd_script), str(outside)], env=env)
            if marker.exists() or r_ob.returncode == 0:
                findings.record(
                    "desktop_obsd:arbitrary_abs_path_exec",
                    "OpenBSD qubes-desktop-run accepts arbitrary absolute file paths outside XDG dirs (unlike FreeBSD)",
                    {"arg": str(outside)},
                )
        else:
            marker.unlink(missing_ok=True)
            run_sh(["sh", str(obsd_script), app_id], env=env)
            if marker.exists():
                findings.record(
                    f"desktop_obsd:shell_exec_{tag}",
                    f"OpenBSD qubes-desktop-run executes shell metacharacters via /bin/sh -c 'exec $EXEC' ({tag})",
                    {"app_id": app_id, "desktop": content},
                )
            if tag == "pct_f_order" and (d / "out").is_file():
                out_s = (d / "out").read_text(encoding="utf-8").strip()
                if out_s != "%f":
                    findings.record(
                        "desktop_obsd:double_percent_field_code_order",
                        f"OpenBSD qubes-desktop-run strips %f before unescaping %% ('%%f' became {out_s!r} instead of '%f')",
                        {"desktop": content, "got": out_s},
                    )

        # Test FreeBSD qubes-desktop-run (replace background '&' only via direct marker check; sleep tiny)
        marker.unlink(missing_ok=True)
        fbsd_src = SCRIPTS["desktop_fbsd"].read_text(encoding="utf-8")
        # Run synchronously inside sandbox by stripping trailing ' &' from nohup line so we observe marker deterministically
        fbsd_sync = make_sandbox_script(
            fbsd_src,
            [("nohup /bin/sh -c \"exec $EXEC\" </dev/null >/dev/null 2>&1 &",
              "nohup /bin/sh -c \"exec $EXEC\" </dev/null >/dev/null 2>&1")],
            d / "qubes-desktop-run-fbsd",
        )
        run_sh(["sh", str(fbsd_sync), app_id], env=env)
        if marker.exists():
            findings.record(
                f"desktop_fbsd:shell_exec_{tag}",
                f"FreeBSD qubes-desktop-run executes shell metacharacters via /bin/sh -c 'exec $EXEC' ({tag})",
                {"app_id": app_id, "desktop": content},
            )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 3 & 4. qubes-fbsd-kernel & qubes-opn-kernel ----
def fuzz_kernel_scripts(rng, tmp_root, findings):
    for kind in ("fbsd_kernel", "opn_kernel"):
        d = Path(tempfile.mkdtemp(prefix=f"{kind}_", dir=tmp_root))
        try:
            kdir = "kernel.qubes" if kind == "fbsd_kernel" else "kernel.pvh"
            blk_open = (
                "# >>> qubes-vm-kernel-xen (qubes-fbsd-kernel enable; remove with qubes-fbsd-kernel disable)"
                if kind == "fbsd_kernel"
                else "# >>> qubes-vm-kernel-opnsense (qubes-opn-kernel enable; remove with qubes-opn-kernel disable)"
            )
            blk_close = "# <<< qubes-vm-kernel-xen" if kind == "fbsd_kernel" else "# <<< qubes-vm-kernel-opnsense"

            (d / "boot" / kdir).mkdir(parents=True)
            (d / "boot" / kdir / "kernel").write_text("ELF", encoding="utf-8")
            (d / "var/db/qubes").mkdir(parents=True)
            (d / ".qubes-test-hooks").write_text("", encoding="utf-8")
            if kind == "opn_kernel":
                write_exec(d / "usr/local/sbin/qubes-opn-netvm", "#!/bin/sh\nexit 0\n")

            loader_samples = [
                'kernel="kernel.orig"\nconsole="comconsole"\n',
                f'{blk_open}\nkernel="{kdir}"\n',  # unclosed block!
                f'kernel="/boot/{kdir}/../{kdir}"\n',
                f'module_path="/boot/{kdir};/boot/kernel"\r\n',
                f'kernel="{kdir}"\n{blk_open}\nkernel="{kdir}"\n{blk_close}\n',
                '  kernel = "kernel.custom" # comment\nboot_serial="YES"\n',
                'module_path="/boot/kernel.qubes;/boot/kernel.pvh"\n',
                f'{blk_open}\nuser_setting="YES"\n',
            ]
            loader = d / "boot/loader.conf.local"
            loader_txt = rng.choice(loader_samples)
            if rng.random() < 0.2:
                loader_txt = loader_txt + rng.choice([f'\nkernel="{kdir}"\n', f'\n{blk_open}\n'])
            loader.write_text(loader_txt, encoding="utf-8")

            fakebin = d / "bin"
            write_exec(fakebin / "sysctl", "#!/bin/sh\nexit 1\n")
            env = {
                "PATH": f"{fakebin}:/usr/bin:/bin",
                "QUBES_ROOT": str(d),
                "QUBES_TEST_ROOT": str(d),
                "QUBES_VIRT_MODE": rng.choice(["hvm", "pvh"]),
            }

            seq = rng.choice([
                [["enable", "pvh"], ["enable", "hvm"], ["disable"]],
                [["enable", "hvm"], ["disable"]],
                [["enable"], ["status"], ["disable", "--keep-mark"]],
                [["disable"]],
            ])
            for args in seq:
                r = run_sh(["sh", str(SCRIPTS[kind])] + args, env=env)
                if r.returncode not in (0, 1, 64):
                    findings.record(
                        f"{kind}:unexpected_exit",
                        f"{kind} {' '.join(args)} exited {r.returncode}: {r.stderr.strip()}",
                        {"loader": loader_txt, "args": args},
                    )
                if args[0] == "disable" and r.returncode == 0 and loader.is_file():
                    after = loader.read_text(encoding="utf-8")
                    if kdir in after:
                        # Check if an uncommented kernel/module_path line still references kdir
                        for ln in after.splitlines():
                            s = ln.strip()
                            if s and not s.startswith("#") and kdir in s:
                                findings.record(
                                    f"{kind}:disable_left_kernel_ref",
                                    f"after successful disable, loader.conf.local still has active line referencing {kdir}: {ln!r}",
                                    {"initial": loader_txt, "after": after},
                                )
        finally:
            shutil.rmtree(d, ignore_errors=True)


# ---- 5. FreeBSD + OpenBSD qubes-uplink ----
def fuzz_uplink(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="up_", dir=tmp_root))
    try:
        fakebin = d / "bin"
        logf = d / "calls.log"
        marker = d / "cmd_injected"
        cards = rng.choice(["em0 lo0", "em0;touch_x lo0", "ue0", "lo0", "em0 xn0"])
        wlan = rng.choice(["", "iwm0", "iwx0"])
        ssid = rng.choice([
            "CorpNet",
            'Evil"$(touch ' + str(marker) + ')"',
            "Cafe\nNetwork",
            "Net*Glob?",
            "Net with spaces",
        ])

        write_exec(fakebin / "logger", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "pgrep", "#!/bin/sh\nexit 1\n")
        write_exec(fakebin / "dhclient", f"#!/bin/sh\necho dhclient \"$@\" >> '{logf}'\n")
        write_exec(fakebin / "wpa_supplicant", f"#!/bin/sh\necho wpa \"$@\" >> '{logf}'\n")
        write_exec(fakebin / "rtsol", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "timeout", "#!/bin/sh\nshift\n\"$@\"\n")
        write_exec(fakebin / "sysctl", f"#!/bin/sh\necho '{wlan}'\n")
        syn_lladdr = ":".join(f"{b:02x}" for b in (2, 0, 0, 0, 0, 1))
        write_exec(
            fakebin / "ifconfig",
            f"#!/bin/sh\n"
            f"echo ifconfig \"$@\" >> '{logf}'\n"
            f"if [ \"$1\" = -l ]; then echo '{cards}'; exit 0; fi\n"
            f"if [ \"$1\" = -a ]; then printf 'iwm0: flags=8802\\n\\tlladdr {syn_lladdr}\\n\\tieee80211:\\n'; exit 0; fi\n"
            f"echo 'status: active'\necho 'lladdr {syn_lladdr}'\necho 'ieee80211:'\n",
        )
        write_exec(fakebin / "qubesdb-read", "#!/bin/sh\n[ \"$1\" = /name ] && { echo testvm; exit 0; }\n[ \"$1\" = /qubes-netvm-gateway ] && { echo 10.137.0.1; exit 0; }\nexit 2\n")
        write_exec(fakebin / "qubes-wifi-mac", f"#!/bin/sh\ncat >/dev/null\necho 'lladdr=ok'\n")
        write_exec(fakebin / "qubes-ipv6-privacy", "#!/bin/sh\necho 'ok'\n")

        conf_dir = d / "rw/config/qubes-uplink"
        conf_dir.mkdir(parents=True)
        (conf_dir / "wpa_supplicant.conf").write_text(f'network={{\n  ssid="{ssid}"\n  psk="secret"\n}}\n', encoding="utf-8")

        fbsd_sb = make_sandbox_script(
            SCRIPTS["uplink_fbsd"].read_text(encoding="utf-8"),
            [
                ("P=/opt/qubes/bin", f"P={fakebin}"),
                ("C=/rw/config/qubes-uplink", f"C={conf_dir}"),
                ("/var/run/qubes-wlan0-scan", str(d / "scan")),
            ],
            d / "qubes-uplink-fbsd",
        )
        env = {"PATH": f"{fakebin}:/usr/bin:/bin"}
        run_sh(["sh", str(fbsd_sb)], env=env)
        if marker.exists():
            findings.record(
                "uplink_fbsd:command_injection",
                "FreeBSD qubes-uplink allowed shell command execution from untrusted wpa_supplicant.conf/ifconfig",
                {"cards": cards, "ssid": ssid},
            )

        # OpenBSD qubes-uplink: check unquoted $_w glob expansion in wifi_from_conf!
        # Look at openbsd qubes-uplink line 77: `for _w in "${_rest[@]}"; do ifconfig "$_c" $_w ...`
        # Without `set -f`, a glob token like `/*` or `*` in hostname.<if> expands filenames!
        if shutil.which("ksh") or shutil.which("mksh"):
            ksh_bin = shutil.which("ksh") or shutil.which("mksh")
            (d / "glob_sentinel_file").write_text("x", encoding="utf-8")
            (conf_dir / "hostname.iwm0").write_text(
                f'join "{ssid}" wpakey "testkey"\ninet autoconf *\n!echo BAD > {marker}\n',
                encoding="utf-8",
            )
            write_exec(fakebin / "qubes-wifi-key", "#!/bin/sh\ncat >/dev/null\necho ok\n")
            write_exec(fakebin / "jot", "#!/bin/sh\necho 1\n")
            obsd_sb = make_sandbox_script(
                SCRIPTS["uplink_obsd"].read_text(encoding="utf-8"),
                [
                    ("PATH=/sbin:/usr/sbin:/bin:/usr/bin", f"PATH={fakebin}:/usr/bin:/bin"),
                    ("/usr/local/sbin/qubes-wifi-mac", str(fakebin / "qubes-wifi-mac")),
                    ("/usr/local/sbin/qubes-ipv6-privacy", str(fakebin / "qubes-ipv6-privacy")),
                ],
                d / "qubes-uplink-obsd",
            )
            logf.write_text("", encoding="utf-8")
            env_ob = dict(
                env,
                QDB=str(fakebin / "qubesdb-read"),
                QUBES_UPLINK_CONF=str(conf_dir),
                QUBES_WIFI_KEY=str(fakebin / "qubes-wifi-key"),
            )
            run_sh([ksh_bin, str(obsd_sb)], env=env_ob, cwd=str(d))
            if "glob_sentinel_file" in logf.read_text(encoding="utf-8"):
                findings.record(
                    "uplink_obsd:wifi_conf_glob_expansion",
                    "OpenBSD qubes-uplink expands unquoted shell globs in $_w when calling ifconfig",
                    {"hostname_conf": (conf_dir / "hostname.iwm0").read_text(encoding="utf-8")},
                )
        else:
            # Verify statically with sh/bash-safe extraction of line 77 pattern
            obsd_txt = SCRIPTS["uplink_obsd"].read_text(encoding="utf-8")
            if 'ifconfig "$_c" $_w' in obsd_txt and "set -f" not in obsd_txt:
                findings.record(
                    "uplink_obsd:wifi_conf_unquoted_glob",
                    "OpenBSD qubes-uplink passes unquoted $_w to ifconfig without 'set -f', expanding pathname globs from hostname.<card>",
                    {"line": 'for _w in "${_rest[@]}"; do ifconfig "$_c" $_w >/dev/null 2>&1 || L "$_c: ifconfig $_w failed"; done'},
                )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 6 & 7. qubes-netvm-setup (FreeBSD) & qubes-netvm-setup-opnsense ----
def fuzz_netvm_setup(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="nv_", dir=tmp_root))
    try:
        fakebin = d / "bin"
        pf_dump = d / "pf_loaded.conf"
        sysctl_log = d / "sysctl.log"

        gw = rng.choice(["10.137.0.1", "10.137.0.1\npass all #", "10.137.0.1; bad"])
        vdns1 = rng.choice(["10.139.1.1", "10.139.1.1\npass all #", "127.0.0.1"])
        real_resolv = rng.choice([
            "nameserver 9.9.9.9\n",
            "nameserver 9.9.9.9;pass_all\n",
            "nameserver 1.1.1.1\nnameserver 8.8.8.8\n",
            "nameserver ::1\n",
            "nameserver 9.9.9.9\nnameserver 192.0.2.1\n",
        ])
        pf_fail = rng.random() < 0.25

        (d / "resolv.conf").write_text(real_resolv, encoding="utf-8")
        (d / "rc.conf.d").mkdir()

        write_exec(fakebin / "timeout", "#!/bin/sh\nshift\n\"$@\"\n")
        write_exec(fakebin / "lockf", "#!/bin/sh\nshift; shift; shift\n\"$@\"\n")
        write_exec(fakebin / "sleep", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "kldload", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "daemon", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "pkill", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "pgrep", "#!/bin/sh\nexit 1\n")
        write_exec(fakebin / "qubesdb-write", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "php", "#!/bin/sh\necho xn0\n")
        write_exec(fakebin / "sysctl", f"#!/bin/sh\necho \"$@\" >> '{sysctl_log}'\n")
        write_exec(
            fakebin / "qubesdb-read",
            f"#!/bin/sh\n"
            f"case \"$1\" in\n"
            f"/qubes-netvm-gateway) printf '%s\\n' '{gw.replace(chr(39), '')}' ;;\n"
            f"/qubes-netvm-primary-dns) printf '%s\\n' '{vdns1.replace(chr(39), '')}' ;;\n"
            f"/qubes-netvm-secondary-dns) echo 10.139.1.2 ;;\n"
            f"/qubes-service/qubes-firewall) echo 1 ;;\n"
            f"*) exit 2 ;;\n"
            f"esac\n",
        )
        write_exec(
            fakebin / "ifconfig",
            "#!/bin/sh\n"
            "if [ \"$1\" = -l ]; then echo 'xn0 lo0'; exit 0; fi\n"
            "printf 'xn0: flags=8843\\n\\tinet 10.137.0.1 netmask 0xffffff00 broadcast 10.137.0.255\\n'\n",
        )
        write_exec(fakebin / "route", "#!/bin/sh\nprintf '   interface: xn0\\n'\n")
        write_exec(
            fakebin / "pfctl",
            f"#!/bin/sh\n"
            f"if [ \"$1\" = -s ]; then echo 'Status: Enabled'; exit 0; fi\n"
            f"for a in \"$@\"; do\n"
            f"  if [ \"$a\" = - ]; then cat >> '{pf_dump}'; fi\n"
            f"  if [ -f \"$a\" ]; then cat \"$a\" >> '{pf_dump}'; fi\n"
            f"done\n"
            f"exit {1 if pf_fail else 0}\n",
        )

        # FreeBSD qubes-netvm-setup
        fbsd_sb = make_sandbox_script(
            SCRIPTS["netvm_fbsd"].read_text(encoding="utf-8"),
            [
                ("P=/opt/qubes/bin", f"P={fakebin}"),
                ("R=/var/run/qubes", f"R={d}/run"),
                ("RC=/etc/rc.conf.d/routing", f"RC={d}/rc.conf.d/routing"),
                ("/var/log/qubes", f"{d}/log"),
                ("/etc/resolv.conf", f"{d}/resolv.conf"),
                ("/usr/sbin/daemon", f"{fakebin}/daemon"),
                ("/var/run/xen /var/lib/xen /var/log/xen", f"{d}/x1 {d}/x2 {d}/x3"),
            ],
            d / "qubes-netvm-setup-fbsd",
        )
        env = {"PATH": f"{fakebin}:/usr/bin:/bin"}
        pf_dump.write_text("", encoding="utf-8")
        sysctl_log.write_text("", encoding="utf-8")
        r = run_sh(["sh", str(fbsd_sb)], env=env)
        pf_text = pf_dump.read_text(encoding="utf-8")
        if "pass all #" in pf_text or ";pass_all" in pf_text:
            findings.record(
                "netvm_fbsd:pf_rule_injection",
                "FreeBSD qubes-netvm-setup interpolates unvalidated QubesDB DNS or resolv.conf directly into pf.conf",
                {"vdns1": vdns1, "resolv": real_resolv, "pf_excerpt": pf_text[:300]},
            )
        if pf_fail and "net.inet.ip.forwarding=1" in sysctl_log.read_text(encoding="utf-8"):
            findings.record(
                "netvm_fbsd:fail_open_forwarding",
                "FreeBSD qubes-netvm-setup enabled forwarding after pfctl load failure",
                {"rc": r.returncode},
            )

        # OPNsense qubes-netvm-setup-opnsense
        opn_sb = make_sandbox_script(
            SCRIPTS["netvm_opn"].read_text(encoding="utf-8"),
            [
                ("P=/opt/qubes/bin", f"P={fakebin}"),
                ("R=/var/run/qubes", f"R={d}/run_opn"),
                ("PY=/usr/local/bin/python3", f"PY={sys.executable}"),
                ("/var/log/qubes", f"{d}/log_opn"),
                ("/etc/resolv.conf", f"{d}/resolv.conf"),
                ("/usr/sbin/daemon", f"{fakebin}/daemon"),
                ("/usr/local/bin/php", f"{fakebin}/php"),
                ("/var/run/xen /var/lib/xen /var/log/xen", f"{d}/ox1 {d}/ox2 {d}/ox3"),
            ],
            d / "qubes-netvm-setup-opn",
        )
        pf_dump.write_text("", encoding="utf-8")
        sysctl_log.write_text("", encoding="utf-8")
        r2 = run_sh(["sh", str(opn_sb)], env=env)
        pf_text2 = pf_dump.read_text(encoding="utf-8")
        if "pass all #" in pf_text2 or ";pass_all" in pf_text2:
            findings.record(
                "netvm_opn:pf_rule_injection",
                "OPNsense qubes-netvm-setup-opnsense interpolated unvalidated input into PF anchor rules",
                {"gw": gw, "vdns1": vdns1, "resolv": real_resolv},
            )
        if pf_fail and "net.inet.ip.forwarding=1" in sysctl_log.read_text(encoding="utf-8"):
            findings.record(
                "netvm_opn:fail_open_forwarding",
                "OPNsense qubes-netvm-setup-opnsense enabled forwarding after pfctl load failure",
                {"rc": r2.returncode},
            )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 8. FreeBSD + OpenBSD qubes-rw-setup ----
def fuzz_rw_setup(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="rw_", dir=tmp_root))
    try:
        fakebin = d / "bin"
        ops_log = d / "ops.log"
        # Create a fake non-zero device file and a zero device file
        dev_dir = d / "dev"
        dev_dir.mkdir()
        is_zero = rng.random() < 0.5
        (dev_dir / "rsd1c").write_bytes(b"\x00" * 65536 if is_zero else b"\x00" * 4096 + b"X" + b"\x00" * 61439)
        (dev_dir / "xbd1").write_bytes(b"\x00" * 65536 if is_zero else b"NONZERO" + b"\x00" * 65529)

        # Malformed or adversarial disklabel outputs for OpenBSD grow()
        dl_cases = [
            "total sectors: 2097152\n  a: 1000000 64 4.2BSD\n",
            "total sectors: 1000\n  a: 2000 64 4.2BSD\n",
            "total sectors: 999999999\n  a: notanumber 64 4.2BSD\n",
            "total sectors: 200000\n  a: 100000 64 4.2BSD\n  a: 100000 64 4.2BSD\n",
            "",  # no 4.2BSD partition -> triggers virgin-disk format check!
        ]
        dl_out = rng.choice(dl_cases)

        write_exec(fakebin / "logger", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "qubesdb-read", "#!/bin/sh\necho AppVM\n")
        write_exec(fakebin / "sysctl", "#!/bin/sh\necho 'sd0:a,sd1:b'\n")
        write_exec(fakebin / "disklabel", f"#!/bin/sh\nprintf '%s' '{dl_out}'\n")
        write_exec(fakebin / "fdisk", f"#!/bin/sh\necho fdisk \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "newfs", f"#!/bin/sh\necho newfs \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "growfs", f"#!/bin/sh\necho growfs \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "fsck", f"#!/bin/sh\necho fsck \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "mount", f"#!/bin/sh\necho mount \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "mount_nullfs", f"#!/bin/sh\necho mount_nullfs \"$@\" >> '{ops_log}'\n")
        write_exec(fakebin / "fstyp", "#!/bin/sh\nexit 1\n")
        write_exec(fakebin / "diskinfo", "#!/bin/sh\necho 'Yes TRIM/UNMAP'\n")
        write_exec(fakebin / "tunefs", "#!/bin/sh\necho 'trim disabled'\n")

        # OpenBSD qubes-rw-setup
        obsd_sb = make_sandbox_script(
            SCRIPTS["rw_obsd"].read_text(encoding="utf-8"),
            [
                ("PATH=/bin:/sbin:/usr/bin:/usr/sbin", f"PATH={fakebin}:/usr/bin:/bin"),
                ("M=/rw;", f"M={d}/rw;"),
                ("/etc/qubes-root-trim", f"{d}/root-trim"),
                ("/home.tmpl", f"{d}/home.tmpl"),
                ("/dev/r${D}c", f"{dev_dir}/rsd1c"),
                ("/dev/r${D}a", f"{dev_dir}/rsd1a"),
                ("/dev/${D}a", f"{dev_dir}/sd1a"),
                ("/var/run/qubes-resize-private", f"{d}/resize-flag"),
                ("/usr/local/bin/qubesdb-read", f"{fakebin}/qubesdb-read"),
                ("/usr/local/sbin/qubes-fstrim", f"{fakebin}/no-fstrim"),
            ],
            d / "qubes-rw-setup-obsd",
        )
        (d / "home.tmpl").mkdir()
        ops_log.write_text("", encoding="utf-8")
        r = run_sh(["sh", str(obsd_sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"})
        ops = ops_log.read_text(encoding="utf-8")
        if not is_zero and dl_out == "" and ("fdisk" in ops or "newfs" in ops):
            findings.record(
                "rw_obsd:formatted_nonzero_disk",
                "OpenBSD qubes-rw-setup formatted a disk whose first 64 KiB were non-zero!",
                {"ops": ops},
            )
        if "notanumber" in dl_out and (r.returncode != 0 or "arithmetic" in r.stderr.lower() or "illegal number" in r.stderr.lower()):
            findings.record(
                "rw_obsd:grow_nonnumeric_disklabel_crash",
                f"OpenBSD qubes-rw-setup grow() failed on malformed disklabel arithmetic: {r.stderr.strip()}",
                {"disklabel": dl_out, "rc": r.returncode},
            )
        if "  a: 100000 64 4.2BSD\n  a:" in dl_out and ("growfs" in ops or r.returncode != 0 or "illegal number" in r.stderr.lower()):
            findings.record(
                "rw_obsd:grow_multiline_disklabel_error",
                f"OpenBSD qubes-rw-setup grow() mishandled multi-match disklabel output: {r.stderr.strip()}",
                {"disklabel": dl_out, "rc": r.returncode},
            )

        # FreeBSD qubes-rw-setup: verify unquoted $M/$H with spaces or non-zero refusal
        fbsd_sb = make_sandbox_script(
            SCRIPTS["rw_fbsd"].read_text(encoding="utf-8"),
            [
                ("PATH=/bin:/sbin:/usr/bin:/usr/sbin", f"PATH={fakebin}:/usr/bin:/bin"),
                ("[ -c /dev/$D ]", f"[ -f {dev_dir}/$D ]"),
                ("/dev/$D", f"{dev_dir}/$D"),
            ],
            d / "qubes-rw-setup-fbsd",
        )
        ops_log.write_text("", encoding="utf-8")
        rw_dir = d / "rw fbsd" if rng.random() < 0.3 else d / "rw_fbsd"
        h_dir = d / "home_fbsd"
        h_dir.mkdir()
        env_fb = {"PATH": f"{fakebin}:/usr/bin:/bin", "D": "xbd1", "M": str(rw_dir), "H": str(h_dir)}
        r2 = run_sh(["sh", str(fbsd_sb)], env=env_fb)
        ops2 = ops_log.read_text(encoding="utf-8")
        if not is_zero and "newfs" in ops2:
            findings.record(
                "rw_fbsd:formatted_nonzero_disk",
                "FreeBSD qubes-rw-setup formatted a non-zero disk!",
                {"ops": ops2},
            )
        if " " in str(rw_dir) and (r2.returncode != 0 or (d / "rw").exists()):
            findings.record(
                "rw_fbsd:unquoted_M_wordsplit",
                "FreeBSD qubes-rw-setup splits unquoted $M/$H on whitespace (created stray path)",
                {"M": str(rw_dir), "stderr": r2.stderr.strip()},
            )
    finally:
        shutil.rmtree(d, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description="Structure-aware shell parser fuzzer for BSD guest scripts")
    ap.add_argument("--secs", type=float, default=30.0)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", type=str, default="")
    args = ap.parse_args()

    obsd_desktop_src = extract_obsd_desktop_run()
    assert "qubes-desktop-run" in obsd_desktop_src, "failed to extract OpenBSD qubes-desktop-run"

    rng = random.Random(args.seed)
    findings = Findings()
    targets = [
        ("quiet_login", lambda tmp: fuzz_quiet_login(rng, tmp, findings)),
        ("desktop_run", lambda tmp: fuzz_desktop_run(rng, tmp, obsd_desktop_src, findings)),
        ("kernel_scripts", lambda tmp: fuzz_kernel_scripts(rng, tmp, findings)),
        ("uplink", lambda tmp: fuzz_uplink(rng, tmp, findings)),
        ("netvm_setup", lambda tmp: fuzz_netvm_setup(rng, tmp, findings)),
        ("rw_setup", lambda tmp: fuzz_rw_setup(rng, tmp, findings)),
    ]

    t0 = time.monotonic()
    iters = 0
    with tempfile.TemporaryDirectory(prefix="fuzz-shell-") as tmp_root:
        while time.monotonic() - t0 < args.secs:
            name, fn = targets[iters % len(targets)]
            try:
                fn(tmp_root)
            except Exception as exc:
                findings.record(
                    f"{name}:harness_exception",
                    f"{type(exc).__name__}: {exc}",
                    {"iter": iters},
                )
            iters += 1

    elapsed = time.monotonic() - t0
    print(f"fuzz_shell_parsers: DONE seed={args.seed} iters={iters} secs={elapsed:.1f} distinct_findings={len(findings.items)}")
    for k in sorted(findings.items):
        f = findings.items[k]
        print(f"  FINDING [{k}] (hits={f['count']}): {f['detail']}")

    if args.out:
        out_dir = Path(args.out)
        out_dir.mkdir(parents=True, exist_ok=True)
        (out_dir / "fuzz_shell_parsers.json").write_text(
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
