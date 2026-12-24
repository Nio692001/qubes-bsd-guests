#!/usr/bin/env python3
"""Exercise real shell scripts in scratch trees with offline BSD command doubles."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[4]
OPEN = ROOT / "openbsd/agent/qubes-vm-agent"
LIB = OPEN / "files/usr/local/libexec/qubes"
FB = ROOT / "freebsd-src-snapshot/pkg/qubes-vm-agent"
OPN = ROOT / "opnsense-src-snapshot/pkg/qubes-vm-agent"


class Services(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.t = Path(tmp.name)
        self.env = dict(os.environ, PATH=f"{self.t}:/usr/bin:/bin", T=str(self.t))
        self.stub("id", "echo 0")
        for cmd in ("logger", "sleep", "chown", "kldstat"):
            self.stub(cmd, ":")

    def stub(self, name, body):
        path = self.t / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def invoke(self, path, data="", args=(), changes=(), shell="sh"):
        script = path.read_text().replace("/var/run/qubes", str(self.t))
        script = script.replace("/usr/local/libexec/qubes", str(self.t))
        script = script.replace("/var/backups/qubes-adopt", f"{self.t}/backup")
        script = script.replace("/var/log/qubes", f"{self.t}/log")
        script = script.replace("/var/db/qubes", f"{self.t}/db")
        script = "\n".join(line for line in script.splitlines() if not line.startswith("PATH="))
        for old, new in changes:
            script = script.replace(old, new)
        return subprocess.run([shell, "-c", script, "fixture", *args], input=data, text=True,
                              cwd=self.t, env=self.env, capture_output=True, timeout=4).returncode

    def test_usb(self):
        self.stub("qrexec-client-vm", 'echo "$@" > "$T/args"; echo 444 > "$5"')
        self.stub("ps", "echo '1000 qvhci-import'")
        for base in (OPEN, FB, OPN):
            rpc = base / "files/etc/qubes-rpc"
            for name in ("qubes.USBAttach", "qubes.USBDetach"):
                for data in ("-q bus\n", "a\n", "a -x\n", "a b c\n", "a b\\c\n"):
                    self.assertNotEqual(self.invoke(rpc/name, data), 0)
            self.assertEqual(self.invoke(rpc/"qubes.USBAttach", "a-b 1",
                                         changes=[("! -c /dev/qvhci", "! -c /dev/null")]), 0)
            self.assertIn("-- a-b qubes.USB+1", (self.t/"args").read_text())
            state = self.t / "usb-import-{}@{}.state".format("a-b", 1)
            self.assertTrue(state.exists())
            self.assertNotEqual(self.invoke(rpc/"qubes.USBDetach", "a-b 1"), 0)
            self.assertTrue(state.exists())
            self.stub("ps", "echo '0 qvhci-import'")
            self.stub("fakekill", "exit 0")
            self.assertNotEqual(self.invoke(rpc/"qubes.USBDetach", "a-b 1",
                                           changes=[("kill -", "fakekill -"), ("-lt 50", "-lt 2")]), 0)
            self.assertTrue(state.exists())
            self.stub("ps", "echo '1000 qvhci-import'")
            state.unlink()

    def test_post_install(self):
        (self.t/"dir.sh").mkdir()
        self.stub("a.sh", "exit 7")
        self.stub("b.sh", 'touch "$T/done"')
        for base in (OPEN, FB, OPN):
            rc = self.invoke(base/"files/etc/qubes-rpc/qubes.PostInstall",
                             changes=[("/etc/qubes/post-install.d", str(self.t))])
            self.assertEqual(rc, 7)
            (self.t/"done").unlink()

    def test_features(self):
        (self.t/".qubes-test-hooks").touch()
        self.env.update(QUBES_TEST_ROOT=str(self.t), QVM_FR_DIR=str(self.t))
        for file in [OPEN/"files/usr/local/bin/qvm-features-request"] + [
                base/"files/opt/qubes/bin/qvm-features-request" for base in (FB, OPN)]:
            for arg in ("..=v", "a\nb=v", "a=.", "a=..", "a=b\nc", "a=b/c"):
                self.assertNotEqual(self.invoke(file, args=[arg]), 0, arg)
            self.assertEqual(self.invoke(file, args=["foo.bar=some value"]), 0)
            self.assertEqual(self.invoke(file, args=["a="]), 0)
            self.assertEqual((self.t/"features-request/a").read_text(), "")
            (self.t/"features-request/a").unlink()

    def test_set_date(self):
        self.stub("date", r"""
case "$*" in
  '-u +%s') echo 1800000000 ;;
  *' -f %s '*) /bin/date -u -d "@$5" "$6" ;;
  *' -j '*) /bin/date -u -d "$5" "$6" ;;
  *) touch "$T/set" ;;
esac""")
        for file in (OPEN/"overlay-0618/etc/qubes-rpc/qubes.SetDateTime",
                     FB/"flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime",
                     OPN/"flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime"):
            for day in ("2025-01-01", "2027-02-31", " 2027-01-01", "9999-01-01"):
                self.assertNotEqual(self.invoke(file, day+"T00:00:00+00:00\n"), 0, day)
            self.assertEqual(self.invoke(file, "2027-01-15T08:00:02+0000\n"), 0)
            self.assertFalse((self.t/"set").exists())
            self.assertEqual(self.invoke(file, "2027-01-15T08:00:03+00:00\n"), 0)
            (self.t/"set").unlink()

    def test_proxy_owners(self):
        self.stub("timeout", '[ "$1" = 3 ] && echo 1')
        self.stub("nc", 'touch "$T/called"')
        for base in (OPEN, FB, OPN):
            rpc = base/("files" if base == OPEN else "flavor/freebsd")/"etc/qubes-rpc/qubes.UpdatesProxy"
            command = "fstat" if base == OPEN else "sockstat"
            row = ("{} my proxy 27 3 internet stream tcp {}" if base == OPEN
                   else "{} my proxy 27 3 tcp4 {} *:*")
            root = row.format("root", "127.0.0.1:8082")
            self.stub(command, "echo '"+root+"'")
            self.assertEqual(self.invoke(rpc), 0)
            (self.t/"called").unlink()
            for addr in ("127.0.0.1:8082", "[::1]:8082", "*:8082"):
                self.stub(command, "echo '"+root+"'\necho '"+row.format("user", addr)+"'")
                self.assertNotEqual(self.invoke(rpc), 0)
                self.assertFalse((self.t/"called").exists())

    def test_home(self):
        src = self.t/"tmpl"
        dst = self.t/"rw/home"
        src.mkdir()
        dst.mkdir(parents=True)
        for name in ("keep", "copy"):
            (src/name).mkdir()
            (src/name/"data").write_text("new")
        (src/"linked").symlink_to(src/"copy")
        (dst/"keep").symlink_to(self.t/"missing")
        self.env.update(QUBES_TEST_ROOT=str(self.t), QUBES_RW_TEST="1")
        (self.t/".qubes-test-hooks").touch()
        self.assertEqual(self.invoke(LIB/"qubes-home-fill",
                                    changes=[("/home.tmpl", str(src)), ("RW=/rw", f"RW={self.t}/rw")]), 0)
        self.assertTrue((dst/"keep").is_symlink())
        self.assertEqual((dst/"copy/data").read_text(), "new")
        self.assertFalse((dst/"linked").is_symlink())
        self.assertFalse(list(dst.glob(".fill.*")))

    def test_crontab_error(self):
        self.stub("ct", 'if [ "$1" = -l ]; then exit 1; fi; touch "$T/written"')
        self.env.update(QUBES_TEST_ROOT=str(self.t), QUBES_CRONTAB=str(self.t/"ct"))
        (self.t/".qubes-test-hooks").touch()
        self.assertNotEqual(self.invoke(LIB/"qubes-time-cron", args=["add"]), 0)
        self.assertFalse((self.t/"written").exists())

    def test_rw_setup(self):
        self.stub("sysctl", "echo sd1:")
        for cmd in ("disklabel", "mount", "fstyp", "mount_nullfs", "diskinfo"):
            self.stub(cmd, "exit 0")
        for cmd in ("newfs", "fdisk"):
            self.stub(cmd, 'touch "$T/formatted"; exit 1')
        for file in (OPEN/"files/usr/local/sbin/qubes-rw-setup", FB/"flavor/freebsd/opt/qubes/sbin/qubes-rw-setup"):
            for size, code in ((10, 0), (65536, 1), (65536, 0)):
                self.stub("dd", 'for arg do case $arg in of=*) exec > "${arg#of=}";; esac; done\n'
                          f"head -c {size} /dev/zero; exit {code}")
                self.invoke(file, changes=[("/rw", str(self.t/"rw")), ("/home", str(self.t/"home")),
                                           ("-c \"/dev/$D\"", "-c /dev/null"), ("-c /dev/$D", "-c /dev/null"),
                                           ("/usr/local/bin/qubesdb-read", "false")])
                self.assertEqual((self.t/"formatted").exists(), size == 65536 and code == 0)
                (self.t/"formatted").unlink(missing_ok=True)

    def test_mount_and_grow(self):
        file = OPEN/"files/usr/local/sbin/qubes-rw-setup"
        rw = str(self.t/"rw")
        self.stub("sysctl", "echo sd1:")
        self.stub("disklabel", "printf 'bytes/sector: 512\\ntotal sectors: 10000\\n  a: 9900 64 4.2BSD\\n'")
        self.stub("dumpfs", "echo 'size 1000 fsize 1024'")
        self.stub("growfs", 'touch "$T/grew"')
        self.stub("fsck", 'touch "$T/checked"; exit "$FSCK"')
        self.stub("trim", 'touch "$T/trimmed"')
        self.stub("mount", 'echo "sd1a on $T/rw type ffs"')
        self.env["FSCK"] = "1"
        changes = [("/rw", rw), ("/usr/local/bin/qubesdb-read", "false"),
                   ("/usr/local/sbin/qubes-fstrim", str(self.t/"trim")), ("/home.tmpl", str(self.t/"tmpl"))]
        self.invoke(file, changes=changes)
        self.assertFalse((self.t/"checked").exists())
        self.stub("mount", ":")
        self.invoke(file, changes=changes)
        self.assertTrue((self.t/"checked").exists())
        self.assertFalse((self.t/"trimmed").exists())
        self.env["FSCK"] = "0"
        self.invoke(file, changes=changes)
        self.assertTrue((self.t/"grew").exists())
        self.assertTrue((self.t/"trimmed").exists())

    def test_bindhome(self):
        file = FB/"flavor/freebsd/opt/qubes/sbin/qubes-rw-setup"
        self.stub("mount", 'echo "/dev/$D on $M (ufs)"')
        self.stub("mount_nullfs", 'printf "%s\\n" "$@" > "$T/bind"; exit 1')
        (self.t/".qubes-test-hooks").touch()
        self.env.update(QUBES_TEST_ROOT=str(self.t), D="test disk", M=str(self.t/"private home"),
                        H=str(self.t/"mounted home"))
        self.assertNotEqual(self.invoke(file), 0)
        self.assertEqual((self.t/"bind").read_text().splitlines()[-2:],
                         [self.env["M"]+"/home", self.env["H"]])

    def test_supervise(self):
        import fcntl
        target = self.t/"canary"
        target.write_text("safe")
        (self.t/"qrexec-agent.pid").symlink_to(target)
        self.stub("pgrep", "echo 99")
        self.stub("sleep", "kill -TERM $PPID")
        self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash")
        self.assertEqual(target.read_text(), "safe")
        (self.t/"qrexec-agent.pid").unlink()
        # Symlinked lockfile must be refused without touching its target.
        lock_target = self.t/"lock-canary"
        lock_target.write_text("intact")
        lock_path = self.t/"qubes-supervise.lock"
        lock_path.unlink(missing_ok=True)
        lock_path.symlink_to(lock_target)
        self.assertNotEqual(self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash"), 0)
        self.assertEqual(lock_target.read_text(), "intact")
        self.assertFalse((self.t/"qrexec-agent.pid").exists())
        lock_path.unlink()
        # Directory lockfile must also be refused.
        lock_path.mkdir()
        self.assertNotEqual(self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash"), 0)
        self.assertFalse((self.t/"qrexec-agent.pid").exists())
        lock_path.rmdir()
        # Lock contention must fail without rewriting qrexec-agent.pid.
        with lock_path.open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertNotEqual(self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash"), 0)
        self.assertFalse((self.t/"qrexec-agent.pid").exists())
        # Directory PID file must be refused before launching any daemon.
        (self.t/"qrexec-agent.pid").mkdir()
        self.stub("pgrep", "exit 1")
        self.stub("qubesdb-daemon", 'touch "$T/db-started"')
        self.stub("qrexec-agent", 'touch "$T/qa-started"')
        self.assertNotEqual(self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash",
                                        changes=[("$S/qubesdb-daemon", f"{self.t}/qubesdb-daemon"),
                                                 ("$X/qrexec-agent", f"{self.t}/qrexec-agent")]), 0)
        self.assertFalse((self.t/"db-started").exists())
        self.assertFalse((self.t/"qa-started").exists())
        (self.t/"qrexec-agent.pid").rmdir()
        # Normal launch writes PID and releases the lock immediately on SIGTERM even with a bg child.
        self.stub("ps", 'case "$2:$4" in state=*) echo S ;; ppid=*) echo 1 ;; pgid=*) echo "$4" ;; esac')
        self.stub("pgrep", 'case "$*" in *qubesdb-daemon*) exit 1 ;; *) echo 99 ;; esac')
        self.stub("sleep", '[ "${1:-}" = 5 ] && kill -TERM $PPID || :')
        self.stub("qubesdb-daemon", '(/bin/sleep 5 >/dev/null 2>&1 & echo $! > "$T/sup-bg.pid")')
        self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell="bash",
                    changes=[("$S/qubesdb-daemon", f"{self.t}/qubesdb-daemon")])
        self.assertEqual((self.t/"qrexec-agent.pid").read_text(), "99\n")
        bg_pid = int((self.t/"sup-bg.pid").read_text().strip())
        try:
            with lock_path.open("a+") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        finally:
            try:
                os.kill(bg_pid, 15)
            except OSError:
                pass
        # Missing perl must fail closed without rewriting qrexec-agent.pid.
        (self.t/"qrexec-agent.pid").unlink()
        noperl = self.t/"noperl"
        noperl.mkdir()
        for stub_name in ("chown", "pgrep", "sleep", "qubesdb-daemon"):
            (noperl/stub_name).symlink_to(self.t/stub_name)
        for tool in ("mkdir", "chmod", "date", "mktemp", "mv", "rm", "printf", "grep", "head", "ps"):
            found = subprocess.run(["sh", "-c", f"PATH=/usr/bin:/bin command -v {tool}"],
                                   capture_output=True, text=True).stdout.strip()
            if found:
                (noperl/tool).symlink_to(found)
        saved_path = self.env["PATH"]
        self.env["PATH"] = str(noperl)
        try:
            import shutil
            self.assertNotEqual(self.invoke(OPEN/"files/usr/local/sbin/qubes-supervise", shell=shutil.which("bash") or "/bin/bash",
                                            changes=[("$S/qubesdb-daemon", f"{self.t}/qubesdb-daemon")]), 0)
        finally:
            self.env["PATH"] = saved_path
        self.assertFalse((self.t/"qrexec-agent.pid").exists())

    def test_supervise_master_tracking(self):
        import shutil
        import signal
        import time
        sup = OPEN / "files/usr/local/sbin/qubes-supervise"
        shell = shutil.which("bash") or "/bin/bash"

        def cleanup_launches():
            lp = self.t / "launches"
            if lp.exists():
                for line in lp.read_text().splitlines():
                    line = line.strip()
                    if line.isdigit():
                        try:
                            os.kill(int(line), signal.SIGKILL)
                        except OSError:
                            pass

        def reset_state():
            cleanup_launches()
            for name in ("qrexec-agent.pid", "tick", "launches", "snaps",
                         "lsnaps", "zcheck", "qubes-supervise.lock", "mode",
                         "qa-exit", "qa-exit-all"):
                (self.t / name).unlink(missing_ok=True)
            (self.t / "log").mkdir(exist_ok=True)

        self.stub("qrexec-agent", r'''
echo "$$" >> "$T/launches"
if [ -f "$T/qa-exit-all" ]; then
    exit 0
fi
if [ -f "$T/qa-exit" ]; then
    n=$(wc -l < "$T/launches" | tr -d ' ')
    [ "$n" -eq 1 ] && exit 0
fi
exec /bin/sleep 10
''')
        self.stub("sleep", r'''
if [ "${1:-}" = 5 ]; then
    t=$(cat "$T/tick" 2>/dev/null || echo 0)
    if [ -f "$T/qrexec-agent.pid" ]; then
        printf '%s:%s\n' "$t" "$(cat "$T/qrexec-agent.pid")" >> "$T/snaps"
    else
        printf '%s:MISSING\n' "$t" >> "$T/snaps"
    fi
    if [ -f "$T/launches" ]; then
        printf '%s:%s\n' "$t" "$(wc -l < "$T/launches" | tr -d ' ')" >> "$T/lsnaps"
    else
        printf '%s:0\n' "$t" >> "$T/lsnaps"
    fi
    if [ -n "${ZOMBIE_CHECK_TICK:-}" ] && [ "$t" -eq "$ZOMBIE_CHECK_TICK" ]; then
        m1=$(head -n 1 "$T/launches")
        if [ -r "/proc/$m1/stat" ]; then
            awk -F') ' '{split($2,a," "); print a[1]}' "/proc/$m1/stat" > "$T/zcheck"
        else
            echo REAPED > "$T/zcheck"
        fi
    fi
    max=${MAX_TICKS:-2}
    if [ "$t" -ge "$max" ]; then
        kill -TERM "$PPID"
    fi
fi
''')

        # 1a. Spawned master survives concurrent newest-first forked child.
        reset_state()
        self.env["MAX_TICKS"] = "2"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
if [ "$t" -eq 1 ]; then
    exit 1
fi
m=$(head -n 1 "$T/launches")
printf '88888\n%s\n' "$m"
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
m=$(head -n 1 "$T/launches" 2>/dev/null || true)
case "$opt:$p" in
state=*) echo S ;;
ppid=:88888) echo "${m:-1}" ;;
ppid=:*) echo 1 ;;
pgid=:88888) echo "${m:-88888}" ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 1, launches)
            m = launches[0]
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m}\n")
            snaps = (self.t / "snaps").read_text().splitlines()
            self.assertEqual(snaps, [f"1:{m}", f"2:{m}"])
        finally:
            cleanup_launches()

        # 1b-i. Crashed master restarts even while forked child remains in pgrep.
        reset_state()
        (self.t / "qa-exit").touch()
        self.env["MAX_TICKS"] = "2"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
if [ "$t" -eq 1 ]; then
    exit 1
fi
echo 777
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
m1=$(head -n 1 "$T/launches" 2>/dev/null || true)
case "$opt:$p" in
state=*) echo S ;;
ppid=:777) echo "${m1:-1}" ;;
ppid=:*) echo 1 ;;
pgid=:777) echo "${m1:-777}" ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 2, launches)
            m2 = launches[1]
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m2}\n")
        finally:
            cleanup_launches()

        # 1b-ii. Zombie master still listed in pgrep restarts even while child remains.
        reset_state()
        (self.t / "qa-exit").touch()
        self.env["MAX_TICKS"] = "2"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
if [ "$t" -eq 1 ]; then
    exit 1
fi
m1=$(head -n 1 "$T/launches")
printf '777\n%s\n' "$m1"
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
m1=$(head -n 1 "$T/launches" 2>/dev/null || true)
case "$opt:$p" in
state=:"$m1") echo Z ;;
state=*) echo S ;;
ppid=:777) echo "${m1:-1}" ;;
ppid=:*) echo 1 ;;
pgid=:777) echo "${m1:-777}" ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 2, launches)
            m2 = launches[1]
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m2}\n")
        finally:
            cleanup_launches()

        # 1c. Startup adoption picks master over newest-first child and restarts if adopted master dies.
        reset_state()
        self.env["MAX_TICKS"] = "3"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
case "$t" in
1) printf '6601\n10393\n' ;;
2) printf '7702\n6601\n10393\n' ;;
3) printf '6601\n' ;;
esac
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=:6601|ppid=:7702) echo 10393 ;;
ppid=:10393) echo 1 ;;
ppid=:*) echo 1 ;;
pgid=:6601|pgid=:7702|pgid=:10393) echo 10393 ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 1, launches)
            m_new = launches[0]
            snaps = (self.t / "snaps").read_text().splitlines()
            self.assertEqual(snaps, ["1:10393", "2:10393", f"3:{m_new}"])
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m_new}\n")
        finally:
            cleanup_launches()

        # 1d. Startup adoption refuses orphaned child of dead master recorded in pidfile.
        reset_state()
        (self.t / "qrexec-agent.pid").write_text("10393\n")
        self.env["MAX_TICKS"] = "1"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
printf '6601\n'
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=:6601) echo 1 ;;
pgid=:6601) echo 10393 ;;
ppid=:*) echo 1 ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 1, launches)
            m_new = launches[0]
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m_new}\n")
        finally:
            cleanup_launches()

        # 1e. Startup adoption refuses orphans of both the latest and an older dead master.
        reset_state()
        (self.t / "qrexec-agent.pid").write_text("74695\n")
        self.env["MAX_TICKS"] = "1"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
printf '32086\n25143\n'
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=:32086|ppid=:25143) echo 1 ;;
pgid=:32086) echo 74695 ;;
pgid=:25143) echo 38358 ;;
ppid=:*) echo 1 ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 1, launches)
            m_new = launches[0]
            self.assertNotIn(m_new, ("32086", "25143"))
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m_new}\n")
        finally:
            cleanup_launches()

        # 1f. Saved orphan in pidfile is refused even when a genuine leader is available.
        reset_state()
        (self.t / "qrexec-agent.pid").write_text("6601\n")
        self.env["MAX_TICKS"] = "2"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
printf '6601\n20400\n'
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=*) echo 1 ;;
pgid=:6601) echo 10393 ;;
pgid=:20400) echo 20400 ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            self.assertFalse((self.t / "launches").exists())
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), "20400\n")
            self.assertEqual((self.t / "snaps").read_text().splitlines(), ["1:20400", "2:20400"])
        finally:
            cleanup_launches()

        # 1g. Saved orphan alone in pidfile is refused and replaced by a new master.
        reset_state()
        (self.t / "qrexec-agent.pid").write_text("6601\n")
        self.env["MAX_TICKS"] = "1"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
printf '6601\n'
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=*) echo 1 ;;
pgid=:6601) echo 10393 ;;
pgid=:*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            launches = (self.t / "launches").read_text().splitlines()
            self.assertEqual(len(launches), 1, launches)
            m_new = launches[0]
            self.assertNotEqual(m_new, "6601")
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), f"{m_new}\n")
        finally:
            cleanup_launches()

        # 1h. Saved-PID priority prefers the saved leader over an older leader.
        reset_state()
        (self.t / "qrexec-agent.pid").write_text("20400\n")
        self.env["MAX_TICKS"] = "1"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
printf '20400\n10393\n'
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
case "$opt:$p" in
state=*) echo S ;;
ppid=*) echo 1 ;;
pgid=*) echo "$p" ;;
esac
''')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            self.assertFalse((self.t / "launches").exists())
            self.assertEqual((self.t / "qrexec-agent.pid").read_text(), "20400\n")
        finally:
            cleanup_launches()

        # 1i. Child wait() is invoked for both zombie and missing-from-pgrep exited masters.
        reset_state()
        (self.t / "qa-exit").touch()
        (self.t / "waited").unlink(missing_ok=True)
        self.env["MAX_TICKS"] = "2"
        self.env["ZOMBIE_CHECK_TICK"] = "2"
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
if [ "$t" -eq 2 ]; then
    /bin/sleep 0.1
fi
exit 1
''')
        self.stub("ps", r'''
opt="$2"
p="$4"
m1=$(head -n 1 "$T/launches" 2>/dev/null || true)
case "$opt:$p" in
state=:"$m1") echo Z ;;
state=*) echo S ;;
ppid=*) echo 1 ;;
pgid=*) echo "$p" ;;
esac
''')
        wait_wrap = ('child= dbchild=',
                     'wait() { printf "%s\\n" "$*" >> "$T/waited"; builtin wait "$@"; }\n\tchild= dbchild=')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent"), wait_wrap])
            self.assertEqual(rc, 0)
            m1 = (self.t / "launches").read_text().splitlines()[0]
            waited = (self.t / "waited").read_text().splitlines() if (self.t / "waited").exists() else []
            self.assertIn(m1, waited, f"zombie wait() not called for {m1}: {waited}")
            zstate = (self.t / "zcheck").read_text().strip()
            self.assertNotEqual(zstate, "Z", f"exited master remained zombie: {zstate}")
        finally:
            cleanup_launches()
            self.env.pop("ZOMBIE_CHECK_TICK", None)

        # 1i-ii. Also verify wait() on the non-Z missing-from-pgrep branch.
        reset_state()
        (self.t / "qa-exit").touch()
        (self.t / "waited").unlink(missing_ok=True)
        self.env["MAX_TICKS"] = "2"
        self.stub("ps", 'case "$2:$4" in state=*) echo S ;; ppid=*) echo 1 ;; pgid=*) echo "$4" ;; esac')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent"), wait_wrap])
            self.assertEqual(rc, 0)
            m1 = (self.t / "launches").read_text().splitlines()[0]
            waited = (self.t / "waited").read_text().splitlines() if (self.t / "waited").exists() else []
            self.assertIn(m1, waited, f"missing-from-pgrep wait() not called for {m1}: {waited}")
        finally:
            cleanup_launches()

        # 1j. Restart backoff waits the full 60s after 3 quick exits in a row.
        reset_state()
        (self.t / "qa-exit-all").touch()
        self.env["MAX_TICKS"] = "7"
        self.stub("date", r'''
if [ "${1:-}" = "+%s" ]; then
    t=$(cat "$T/tick" 2>/dev/null || echo 0)
    if [ "$t" -ge 7 ]; then
        echo 1700000060
    elif [ "$t" -eq 6 ]; then
        echo 1700000059
    else
        echo 1700000000
    fi
else
    exec /bin/date "$@"
fi
''')
        self.stub("pgrep", r'''
case "$*" in
*qubesdb-daemon*) exit 0 ;;
esac
t=$(cat "$T/tick" 2>/dev/null || echo 0)
t=$((t + 1))
echo "$t" > "$T/tick"
exit 1
''')
        self.stub("ps", 'case "$2:$4" in state=*) echo S ;; ppid=*) echo 1 ;; pgid=*) echo "$4" ;; esac')
        try:
            rc = self.invoke(sup, shell=shell,
                             changes=[("$X/qrexec-agent", f"{self.t}/qrexec-agent")])
            self.assertEqual(rc, 0)
            lsnaps = (self.t / "lsnaps").read_text().splitlines()
            self.assertEqual(lsnaps, ["1:1", "2:2", "3:3", "4:4", "5:4", "6:4", "7:5"])
        finally:
            cleanup_launches()
            self.env.pop("MAX_TICKS", None)
            time.sleep(0.05)

    def test_preadopt(self):
        self.stub("pkg_add", "echo 'qubes-vm-agent-1->2'")
        self.stub("signify", 'exit "$VERIFY"')
        self.stub("pkg_info", "exit 1")
        self.stub("sha256", "echo hash")
        (self.t/"qubes-update-env").write_text('QUBES_PKG_REPO=file://$T; QUBES_PKG_PATH=$QUBES_PKG_REPO\n'
            'qubes_repo_url() { echo "$QUBES_PKG_REPO"; }\nqubes_ours() { echo qubes-vm-agent; }\n')
        (self.t/"qubes-pkg.pub").touch()
        (self.t/"SHA256.sig").touch()
        for name, verify, link in [("qubes-a", 1, False), ("../bin/id", 0, False),
                                   ("/etc/passwd", 0, False), ("qubes-a", 0, True), ("qubes-a", 0, False)]:
            self.env["VERIFY"] = str(verify)
            pl = self.t/"+CONTENTS"
            pl.unlink(missing_ok=True)
            if link:
                pl.symlink_to("SHA256.sig")
            else:
                pl.write_text("@cwd /usr/local/bin\n"+name+"\n")
            subprocess.run(["tar", "czf", "qubes-vm-agent-2.tgz", "+CONTENTS"], cwd=self.t, check=True)
            rc = self.invoke(LIB/"qubes-preadopt", args=["list"], changes=[("/etc/signify", str(self.t))])
            self.assertEqual(rc == 0, name == "qubes-a" and not verify and not link, name)
        self.env["VERIFY"] = "0"
        gui_paths = [
            ("/usr/X11R6/lib/modules/drivers", "dummyqbs_drv.so", True),
            ("/usr/X11R6/lib/modules/input", "qubes_drv.so", True),
            ("/usr/local/lib", "libxf86-qubes-common.so.1.0", True),
            ("/usr/local/bin", "qgui-windraw", True),
            ("/usr/local/share/qubes-gui", "kshrc", True),
            ("/usr/local/share/applications", "xterm.desktop", True),
            ("/usr/X11R6/bin", "Xorg", False),
            ("/etc", "passwd", False),
        ]
        for cwd, fname, allowed in gui_paths:
            (self.t/"+CONTENTS").write_text(f"@cwd {cwd}\n{fname}\n")
            subprocess.run(["tar", "czf", "qubes-vm-agent-2.tgz", "+CONTENTS"], cwd=self.t, check=True)
            rc = self.invoke(LIB/"qubes-preadopt", args=["list"], changes=[("/etc/signify", str(self.t))])
            self.assertEqual(rc == 0, allowed, f"{cwd}/{fname}")

    def test_update_lock(self):
        import fcntl
        self.stub("qubesdb-read", "exit 0")
        changes = [("/usr/local/bin/qubesdb-read", "qubesdb-read")]
        lock_target = self.t/"update-lock-canary"
        lock_target.write_text("intact")
        (self.t/"qubes-update.lock").symlink_to(lock_target)
        self.assertEqual(self.invoke(LIB/"qubes-update-run", changes=changes), 24)
        self.assertEqual(lock_target.read_text(), "intact")
        (self.t/"qubes-update.lock").unlink()
        # Directory lockfile and unwritable lockfile must both exit 24.
        (self.t/"qubes-update.lock").mkdir()
        self.assertEqual(self.invoke(LIB/"qubes-update-run", changes=changes), 24)
        (self.t/"qubes-update.lock").rmdir()
        (self.t/"qubes-update.lock").write_text("")
        (self.t/"qubes-update.lock").chmod(0o400)
        try:
            if os.geteuid() != 0:
                self.assertEqual(self.invoke(LIB/"qubes-update-run", changes=changes), 24)
        finally:
            (self.t/"qubes-update.lock").chmod(0o600)
            (self.t/"qubes-update.lock").unlink()
        with (self.t/"qubes-update.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.invoke(LIB/"qubes-update-run", changes=changes), 24)
        self.assertEqual(self.invoke(LIB/"qubes-update-run", changes=changes), 100)
        self.assertEqual(self.invoke(LIB/"qubes-update-run", args=["--log"]), 64)
        # R4D-4: background child spawned inside run() must not inherit flock fd 9.
        (self.t/"qubes-update-env").write_text("QUBES_PKG_REPO=\nqubes_theirs() { :; }\n")
        self.stub("syspatch", '[ "${1:-}" = -l ] && exit 0; (/bin/sleep 5 >/dev/null 2>&1 & echo $! > "$T/bg.pid"); exit 2')
        self.stub("qubes-kernel-errata", "exit 1")
        self.stub("upgrades-status-notify", ":")
        self.stub("pkg_delete", ":")
        self.stub("pkg_info", ":")
        self.stub("sha256", "echo hash")
        self.stub("qubesdb-read", "exit 2")
        rc = self.invoke(LIB/"qubes-update-run", changes=[("/usr/local/bin/qubesdb-read", "qubesdb-read")])
        self.assertEqual(rc, 100)
        bg_pid = int((self.t/"bg.pid").read_text().strip())
        try:
            with (self.t/"qubes-update.lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        finally:
            try:
                os.kill(bg_pid, 15)
            except OSError:
                pass
        # Verbose pipeline (tee) must also not retain lock fd 9 when spawning bg children.
        (self.t/"bg.pid").unlink(missing_ok=True)
        self.stub("tee", '(/bin/sleep 5 >/dev/null 2>&1 & echo $! > "$T/tee-bg.pid"); cat >/dev/null')
        rc = self.invoke(LIB/"qubes-update-run", args=["--verbose"],
                         changes=[("/usr/local/bin/qubesdb-read", "qubesdb-read")])
        self.assertEqual(rc, 100)
        pids = [int((self.t/f).read_text().strip()) for f in ("bg.pid", "tee-bg.pid")]
        try:
            with (self.t/"qubes-update.lock").open("a+") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        finally:
            for p in pids:
                try:
                    os.kill(p, 15)
                except OSError:
                    pass
        # Remaining grep pipelines (lines 93, 107, 120, 128) must not retain lock fd 9.
        grep_pids_file = self.t/"grep-bg.pids"
        self.stub("grep", '(/bin/sleep 5 >/dev/null 2>&1 & echo $! >> "$T/grep-bg.pids"); exec /usr/bin/grep "$@"')
        self.stub("syspatch", '[ "${1:-}" = -l ] && exit 0; echo "Relinking to create unique kernel... failed!"; exit 1')
        self.stub("pkg_add", "exit 0")
        self.stub("qubes-preadopt", 'case "$1" in move) mkdir -p "$T/pa"; touch "$T/pa/MANIFEST"; echo "$T/pa" ;; restore) : ;; esac')
        (self.t/"qubes-update-env").write_text("""QUBES_UPDATES_PROXY=http://127.0.0.1:8082
(/bin/sleep 5 >/dev/null 2>&1 & echo $! > "$T/env-bg.pid")
QUBES_PKG_REPO=url; QUBES_PKG_PATH=url
qubes_theirs() { echo pkg-a; }
qubes_ours() { echo qubes-vm-agent; }
qubes_repo_names() { echo qubes-vm-agent; }
qubes_dep_miss_only() { return 1; }
""")
        rc = self.invoke(LIB/"qubes-update-run", changes=[("/usr/local/bin/qubesdb-read", "qubesdb-read")])
        self.assertEqual(rc, 100)
        self.assertIn("proxy http://127.0.0.1:8082", (self.t/"log/qubes-update/update-agent.log").read_text())
        gpids = [int(x) for x in grep_pids_file.read_text().splitlines() if x.strip()]
        gpids.append(int((self.t/"env-bg.pid").read_text().strip()))
        self.assertGreaterEqual(len(gpids), 6)
        try:
            with (self.t/"qubes-update.lock").open("a+") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        finally:
            for p in gpids:
                try:
                    os.kill(p, 15)
                except OSError:
                    pass
        # Every remaining external command (rm, mktemp, cat, uname, wc) must not see fd 9 open.
        import shutil
        (self.t/"fd9-leaks").unlink(missing_ok=True)
        (self.t/"fd9-seen").unlink(missing_ok=True)
        (self.t/"backup/old").mkdir(parents=True, exist_ok=True)
        (self.t/"backup/old/MANIFEST").touch()
        (self.t/"backup/old/PENDING").touch()
        for tool in ("rm", "mktemp", "cat", "uname", "wc"):
            real = shutil.which(tool, path="/usr/bin:/bin")
            self.assertIsNotNone(real, tool)
            self.stub(tool, f'echo {tool} >> "$T/fd9-seen"\nif [ -e /proc/self/fd/9 ]; then echo {tool} >> "$T/fd9-leaks"; fi\nexec {real} "$@"')
        self.stub("grep", "exec /usr/bin/grep \"$@\"")
        self.stub("syspatch", '[ "${1:-}" = -l ] && exit 0; exit 2')
        (self.t/"qubes-update-env").write_text(
            "QUBES_PKG_REPO=\nqubes_theirs() { echo pkg-a; }\n")
        rc = self.invoke(LIB/"qubes-update-run", changes=[("/usr/local/bin/qubesdb-read", "qubesdb-read")])
        self.assertEqual(rc, 100)
        self.assertFalse((self.t/"fd9-leaks").exists(),
                         (self.t/"fd9-leaks").read_text() if (self.t/"fd9-leaks").exists() else "")
        seen = set((self.t/"fd9-seen").read_text().splitlines())
        self.assertEqual(seen, {"rm", "mktemp", "cat", "uname", "wc"})

    def test_restore_ownership(self):
        (self.t/"qubes-update-env").touch()
        saved = self.t/"backup/root/etc/qubes"
        saved.mkdir(parents=True)
        (saved/"managed").write_text("saved")
        (self.t/"backup/MANIFEST").write_text("differs /etc/qubes/managed\n")
        (self.t/"backup/PENDING").touch()
        self.stub("pkg_info", "exit 0")
        self.stub("mv", 'touch "$T/moved"; exit 1')
        self.stub("mkdir", "exit 1")
        self.assertEqual(self.invoke(LIB/"qubes-preadopt", args=["restore", str(self.t/"backup")]), 0)
        self.assertTrue((saved/"managed").exists())
        self.assertFalse((self.t/"moved").exists())
        self.assertFalse((self.t/"backup/PENDING").exists())

    def test_unadopt(self):
        (self.t/"qubes-update-env").write_text("""QUBES_PKG_REPO=url; QUBES_PKG_PATH=url
qubes_theirs() { :; }
qubes_ours() { echo qubes-vm-agent; }
qubes_repo_names() { qubes_ours; }
""")
        self.stub("qubes-preadopt", '''case "$1" in
move) mkdir -p "$T/backup/current"; touch "$T/backup/current/MANIFEST"; echo "$T/backup/current" ;;
restore) echo "$2" >> "$T/restored" ;;
esac''')
        self.stub("pkg_add", "echo 'signature mismatch'")
        self.stub("syspatch", "exit 2")
        self.stub("sha256", "cat")
        self.stub("pkg_info", ":")
        self.stub("qubes-kernel-errata", "exit 1")
        self.stub("qubesdb-read", "exit 2")
        (self.t/"backup/old").mkdir(parents=True)
        (self.t/"backup/old/MANIFEST").touch()
        (self.t/"backup/old/PENDING").touch()
        rc = self.invoke(LIB/"qubes-update-run", changes=[("/usr/local/bin/qubesdb-read", "qubesdb-read")])
        self.assertEqual(rc, 24)
        self.assertEqual((self.t/"restored").read_text().splitlines(),
                         [str(self.t/"backup/old"), str(self.t/"backup/current")])

    def test_audio_supervision(self):
        import time
        # FreeBSD qubes_audio uses daemon -f -r -R 2 -P ... -d -f qubes/mic
        (self.t/"rc.subr").write_text(
            'checkyesno() { eval "v=\\$$1"; [ "$v" = YES ]; }\n'
            'load_rc_config() { :; }\n'
            'run_rc_command() { eval "${start_cmd}"; }\n'
        )
        self.stub("pgrep", "exit 1")
        self.stub("daemon", 'echo "$@" >> "$T/fbsd-daemon.log"')
        fb_rc = (ROOT/"freebsd-src-snapshot/guest/audio/rc/freebsd/qubes_audio").read_text()
        fb_rc = (fb_rc.replace("/etc/rc.subr", str(self.t/"rc.subr"))
                      .replace("/usr/sbin/daemon", str(self.t/"daemon"))
                      .replace("/var/run/", str(self.t) + "/")
                      .replace("/var/log/qubes", str(self.t/"log")))
        self.assertEqual(subprocess.run(["sh", "-c", fb_rc, "fixture", "start"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        args = (self.t/"fbsd-daemon.log").read_text()
        self.assertIn("-f -r -R 2 -P", args)
        self.assertIn("-d -f qubes/mic", args)
        # OpenBSD qubes_audio restarts a disconnecting agent, matches ps -ww past 79 cols, and stops cleanly on rc_stop
        long_ps = (
            r'0 ksh -c \n\td=$1; p=$2; l=$3; shift 3\n\tchild=""\n\tstop_loop() {\n\t\t'
            r'[ -z "$child" ] || kill "$child" 2>/dev/null\n\t\t[ -z "$child" ] || wait "$child" 2>/dev/null\n\t\t'
            r'rm -f "$p"\n\t\texit 0\n\t}\n\ttrap stop_loop TERM INT HUP\n\twhile :; do\n\t\t'
            r'"$d" -d "$@" >> "$l" 2>&1 &\n\t\tchild=$!\n\t\twait "$child"\n\t\tchild=""\n\t\tsleep 2\n\tdone\n '
            r'qubes-audio-supervise /usr/local/libexec/qubes/qubes-audio-agent -f qubes/mic'
        )
        self.stub("ps", f"line='{long_ps}'\n" + 'if [ "${1:-}" = -ww ]; then printf "%s\\n" "$line"; else printf "%s\\n" "$line" | cut -c1-79; fi')
        self.stub("pkill", "exit 1")
        self.stub("fake-audio", 'echo x >> "$T/audio.runs"; exit 1')
        (self.t/"obsd-rc.subr").write_text('rc_cmd() { eval "rc_$1"; }\n')
        ob_rc = (OPEN/"files/etc/rc.d/qubes_audio").read_text()
        ob_rc = (ob_rc.replace("/etc/rc.d/rc.subr", str(self.t/"obsd-rc.subr"))
                      .replace("/usr/local/libexec/qubes/qubes-audio-agent", str(self.t/"fake-audio"))
                      .replace("/var/run/", str(self.t) + "/")
                      .replace("/var/log/qubes", str(self.t/"log"))
                      .replace("ksh -c", "sh -c")
                      .replace("sleep 2", "/bin/sleep 0.1")
                      .replace("sleep 1;", "/bin/sleep 0.1;"))
        self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "start"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "check"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            if (self.t/"audio.runs").exists() and len((self.t/"audio.runs").read_text().splitlines()) >= 2:
                break
            time.sleep(0.05)
        runs = len((self.t/"audio.runs").read_text().splitlines()) if (self.t/"audio.runs").exists() else 0
        self.assertGreaterEqual(runs, 2, "expected audio agent restart loop to run at least twice")
        self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "stop"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        self.assertFalse((self.t/"qubes-audio-sup.pid").exists())
        self.assertNotEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "check"],
                                           env=self.env, capture_output=True, timeout=4).returncode, 0)
        # PID-reuse safety: stale PID pointing to an unrelated root process must not report running or be signaled.
        decoy = subprocess.Popen(["/bin/sleep", "10"])
        try:
            (self.t/"qubes-audio-sup.pid").write_text(f"{decoy.pid}\n")
            self.stub("ps", "echo '0 /usr/sbin/sshd'")
            self.assertNotEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "check"],
                                               env=self.env, capture_output=True, timeout=4).returncode, 0)
            self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "stop"],
                                            env=self.env, capture_output=True, timeout=4).returncode, 0)
            self.assertFalse((self.t/"qubes-audio-sup.pid").exists())
            time.sleep(0.1)
            self.assertIsNone(decoy.poll())
        finally:
            decoy.terminate()
            decoy.wait(timeout=4)
        # Symlink safety: rc_start must refuse to follow a symlinked audio_log.
        log_dir = self.t/"log"
        log_dir.mkdir(exist_ok=True)
        log_link = log_dir/"qubes-audio.log"
        log_target = self.t/"log-target"
        if log_link.exists() or log_link.is_symlink():
            log_link.unlink()
        log_link.symlink_to(log_target)
        self.assertNotEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "start"],
                                           env=self.env, capture_output=True, timeout=4).returncode, 0)
        self.assertFalse(log_target.exists())
        self.assertFalse((self.t/"qubes-audio-sup.pid").exists())
        # Runtime PID symlink safety: swapping sup_pid to a symlink while running must stop the supervisor loop.
        log_link.unlink()
        audio_runs = self.t/"audio.runs"
        if audio_runs.exists():
            audio_runs.unlink()
        pid_file = self.t/"qubes-audio-sup.pid"
        pid_target = self.t/"pid-target"
        pid_target.write_text("keep")
        self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "start"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            if audio_runs.exists() and len(audio_runs.read_text().splitlines()) >= 1:
                break
            time.sleep(0.05)
        self.assertGreaterEqual(len(audio_runs.read_text().splitlines()), 1)
        pid_file.unlink()
        pid_file.symlink_to(pid_target)
        self.assertEqual(subprocess.run(["sh", "-c", ob_rc, "fixture", "stop"],
                                        env=self.env, capture_output=True, timeout=4).returncode, 0)
        self.assertTrue(pid_file.is_symlink())
        self.assertEqual(pid_target.read_text(), "keep")
        runs_at_stop = len(audio_runs.read_text().splitlines())
        time.sleep(0.35)
        runs_after = len(audio_runs.read_text().splitlines())
        self.assertEqual(runs_after, runs_at_stop, "supervisor kept restarting audio after sup_pid became a symlink")


if __name__ == "__main__":
    unittest.main()
