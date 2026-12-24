"""Offline regression tests for the installed BSD GUI scripts."""
import os
import re
import socket
import subprocess as sp
import tempfile
import unittest
from pathlib import Path

COMMON = Path(__file__).resolve().parents[1]
FREE = COMMON.parents[1] / "freebsd-src-snapshot/build/gui"


class Gui(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.tree = Path(tmp.name)
        for n in (2, 3, 4):
            patch = next(COMMON.glob(f"000{n}-*.patch"))
            sp.run(["git", "apply", "--whitespace=nowarn", patch], cwd=cls.tree, check=True)
        cls.bsd = cls.tree / "bsd"
        cls.gui = cls.bsd / "gui5"
        cls.rpc = cls.gui / "rpc"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.t = t = Path(tmp.name)
        self.env = dict(PATH=f"{t}:/bin:/usr/bin", HOME=str(t), T=str(t), DISPLAY=":0",
                        XDG_DATA_HOME=str(t), XDG_DATA_DIRS="/nonexistent")
        (t / "applications").mkdir()
        with socket.socket(socket.AF_UNIX) as x:
            x.bind(str(t / "X0"))

    def stub(self, name, body):
        f = self.t / name
        f.write_text("#!/bin/sh\n" + body + "\n")
        f.chmod(0o755)

    def script(self, path):
        s = re.sub(r"^PATH=.*", 'PATH="$T:/bin:/usr/bin"', path.read_text(), flags=re.M)
        return s.replace("/tmp/.X11-unix", str(self.t)).replace("/var/run/qubes/", str(self.t)+"/")

    def shell(self, source, *args, data="", limit=4):
        return sp.run(["sh", "-c", source, "test", *args], input=data, text=True,
                      env=self.env, cwd=self.t, capture_output=True, timeout=limit)

    def test_desktop(self):
        self.stub("probe", 'printf "<%s>\\n" "$@"; exit 37')
        self.stub("xterm", 'test "$1" = -e && shift && exec "$@"')
        for runner in (FREE/"qubes-desktop-run", self.rpc/"qubes-desktop-run"):
            s = self.script(runner)
            entry = self.t / "applications/id.desktop"
            entry.write_text('[Desktop Entry]\nExec=probe "a b" "" %%f %U "*" "$(printf x)" ;\nTerminal=true\n')
            p = self.shell(s, "id")
            self.assertEqual((p.returncode, p.stdout), (37, "<a b>\n<>\n<%f>\n<*>\n<$(printf x)>\n<;>\n"))
            self.assertEqual(self.shell(s, str(entry)).returncode, 1)
            entry.write_text('[Desktop Entry]\nExec=probe ok ; probe second\n')
            p = self.shell(s, "id")
            self.assertEqual(p.stdout, "<ok>\n<;>\n<probe>\n<second>\n")
            entry.write_text('[Desktop Entry]\nExec=probe "unterminated\n')
            self.assertEqual(self.shell(s, "id").returncode, 1)

    def test_keymap(self):
        self.stub("qubesdb-read", 'test -e changed || echo de++')
        self.stub("qubesdb-watch", 'test ! -e changed && touch changed')
        self.stub("timeout", 'echo "$@" >> calls; shift; exec "$@"')
        for cmd in ("setxkbmap", "logger"):
            self.stub(cmd, "exit 0")
        for f in (FREE/"qubes-keymap", self.gui/"qubes-keymap"):
            (self.t/"changed").unlink(missing_ok=True)
            (self.t/"calls").write_text("")
            self.shell(self.script(f))
            calls = (self.t/"calls").read_text().splitlines()
            self.assertEqual(len(calls), 2)
            self.assertIn("-layout de,us", calls[0])
            self.assertIn("-layout us ", calls[1])

    def test_wait(self):
        self.stub("qubesdb-read", 'case "$1" in /default-user) echo user;; *) echo True;; esac')
        self.stub("pgrep", 'test "$*" = "-U 0 -x qubes-gui"')
        self.stub("xprop", "exit 1")
        self.stub("su", "exit 1")
        self.stub("sleep", ":")
        s = self.script(FREE/"pkg/qubes.WaitForSession").replace("300", "2")
        status = self.t/"gui-agent.status"
        mark = self.t/"gui-session-up.user"
        mark.touch()
        status.write_text("starting\n")
        self.assertEqual(self.shell(s).returncode, 1)
        status.write_text("connected\n")
        self.assertEqual(self.shell(s).returncode, 0)
        mark.unlink()
        mark.symlink_to(status)
        self.assertEqual(self.shell(s).returncode, 1)

    def test_session(self):
        self.stub("xprop", 'echo "$@" >> "$T/props"')
        self.stub("su", 'echo run >> starts; awk "BEGIN{for(i=0;i<1005;i++)print i}"; '
                        'if [ ! -e fast ]; then sleep 1.4; test -e "$MARK" && echo up > live; fi; rm -f X0')
        for f in (FREE/"qubes-run-xorg", self.bsd/"qubes-run-xorg"):
            s = self.script(f)
            loop = s[s.index("\tn=0\n\twhile [ $n"):s.index(") < /dev/null &\nXFLAGS")]
            loop = loop.replace("sleep $((n * 2))", ":")
            for fast in (False, True):
                for name in ("starts", "live", "props", "log", "X0", "fast"):
                    (self.t/name).unlink(missing_ok=True)
                with socket.socket(socket.AF_UNIX) as x:
                    x.bind(str(self.t/"X0"))
                if fast:
                    (self.t/"fast").touch()
                self.shell('DEFAULT_USER=user; SS=test; SL=log; export MARK="$T/mark"\n'+loop)
                self.assertEqual((self.t/"starts").read_text(), "run\n")
                self.assertEqual((self.t/"live").exists(), not fast)
                self.assertFalse((self.t/"mark").exists())
                self.assertIn("-remove _QUBES_SESSION_UP", (self.t/"props").read_text())
                self.assertEqual(sum(x.isdigit() for x in (self.t/"log").read_text().splitlines()), 1000)

    def test_bus(self):
        self.stub("id", "echo 1000")
        self.stub("dbus-launch", 'echo DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/bus; echo DBUS_SESSION_BUS_PID=$TEST_PID')
        self.env["TEST_PID"] = str(os.getpid())
        for f in (FREE/"20-qubes-gui.sh", self.bsd/"pkg/vmshell.d/20-qubes-gui.sh"):
            s = self.script(f).replace("/tmp/.qubes-dbus-session", str(self.t)+"/old")
            s += '\nprintf "%s" "$DBUS_SESSION_BUS_ADDRESS"'
            d = self.t/".qubes-dbus-session"
            d.mkdir(mode=0o700, exist_ok=True)
            meta = d/"bus"
            meta.unlink(missing_ok=True)
            outside = self.t/"outside"
            outside.write_text("DBUS_SESSION_BUS_ADDRESS=unix:path=/old\ntouch ran\n")
            meta.symlink_to(outside)
            self.assertEqual(self.shell(s).stdout, "")
            self.assertTrue(meta.is_symlink())
            meta.unlink()
            for pid in ("", "0", "-1", "2x"):
                meta.write_text("DBUS_SESSION_BUS_ADDRESS=unix:path=/old\nDBUS_SESSION_BUS_PID="+pid+"\n")
                self.assertEqual(self.shell(s).stdout, "unix:path=/tmp/bus")
            meta.write_text(outside.read_text())
            self.shell(s)
            self.assertFalse((self.t/"ran").exists())
            self.assertEqual(meta.stat().st_mode & 0o777, 0o600)
            d.chmod(0o755)
            self.assertEqual(self.shell(s).stdout, "")
            d.chmod(0o700)
            meta.unlink()
            self.env["TEST_PID"] = "0"
            self.assertEqual(self.shell(s).stdout, "")
            self.assertFalse(meta.exists())
            self.env["TEST_PID"] = str(os.getpid())

    def test_menus(self):
        self.stub("qubesdb-read", "echo full")
        (self.t/r"applications/a\nb.desktop").write_text("[Desktop Entry]\nName=Test\n")
        p = self.shell(self.script(self.rpc/"qubes.GetAppmenus"))
        self.assertEqual(p.stdout.strip(), r"a\nb.desktop:Name=Test")

    def test_terminal(self):
        self.stub("xterm", "exit 37")
        s = self.script(self.rpc/"qubes.ShowInTerminal").replace("/tmp/qsit-", str(self.t)+"/qsit-")
        p = self.shell(s, data="line\n", limit=2)
        self.assertEqual(p.returncode, 37, p.stderr)
        self.assertFalse(list(self.t.glob("qsit-*")))
        self.stub("xterm", 'd=$8; sleep 0.4; printf "DONE\\n" > "$d/in"; exit 0')
        p2 = self.shell(s, data="hello\n", limit=3)
        self.assertEqual(p2.returncode, 0, p2.stderr)
        self.assertIn("DONE", p2.stdout)
        self.assertFalse(list(self.t.glob("qsit-*")))

    def test_probe(self):
        s = self.script(self.gui/"qubes-gui-svccheck")
        self.assertNotIn("chown", s)
        self.assertNotIn("pgrep", s)
        probe = self.t/".local/share/applications/gs-probe.desktop"
        probe.parent.mkdir(parents=True)
        target = self.t/"target"
        target.write_text("untouched")
        probe.symlink_to(target)
        part = s[s.index("# probe entry"):s.index("# GetAppmenus")]
        self.shell('asu() { sh -c "$@" ; }\n'+part)
        self.assertEqual(target.read_text(), "untouched")
        probe.unlink()
        pre = 'asu() { sh -c "$@" ; }\nT="$HOME/scratch"; mkdir "$T"\n'
        run = self.shell(pre+part+'test -f "$HOME/.local/share/applications/gs-probe.desktop"')
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertFalse(probe.exists())

    def test_selftest(self):
        s = self.script(self.gui/"qubes-gui-selftest")
        self.assertNotIn("ps -U", s)
        self.assertIn('asuser \'qubes-xdg-icon "$1"\'', s)
        self.assertIn('asuser \'cat -- "$1"\'', s)
        features = self.bsd/"pkg/post-install.d/20-qubes-gui-features.sh"
        part = s[s.index("# post-install advertising"):s.index("[ -x /etc/qubes-rpc/qubes.PostInstall")]
        p = self.shell('t() { echo "$@"; }\n'+part.replace("/etc/qubes/post-install.d", str(features.parent)))
        self.assertIn("PostInstall-gui PASS", p.stdout)

    def test_diagnostic_children(self):
        # Exercise the actual su argument boundary and time-limited command
        # with an ordinary process in place of the privileged login.
        self.stub("su", 'test "$1" = -m && test "$2" = guest || exit 2\n'
                        'shift 2; export AS_USER=guest; exec sh "$@"')
        self.stub("qubes.StartApp", 'printf "%s\\n" "$AS_USER" "$QUBES_GUI_DIAG" "$1" > "$HOME/args"\n'
                                   'exec sleep 30')
        other = sp.Popen(["sleep", "30"])
        try:
            for name, start, end in (("selftest", "asuser() {", "for XW in"),
                                     ("svccheck", "asu() {", "XL=$(")):
                s = self.script(self.gui/("qubes-gui-"+name))
                wrapper = s[s.index(start):s.index(end)]
                cmd = next(x for x in s.splitlines() if "timeout " in x and "qubes.StartApp" in x)
                cmd = re.sub(r"timeout -k 2 \d+ /etc/qubes-rpc/", "timeout -k 1 1 ", cmd)
                cmd = cmd.split("</dev/null")[0]
                part = 'u=guest; U=guest; H=$HOME; home=$HOME; id=$1\n'+wrapper+cmd
                arg = "two words; printf wrong"
                run = self.shell(part, arg)
                self.assertEqual(run.returncode, 124, run.stderr)
                user, tag, got = (self.t/"args").read_text().splitlines()
                self.assertEqual((user, got), ("guest", arg))
                self.assertIn("gui-"+name+"-", tag)
                self.assertIsNone(other.poll())
        finally:
            other.terminate()
            other.wait()

    def test_user_icon(self):
        self.stub("su", 'shift 2; export AS_USER=guest; exec sh "$@"')
        self.stub("qubes-xdg-icon", 'test "$AS_USER" = guest && printf "%s\\n" "$1"')
        self.stub("cat", 'test "$AS_USER" = guest && test "$1" = -- && printf "%s\\n" "$2"')
        s = self.script(self.gui/"qubes-gui-selftest")
        part = s[s.index("asuser() {"):s.index("for XW in")]
        part += s[s.index("src=$(asuser"):s.index(' | asuser "$R/qubes.GetImageRGBA"', s.index("src=$(asuser"))]
        path = "/path with spaces/icon;false"
        run = self.shell('home=$HOME; u=guest; icon=$1\n'+part.replace("if [ -n", "[ -n")+"\n", path)
        self.assertEqual(run.stdout, "-\n"+path+"\n", run.stderr)

    def test_controller_mode(self):
        s = (FREE/"pkg/build-pkg-freebsd.sh").read_text()
        ctl = self.t/"usr/local/libexec/qubes/qubes-network-control"
        ctl.parent.mkdir(parents=True)
        ctl.touch(mode=0o555)
        part = s[s.index('ctl="$S/'):s.index('big=$(find')]
        self.assertEqual(self.shell("S=$T\n"+part).returncode, 0)
        self.assertEqual(ctl.stat().st_mode & 0o777, 0o500)

    def test_image(self):
        self.stub("qubes-img-rgba", 'wc -c < "$1"')
        s = self.script(self.rpc/"qubes.GetImageRGBA")
        self.assertEqual(self.shell(s, data="-\nabc").stdout.strip(), "3")
        self.assertEqual(self.shell(s, data="-\n"+"a"*10485760).stdout.strip(), "10485760")
        self.assertNotEqual(self.shell(s, data="-\n"+"a"*(10485760+1)).returncode, 0)
        self.assertNotEqual(self.shell(s, data="/dev/null\n").returncode, 0)
        self.stub("find", "touch called")
        (self.t/".icons/hicolor").mkdir(parents=True)
        for pattern in "*?[]":
            self.shell(self.script(self.rpc/"qubes-xdg-icon"), pattern)
        self.assertFalse((self.t/"called").exists())
        self.stub("rsvg-convert", 'printf "%s\\n" "$*" > "$HOME/rsvg_args"; out=""; while [ $# -gt 0 ]; do if [ "$1" = -o ]; then out=$2; shift 2; else shift; fi; done; printf "PNG" > "$out"')
        self.stub("qubes-img-rgba", 'cat "$1"')
        svg = self.shell(s.replace("/tmp/qimg-", str(self.t)+"/qimg-"), data="svg:-\n<svg></svg>\n")
        self.assertEqual(svg.returncode, 0, svg.stderr)
        self.assertIn("--width 512 --height 512", (self.t/"rsvg_args").read_text())
        self.assertNotIn("8192", (self.t/"rsvg_args").read_text())


if __name__ == "__main__":
    unittest.main()
