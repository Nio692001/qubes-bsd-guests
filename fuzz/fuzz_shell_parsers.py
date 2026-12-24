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
  8. qubes-rw-setup (FreeBSD + OpenBSD, including failed/short disk read guard)
  9. fortune-guard.sh (FreeBSD, symlink/home overwrite invariant)
 10. qubes-update-run (OpenBSD, pre-adopt rollback restoration on pkg rejection)
 11. qubes.ConnectTCP (+ 10-qubes-agent-rpc.sh) & all three qubes.USBDetach /
     qubes.SetDateTime / qubes.PostInstall
 12. qubes-home-fill & qubes-supervise (OpenBSD)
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
    "fortune_guard": ROOT / "freebsd-src-snapshot/build/gui/pkg/fortune-guard.sh",
    "update_run_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-run",
    "connect_tcp_opn": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/etc/qubes-rpc/qubes.ConnectTCP",
    "agent_rpc_opn": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes/post-install.d/10-qubes-agent-rpc.sh",
    "usb_detach_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach",
    "usb_detach_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach",
    "usb_detach_opn": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach",
    "set_dt_obsd": ROOT / "openbsd/agent/qubes-vm-agent/overlay-0618/etc/qubes-rpc/qubes.SetDateTime",
    "set_dt_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime",
    "set_dt_opn": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime",
    "post_install_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall",
    "post_install_fbsd": ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall",
    "post_install_opn": ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall",
    "home_fill_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-home-fill",
    "supervise_obsd": ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-supervise",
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


def run_sh(cmd, env=None, timeout=4.0, cwd=None, stdin_data=None):
    return subprocess.run(
        cmd,
        env=env,
        cwd=cwd,
        input=stdin_data,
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
        # Create a fake non-zero device file, zero device file, or failed/short dd case
        dev_dir = d / "dev"
        dev_dir.mkdir()
        dd_mode = rng.choice(["zero", "nonzero", "dd_fail", "dd_short_zero"])
        is_zero = dd_mode == "zero"
        if dd_mode == "zero":
            (dev_dir / "rsd1c").write_bytes(b"\x00" * 65536)
            (dev_dir / "xbd1").write_bytes(b"\x00" * 65536)
        elif dd_mode == "dd_short_zero":
            # Short 4 KiB read (must NOT be treated as a 64 KiB all-zero virgin disk!)
            (dev_dir / "rsd1c").write_bytes(b"\x00" * 4096)
            (dev_dir / "xbd1").write_bytes(b"\x00" * 4096)
        else:
            (dev_dir / "rsd1c").write_bytes(b"\x00" * 4096 + b"X" + b"\x00" * 61439)
            (dev_dir / "xbd1").write_bytes(b"NONZERO" + b"\x00" * 65529)
        if dd_mode == "dd_fail":
            # Simulated I/O error from dd (exits 1 with 0 bytes stdout)
            write_exec(fakebin / "dd", "#!/bin/sh\nexit 1\n")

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
                ("M=/rw;", f"M={d}/rw_obsd;"),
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
            tag = (
                "rw_obsd:formatted_on_failed_or_short_dd"
                if dd_mode in ("dd_fail", "dd_short_zero")
                else "rw_obsd:formatted_nonzero_disk"
            )
            detail = (
                f"OpenBSD qubes-rw-setup invoked fdisk/newfs on {dd_mode} disk read!"
                if dd_mode in ("dd_fail", "dd_short_zero")
                else "OpenBSD qubes-rw-setup formatted a disk whose first 64 KiB were non-zero!"
            )
            findings.record(tag, detail, {"dd_mode": dd_mode, "ops": ops})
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
                ('[ -c "/dev/$D" ]', f'[ -f "{dev_dir}/$D" ]'),
                ("/dev/$D", f"{dev_dir}/$D"),
            ],
            d / "qubes-rw-setup-fbsd",
        )
        ops_log.write_text("", encoding="utf-8")
        rw_dir = d / "rw fbsd" if rng.random() < 0.3 else d / "rw_fbsd"
        h_dir = d / "home_fbsd"
        h_dir.mkdir()
        (d / ".qubes-test-hooks").write_text("", encoding="utf-8")
        env_fb = {
            "PATH": f"{fakebin}:/usr/bin:/bin",
            "D": "xbd1",
            "M": str(rw_dir),
            "H": str(h_dir),
            "QUBES_TEST_ROOT": str(d),
        }
        r2 = run_sh(["sh", str(fbsd_sb)], env=env_fb)
        ops2 = ops_log.read_text(encoding="utf-8")
        if not is_zero and "newfs" in ops2:
            tag2 = (
                "rw_fbsd:formatted_on_failed_or_short_dd"
                if dd_mode in ("dd_fail", "dd_short_zero")
                else "rw_fbsd:formatted_nonzero_disk"
            )
            findings.record(
                tag2,
                f"FreeBSD qubes-rw-setup formatted disk on {dd_mode}!",
                {"dd_mode": dd_mode, "ops": ops2},
            )
        if " " in str(rw_dir) and (r2.returncode != 0 or (d / "rw").exists()):
            findings.record(
                "rw_fbsd:unquoted_M_wordsplit",
                "FreeBSD qubes-rw-setup splits unquoted $M/$H on whitespace (created stray path)",
                {"M": str(rw_dir), "stderr": r2.stderr.strip()},
            )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 9. fortune-guard.sh (FreeBSD) ----
def fuzz_fortune_guard(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="fg_", dir=tmp_root))
    try:
        use_space = rng.random() < 0.25
        root_dir = d / "img root" if use_space else d / "imgroot"
        (root_dir / "usr/share/skel").mkdir(parents=True)
        (root_dir / "home/alice").mkdir(parents=True)
        (root_dir / "root").mkdir(parents=True)

        fortune_line = "if [ -x /usr/bin/fortune ] ; then /usr/bin/fortune freebsd-tips ; fi\n"
        (root_dir / "usr/share/skel/dot.profile").write_text(fortune_line, encoding="utf-8")

        victim = d / "outside_victim"
        orig_victim = f"SENSITIVE_TARGET\n{fortune_line}"
        victim.write_text(orig_victim, encoding="utf-8")

        mode = rng.choice(["symlink_profile", "symlink_pre", "normal"])
        if mode == "symlink_profile":
            os.symlink(victim, root_dir / "home/alice/.profile")
        elif mode == "symlink_pre":
            (root_dir / "home/alice/.profile").write_text(fortune_line, encoding="utf-8")
            os.symlink(victim, root_dir / "home/alice/.profile.g10b")
        else:
            (root_dir / "home/alice/.profile").write_text(fortune_line, encoding="utf-8")

        env = {"PATH": "/usr/bin:/bin", "DESTDIR": str(root_dir)}
        r = run_sh(["sh", str(SCRIPTS["fortune_guard"])], env=env)
        if mode in ("symlink_profile", "symlink_pre"):
            if victim.read_text(encoding="utf-8") != orig_victim:
                findings.record(
                    f"fortune_guard:symlink_overwrite_{mode}",
                    f"fortune-guard.sh followed user home symlink ({mode}) and overwrote target outside home",
                    {"mode": mode, "after": victim.read_text(encoding="utf-8")},
                )
        if use_space and r.stdout.strip() == "0":
            findings.record(
                "fortune_guard:unquoted_destdir_wordsplit",
                "fortune-guard.sh splits unquoted $D in glob expansion when DESTDIR contains spaces",
                {"DESTDIR": str(root_dir), "stdout": r.stdout, "stderr": r.stderr},
            )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 10. qubes-update-run (OpenBSD) ----
def fuzz_update_run(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="ur_", dir=tmp_root))
    try:
        fakebin = d / "bin"
        pdir = d / "libexec"
        logdir = d / "log"
        backup = d / "backup"
        moved_file = d / "target_file"
        backup_copy = backup / "root" / "target_file"
        pdir.mkdir(parents=True)
        backup.mkdir(parents=True)
        (backup / "root").mkdir(parents=True)
        (backup / "MANIFEST").write_text("same /target_file\n", encoding="utf-8")

        # Initial file exists before pre-adopt moves it aside.
        moved_file.write_text("ORIGINAL", encoding="utf-8")
        restore_log = d / "restore.log"

        scenario = rng.choice(["sig_reject_ours", "pkg_fail_ours", "missing_ours", "clean_ok"])
        write_exec(fakebin / "syspatch", "#!/bin/sh\n[ \"$1\" = -l ] && exit 0\nexit 2\n")
        write_exec(fakebin / "qubesdb-read", "#!/bin/sh\nexit 2\n")
        write_exec(fakebin / "pkg_info", "#!/bin/sh\necho qubes-vm-agent-0.1.6.15\n")
        write_exec(fakebin / "pkg_delete", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "sha256", "#!/bin/sh\nsha256sum 2>/dev/null || cksum\n")
        write_exec(
            fakebin / "pkg_add",
            "#!/bin/sh\n"
            + (
                "echo 'signify: signature mismatch for qubes-vm-agent' ; exit 0\n"
                if scenario == "sig_reject_ours"
                else "echo 'fatal error' ; exit 1\n"
                if scenario == "pkg_fail_ours"
                else "echo 'ok' ; exit 0\n"
            ),
        )
        write_exec(
            pdir / "qubes-update-env",
            "QUBES_UPDATES_PROXY=http://127.0.0.1:8082\n"
            "QUBES_PKG_REPO=file:///mock\n"
            "QUBES_PKG_PATH=file:///mock\n"
            "qubes_theirs() { :; }\n"
            "qubes_ours() { echo qubes-vm-agent; }\n"
            + (
                "qubes_repo_names() { echo other-pkg; }\n"
                if scenario == "missing_ours"
                else "qubes_repo_names() { echo qubes-vm-agent; }\n"
            )
            + "qubes_dep_miss_only() { return 1; }\n",
        )
        write_exec(
            pdir / "qubes-kernel-errata",
            "#!/bin/sh\n[ \"$1\" = pending ] && exit 1\nexit 0\n",
        )
        write_exec(pdir / "upgrades-status-notify", "#!/bin/sh\nexit 0\n")
        write_exec(
            pdir / "qubes-preadopt",
            f"#!/bin/sh\n"
            f"if [ \"$1\" = move ]; then\n"
            f"  mv '{moved_file}' '{backup_copy}'\n"
            f"  echo '{backup}'\n"
            f"  exit 0\n"
            f"fi\n"
            f"if [ \"$1\" = restore ]; then\n"
            f"  echo RESTORED >> '{restore_log}'\n"
            f"  mv '{backup_copy}' '{moved_file}'\n"
            f"  exit 0\n"
            f"fi\n"
            f"exit 0\n",
        )

        sb = make_sandbox_script(
            SCRIPTS["update_run_obsd"].read_text(encoding="utf-8"),
            [
                ("P=/usr/local/libexec/qubes", f"P={pdir}"),
                ("LOGDIR=/var/log/qubes/qubes-update", f"LOGDIR={logdir}"),
                ("/usr/local/bin/qubesdb-read", f"{fakebin}/qubesdb-read"),
                ("/var/run/qubes", f"{d}/run"),
                ("/etc/qubes", f"{d}/etc"),
                ("/var/backups/qubes-adopt", f"{d}/adopt"),
            ],
            d / "qubes-update-run",
        )
        env = {"PATH": f"{fakebin}:/usr/bin:/bin"}
        r = run_sh(["sh", str(sb)], env=env)
        if scenario in ("sig_reject_ours", "pkg_fail_ours", "missing_ours"):
            if r.returncode != 24:
                findings.record(
                    f"update_run:wrong_rc_{scenario}",
                    f"qubes-update-run exited {r.returncode} instead of 24 on {scenario}",
                    {"scenario": scenario, "stdout": r.stdout, "stderr": r.stderr},
                )
            if not moved_file.is_file():
                findings.record(
                    f"update_run:missing_rollback_{scenario}",
                    f"qubes-update-run failed ({scenario}) without calling unadopt/restore, leaving pre-adopted files missing!",
                    {"scenario": scenario, "rc": r.returncode},
                )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 11. qubes.ConnectTCP + all three qubes.USBDetach / SetDateTime / PostInstall ----
def fuzz_wave4_rpcs(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="rpc_", dir=tmp_root))
    try:
        # 11a. OPNsense qubes.ConnectTCP symlink + 10-qubes-agent-rpc.sh filtering
        ct = SCRIPTS["connect_tcp_opn"]
        if not ct.is_symlink() or os.readlink(ct) != "/dev/tcp/127.0.0.1":
            findings.record(
                "connect_tcp:bad_symlink_target",
                f"qubes.ConnectTCP is not a symlink to /dev/tcp/127.0.0.1",
                {"path": str(ct)},
            )
        rpc_dir = d / "etc/qubes-rpc"
        rpc_dir.mkdir(parents=True)
        fakebin = d / "bin"
        adv_log = d / "adv.log"
        os.symlink("/dev/tcp/127.0.0.1", rpc_dir / "qubes.ConnectTCP")
        os.symlink("/dev/tcp/127.0.0.1", rpc_dir / "qubes.ConnectTCP.pkgsave")
        os.symlink("/dev/tcp/192.0.2.9", rpc_dir / "qubes.ConnectTCP+8080")
        os.symlink("/etc/passwd", rpc_dir / "qubes.BadLink")
        write_exec(fakebin / "timeout", "#!/bin/sh\nshift\n\"$@\"\n")
        write_exec(fakebin / "qubesdb-read", "#!/bin/sh\necho full\n")
        write_exec(fakebin / "kldstat", "#!/bin/sh\nexit 1\n")
        write_exec(fakebin / "kldload", "#!/bin/sh\nexit 1\n")
        write_exec(fakebin / "qvm-features-request", f"#!/bin/sh\nprintf '%s\\n' \"$@\" > '{adv_log}'\n")
        rpc_sb = make_sandbox_script(
            SCRIPTS["agent_rpc_opn"].read_text(encoding="utf-8"),
            [
                ("/opt/qubes/bin", str(fakebin)),
                ("dir=/etc/qubes-rpc", f"dir={rpc_dir}"),
            ],
            d / "10-qubes-agent-rpc.sh",
        )
        run_sh(["sh", str(rpc_sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"})
        adv = adv_log.read_text(encoding="utf-8").splitlines() if adv_log.is_file() else []
        if "supported-rpc.qubes.ConnectTCP=1" not in adv:
            findings.record(
                "connect_tcp:not_advertised",
                "10-qubes-agent-rpc.sh failed to advertise qubes.ConnectTCP",
                {"adv": adv},
            )
        if any("pkgsave" in x or "BadLink" in x for x in adv):
            findings.record(
                "connect_tcp:advertised_junk_link",
                f"10-qubes-agent-rpc.sh advertised backup/invalid symlink: {adv}",
                {"adv": adv},
            )

        # 11b. All three qubes.USBDetach scripts
        run_dir = d / "var/run/qubes"
        run_dir.mkdir(parents=True)
        kill_log = d / "kill.log"
        # Plant a statefile for empty-busid and dotdot edge cases
        (run_dir / "usb-import-dom1-.state").write_text("12345\n", encoding="utf-8")
        (run_dir / "usb-import-..-..state").write_text("12345\n", encoding="utf-8")
        (run_dir / "usb-import-dom1-1-2.state").write_text("12345\n", encoding="utf-8")
        write_exec(fakebin / "ps", "#!/bin/sh\necho qvhci-import\n")
        write_exec(fakebin / "sleep", "#!/bin/sh\nexit 0\n")

        usb_case = rng.choice([
            ("empty_busid", "dom1\n"),
            ("backslash_read", "dom\\1 1-2\n"),
            ("bad_chars", "dom1;id 1-2\n"),
            ("dotdot", ".. .\n"),
            ("empty_line", "\n"),
        ])
        u_tag, u_in = usb_case
        for os_key in ("usb_detach_obsd", "usb_detach_fbsd", "usb_detach_opn"):
            # Recreate statefiles before each OS script since a trigger removes it.
            (run_dir / "usb-import-dom1-.state").write_text("12345\n", encoding="utf-8")
            (run_dir / "usb-import-..-..state").write_text("12345\n", encoding="utf-8")
            (run_dir / "usb-import-dom1-1-2.state").write_text("12345\n", encoding="utf-8")
            kill_log.write_text("", encoding="utf-8")
            # Override kill builtin via shell function prepended to sandbox copy
            src = SCRIPTS[os_key].read_text(encoding="utf-8")
            wrapper = (
                f"kill() {{ echo kill \"$@\" >> '{kill_log}'; return 1; }}\n"
                + src.replace("/var/run/qubes", str(run_dir))
            )
            sb = d / f"{os_key}.sh"
            write_exec(sb, wrapper)
            r = run_sh(["sh", str(sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"}, stdin_data=u_in)
            klog = kill_log.read_text(encoding="utf-8")
            if u_tag == "empty_busid" and ("kill -TERM 12345" in klog or r.returncode == 0):
                findings.record(
                    f"{os_key}:accepts_missing_busid",
                    f"{os_key} accepted single-field stdin (empty busid) and acted on usb-import-dom1-.state",
                    {"stdin": u_in, "kill_log": klog},
                )
            if u_tag == "backslash_read" and ("kill -TERM 12345" in klog or r.returncode == 0):
                findings.record(
                    f"{os_key}:read_without_r_mangles_backslash",
                    f"{os_key} uses 'read' without '-r', stripping backslashes from untrusted domain/busid",
                    {"stdin": u_in, "kill_log": klog},
                )

        # 11c. All three qubes.SetDateTime scripts
        date_log = d / "date.log"
        write_exec(
            fakebin / "date",
            f"#!/bin/sh\n"
            f"echo date \"$@\" >> '{date_log}'\n"
            f"if [ \"$1\" = -u ] && [ \"$2\" = +%s ]; then echo 1798000000; exit 0; fi\n"
            f"if [ \"$1\" = -u ] && [ \"$2\" = -j ]; then\n"
            f"  if [ \"$4\" = %s ]; then echo 202612230000.00; exit 0; fi\n"
            f"  case \"$5\" in 1970-*) echo 100 ;; 2026-11-29*) echo 1795910400 ;; *) echo 1798000100 ;; esac\n"
            f"  exit 0\n"
            f"fi\n"
            f"exit 0\n",
        )
        write_exec(fakebin / "logger", "#!/bin/sh\nexit 0\n")
        dt_case = rng.choice([
            ("epoch_1970", "1970-01-01T00:01:40+00:00\n"),
            ("leading_ws", "  2026-12-23T12:00:00+00:00  \n"),
            ("invalid_fmt", "2026-12-23;id\n"),
            ("valid_utc", "2026-12-23T12:00:00+00:00\n"),
        ])
        dt_tag, dt_in = dt_case
        for os_key in ("set_dt_obsd", "set_dt_fbsd", "set_dt_opn"):
            date_log.write_text("", encoding="utf-8")
            src = SCRIPTS[os_key].read_text(encoding="utf-8").replace(
                "PATH=/bin:/sbin:/usr/bin:/usr/sbin", f"PATH={fakebin}:/usr/bin:/bin"
            )
            sb = d / f"{os_key}.sh"
            write_exec(sb, src)
            r = run_sh(["sh", str(sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"}, stdin_data=dt_in)
            dlog = date_log.read_text(encoding="utf-8")
            if dt_tag == "epoch_1970" and r.returncode == 0 and "date -u 202612230000.00" in dlog:
                findings.record(
                    f"{os_key}:accepts_pre_floor_1970_date",
                    f"{os_key} accepted 1970 timestamp without minimum floor check (unlike FreeBSD/OPNsense)",
                    {"stdin": dt_in, "date_log": dlog},
                )
            if dt_tag == "leading_ws" and r.returncode == 0:
                findings.record(
                    f"{os_key}:strips_whitespace_missing_ifs",
                    f"{os_key} accepted leading/trailing whitespace due to missing IFS= on read",
                    {"stdin": dt_in},
                )

        # 11d. All three qubes.PostInstall scripts
        pi_dir = d / "post-install.d"
        pi_dir.mkdir(parents=True)
        pi_case = rng.choice(["subdir_dot_sh", "fail_then_ok"])
        if pi_case == "subdir_dot_sh":
            (pi_dir / "50-bogus.sh").mkdir()
        else:
            write_exec(pi_dir / "10-fail.sh", "#!/bin/sh\nexit 1\n")
            write_exec(pi_dir / "90-ok.sh", "#!/bin/sh\nexit 0\n")
        for os_key in ("post_install_obsd", "post_install_fbsd", "post_install_opn"):
            src = SCRIPTS[os_key].read_text(encoding="utf-8").replace(
                "/etc/qubes/post-install.d", str(pi_dir)
            )
            sb = d / f"{os_key}.sh"
            write_exec(sb, src)
            r = run_sh(["sh", str(sb)], env={"PATH": "/usr/bin:/bin"})
            if pi_case == "subdir_dot_sh" and r.returncode != 0:
                findings.record(
                    f"{os_key}:execs_directory_matching_glob",
                    f"{os_key} only checks [ -x ] without [ -f ], attempting to execute a directory named *.sh",
                    {"stderr": r.stderr.strip(), "rc": r.returncode},
                )
            if pi_case == "fail_then_ok" and r.returncode == 0:
                findings.record(
                    f"{os_key}:swallows_hook_failure",
                    f"{os_key} exited 0 despite an earlier post-install hook exiting 1",
                    {"rc": r.returncode},
                )
    finally:
        shutil.rmtree(d, ignore_errors=True)


# ---- 12. qubes-home-fill & qubes-supervise (OpenBSD) ----
def fuzz_home_fill_and_supervise(rng, tmp_root, findings):
    d = Path(tempfile.mkdtemp(prefix="hs_", dir=tmp_root))
    try:
        fakebin = d / "bin"
        # 12a. qubes-home-fill
        rw = d / "rw"
        tmpl = d / "home.tmpl"
        (rw / "home").mkdir(parents=True)
        (tmpl / "alice").mkdir(parents=True)
        (tmpl / "alice/bashrc").write_text("ok\n", encoding="utf-8")

        victim_dir = d / "victim_outside"
        victim_dir.mkdir()
        dangling_target = victim_dir / "created_by_root"

        hf_mode = rng.choice(["dangling_symlink", "mount_prefix"])
        if hf_mode == "dangling_symlink":
            # User plants a dangling symlink /rw/home/alice -> victim_outside/created_by_root
            # [ -e "$RW/home/alice" ] is FALSE for a dangling symlink!
            os.symlink(dangling_target, rw / "home/alice")
        write_exec(fakebin / "mount", f"#!/bin/sh\necho '/dev/sd1a on {rw} type ffs'\n")

        hf_sb = make_sandbox_script(
            SCRIPTS["home_fill_obsd"].read_text(encoding="utf-8"),
            [
                ("RW=/rw", f"RW={rw}"),
                ("/home.tmpl", str(tmpl)),
            ],
            d / "qubes-home-fill",
        )
        run_sh(["sh", str(hf_sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"})
        if hf_mode == "dangling_symlink" and dangling_target.exists():
            findings.record(
                "home_fill:follows_dangling_symlink",
                "qubes-home-fill uses [ -e ] instead of [ -e ] || [ -L ], following a dangling symlink in /rw/home",
                {"target": str(dangling_target)},
            )

        # 12b. qubes-supervise (run 1 bounded iteration with mocked commands)
        r_dir = d / "var/run/qubes"
        l_dir = d / "var/log/qubes"
        s_dir = d / "sbin"
        x_dir = d / "libexec"
        r_dir.mkdir(parents=True)
        l_dir.mkdir(parents=True)
        s_dir.mkdir(parents=True)
        x_dir.mkdir(parents=True)

        pid_victim = d / "pid_symlink_victim"
        pid_victim.write_text("KEEP\n", encoding="utf-8")
        os.symlink(pid_victim, r_dir / "qrexec-agent.pid")

        write_exec(s_dir / "qubesdb-daemon", "#!/bin/sh\nexit 0\n")
        write_exec(x_dir / "qrexec-agent", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "pgrep", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "chown", "#!/bin/sh\nexit 0\n")
        write_exec(fakebin / "chmod", "#!/bin/sh\nexit 0\n")
        # sleep exits the supervisor loop cleanly on first 5s sleep
        write_exec(fakebin / "sleep", "#!/bin/sh\n[ \"$1\" = 5 ] && kill -TERM $PPID 2>/dev/null\nexit 0\n")

        sup_sb = make_sandbox_script(
            SCRIPTS["supervise_obsd"].read_text(encoding="utf-8"),
            [
                ("S=/usr/local/sbin; X=/usr/local/libexec/qubes", f"S={s_dir}; X={x_dir}"),
                ("L=/var/log/qubes", f"L={l_dir}"),
                ("R=/var/run/qubes", f"R={r_dir}"),
                ("command -v perl", "false"),
            ],
            d / "qubes-supervise",
        )
        run_sh(["sh", str(sup_sb)], env={"PATH": f"{fakebin}:/usr/bin:/bin"})
        if pid_victim.read_text(encoding="utf-8") != "KEEP\n":
            findings.record(
                "supervise:pidfile_symlink_clobber",
                "qubes-supervise redirects $qa into $R/qrexec-agent.pid without removing/checking symlink",
                {"after": pid_victim.read_text(encoding="utf-8")},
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
        ("fortune_guard", lambda tmp: fuzz_fortune_guard(rng, tmp, findings)),
        ("update_run", lambda tmp: fuzz_update_run(rng, tmp, findings)),
        ("wave4_rpcs", lambda tmp: fuzz_wave4_rpcs(rng, tmp, findings)),
        ("home_fill_supervise", lambda tmp: fuzz_home_fill_and_supervise(rng, tmp, findings)),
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
