"""Stand-in for the qubesdb Python module (C extension in qubes-core-qubesdb/python), for FreeBSD/OPNsense.
Uses the qubesdb command-line client (/opt/qubes/bin) and covers what upstream's
qubesagent/firewall.py uses: read, multiread, list, write, rm, watch, read_watch.
Values come back as bytes and paths as str, as from the C module."""
import atexit
import errno
import os
import select
import signal
import subprocess
import weakref

B = '/opt/qubes/bin/'
STDBUF = '/usr/bin/stdbuf'
MAX_WATCH_BUF = 1048576


class Error(Exception):
    pass


def _unblock_signals():
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGHUP, signal.SIGTERM, signal.SIGINT})


def _close_weak(ref):
    obj = ref()
    if obj is not None:
        obj.close()


def _unescape_value(raw):
    if b'\\' not in raw:
        return raw
    out = bytearray()
    i = 0
    n = len(raw)
    while i < n:
        b = raw[i]
        if b == 92 and i + 1 < n:
            nxt = raw[i + 1]
            if nxt == 92:
                out.append(92)
                i += 2
                continue
            if nxt == 110:
                out.append(10)
                i += 2
                continue
            if nxt == 114:
                out.append(13)
                i += 2
                continue
            if nxt == 116:
                out.append(9)
                i += 2
                continue
            if nxt == 120 and i + 3 < n:
                try:
                    out.append(int(raw[i + 2:i + 4], 16))
                    i += 4
                    continue
                except ValueError:
                    pass
        out.append(b)
        i += 1
    return bytes(out)


class QubesDB:
    def __init__(self):
        self._watches = []
        self._proc = None
        self._buf = b''
        atexit.register(_close_weak, weakref.ref(self))

    def close(self):
        proc = self._proc
        self._proc = None
        self._buf = b''
        if proc is not None:
            try:
                proc.kill()
            except OSError:
                pass
            try:
                proc.wait(timeout=5)
            except TypeError:
                try:
                    proc.wait()
                except Exception:
                    pass
            except Exception:
                pass
            stdout = getattr(proc, 'stdout', None)
            if stdout is not None:
                try:
                    stdout.close()
                except OSError:
                    pass

    def __del__(self):
        self.close()

    @staticmethod
    def _run(cmd, *args):
        return subprocess.run([B + cmd] + list(args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def read(self, path):
        r = self._run('qubesdb-read', '-r', '--', path)
        if r.returncode == 0:
            return r.stdout[:-1] if r.stdout.endswith(b'\n') else r.stdout
        if r.returncode == 2:
            return None
        raise Error('qubesdb-read {} failed'.format(path))

    def multiread(self, path):
        r = self._run('qubesdb-multiread', '-f', '--', path)
        if r.returncode == 2:
            return {}
        if r.returncode != 0:
            raise Error('qubesdb-multiread {} failed'.format(path))
        out = {}
        for line in r.stdout.split(b'\n'):
            if not line:
                continue
            if b' = ' not in line:
                raise Error('malformed qubesdb-multiread line')
            k_raw, v_raw = line.split(b' = ', 1)
            try:
                k = k_raw.decode('utf-8')
            except UnicodeDecodeError:
                raise Error('invalid key encoding in qubesdb-multiread')
            if '\r' in k or '\n' in k or '\x00' in k:
                raise Error('control character in qubesdb key')
            if path and not k.startswith(path):
                raise Error('unexpected key outside prefix: {}'.format(k))
            if k in out:
                raise Error('duplicate key in qubesdb-multiread: {}'.format(k))
            out[k] = _unescape_value(v_raw)
        return out

    def list(self, path):
        r = self._run('qubesdb-list', '-f', '--', path)
        if r.returncode == 2:
            return []
        if r.returncode != 0:
            raise Error('qubesdb-list {} failed'.format(path))
        try:
            text = r.stdout.decode('utf-8')
        except UnicodeDecodeError:
            raise Error('invalid key encoding in qubesdb-list')
        return [p for p in text.split('\n') if p]

    def write(self, path, value):
        if self._run('qubesdb-write', '--', path, value).returncode != 0:
            raise Error(0, 'Error')

    def rm(self, path):
        self._run('qubesdb-rm', '--', path)

    def watch(self, path):
        # One watching process for all paths; restarted when a path is added.
        self._watches.append(path)
        self.close()
        self._buf = b''
        # Line-buffered so paths do not wait in stdio pipe buffers; -n keeps it running.
        # Unblock signals in the child so SIGTERM/SIGHUP are not masked by FirewallWorker.main().
        # If the watcher exits unexpectedly, read_watch returns None and PfWorker keeps the
        # last applied rules while exiting 1 for its supervisor to restart.
        self._proc = subprocess.Popen(
            [STDBUF, '-oL', B + 'qubesdb-watch', '-n', '2147483647', '--'] + list(self._watches),
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            preexec_fn=_unblock_signals,
        )

    def read_watch(self):
        # Like the C module, return to the caller when interrupted: wait at most a second, then raise
        # EINTR, so the worker sees SIGTERM and SIGHUP (it retries on OSError).
        # Read the pipe directly with a bounded buffer so coalesced events are never stranded.
        if self._proc is None or self._proc.stdout is None:
            return None
        fd = self._proc.stdout.fileno()
        while b'\n' not in self._buf:
            if len(self._buf) > MAX_WATCH_BUF:
                raise Error('qubesdb-watch line exceeds buffer limit')
            if not select.select([fd], [], [], 1.0)[0]:
                raise OSError(errno.EINTR, 'no watch event')
            chunk = os.read(fd, 4096)
            if not chunk:
                return None
            self._buf += chunk
        line, self._buf = self._buf.split(b'\n', 1)
        try:
            return line.decode('utf-8')
        except UnicodeDecodeError:
            raise Error('invalid path encoding from qubesdb-watch')
