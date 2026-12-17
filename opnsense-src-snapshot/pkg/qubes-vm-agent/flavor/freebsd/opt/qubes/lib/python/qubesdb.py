"""Stand-in for the qubesdb Python module (C extension in qubes-core-qubesdb/python), for FreeBSD
Uses the qubesdb command-line client (/opt/qubes/bin)
and covers what upstream's qubesagent/firewall.py uses: read, multiread, list, write, rm, watch,
read_watch. Values come back as bytes and paths as str, as from the C module."""
import errno
import os
import select
import subprocess

B = '/opt/qubes/bin/'


class Error(Exception):
    pass


class QubesDB:
    def __init__(self):
        self._watches = []
        self._proc = None
        self._buf = b''

    @staticmethod
    def _run(cmd, *args):
        return subprocess.run([B + cmd] + list(args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
        self._buf = b''

    def read(self, path):
        r = self._run('qubesdb-read', '-r', path)
        if r.returncode == 0:
            return r.stdout[:-1] if r.stdout.endswith(b'\n') else r.stdout
        if r.returncode == 2:
            return None
        raise Error('qubesdb-read {} failed'.format(path))

    def multiread(self, path):
        r = self._run('qubesdb-multiread', '-f', '-r', path)
        if r.returncode != 0:
            raise Error('qubesdb-multiread {} failed'.format(path))
        out = {}
        for line in r.stdout.split(b'\n'):
            if b' = ' in line:
                k, v = line.split(b' = ', 1)
                out[k.decode()] = v
        return out

    def list(self, path):
        r = self._run('qubesdb-list', '-f', path)
        if r.returncode != 0:
            raise Error('qubesdb-list {} failed'.format(path))
        return [p for p in r.stdout.decode().split('\n') if p]

    def write(self, path, value):
        if self._run('qubesdb-write', path, value).returncode != 0:
            raise Error('qubesdb-write {} failed'.format(path))

    def rm(self, path):
        self._run('qubesdb-rm', path)

    def watch(self, path):
        # one watching process for all paths; restarted when a path is added (only at start-up)
        self._watches.append(path)
        if self._proc:
            self._proc.kill()
            self._proc.wait()
        # line-buffered, or the paths would wait in the pipe buffer; -n: qubesdb-watch stops after one event
        # by default. If it ever exits, read_watch returns None and the firewall worker stops and removes its
        # rules, so clients fall to the netvm's default block (fail closed).
        self._proc = subprocess.Popen(['stdbuf', '-oL', B + 'qubesdb-watch', '-n', '2147483647'] + self._watches,
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def read_watch(self):
        # Like the C module, return to the caller when interrupted: wait at most a second, then raise
        # EINTR, so the worker sees SIGTERM and SIGHUP (it retries on OSError).
        # v2 (v2, 2026-12-04): read the pipe ourselves. v1 used select() and then the buffered
        # readline(): when several events arrived together, readline() pulled all of them into Python's buffer
        # and returned one; select() then saw an empty pipe, so the rest (often the trigger write
        # /qubes-firewall/<ip>) waited until the next event and a new rule was not applied (fail-open).
        fd = self._proc.stdout.fileno()
        while b'\n' not in self._buf:
            if not select.select([fd], [], [], 1.0)[0]:
                raise OSError(errno.EINTR, 'no watch event')
            chunk = os.read(fd, 4096)
            if not chunk:
                return None
            self._buf += chunk
        line, self._buf = self._buf.split(b'\n', 1)
        return line.decode()
