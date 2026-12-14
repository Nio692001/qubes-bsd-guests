"""Stand-in for the qubesdb Python module (C extension in qubes-core-qubesdb/python), for OpenBSD
(lab, project 19; from the FreeBSD stand-in of project 18, stage 4 step 3). Uses the qubesdb command-line client
of the OpenBSD lab build (/root/qa/bin)
and covers what upstream's qubesagent/firewall.py uses: read, multiread, list, write, rm, watch,
read_watch. Values come back as bytes and paths as str, as from the C module."""
import errno
import select
import subprocess

B = '/root/qa/bin/'


class Error(Exception):
    pass


class QubesDB:
    def __init__(self):
        self._watches = []
        self._proc = None

    @staticmethod
    def _run(cmd, *args):
        return subprocess.run([B + cmd] + list(args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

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
        # qubesdb-watch flushes after each path (OpenBSD has no stdbuf, and none is needed); -n: qubesdb-watch stops after one event
        # by default. If it ever exits, read_watch returns None and the firewall worker stops and removes its
        # rules, so clients fall to the netvm's default block (fail closed).
        # bufsize=0: an unbuffered pipe, so select() below sees every line. With Python's default buffering a
        # readline() can pull several paths into the buffer at once, and select() would then wait for the next
        # event before handling the rest.
        self._proc = subprocess.Popen([B + 'qubesdb-watch', '-n', '2147483647'] + self._watches, bufsize=0,
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def read_watch(self):
        # Like the C module, return to the caller when interrupted: wait at most a second, then raise
        # EINTR, so the worker sees SIGTERM and SIGHUP (it retries on OSError).
        if not select.select([self._proc.stdout], [], [], 1.0)[0]:
            raise OSError(errno.EINTR, 'no watch event')
        line = self._proc.stdout.readline()
        if not line:
            return None
        return line.decode().rstrip('\n')
