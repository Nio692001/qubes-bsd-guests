#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""kseries.py: read a stacked kernel patch series without the tree it applies to.

The series in openbsd/kernel-patches is applied to OpenBSD's sys.tar.gz, which is
not part of this repository.  This module parses every patch (file sections,
hunks, line counts) and applies the series to a sparse model of the tree: a
file the series creates is known in full; of a base file only the lines some
hunk shows (as context or as removed text) are known, at the line numbers the
hunks give.  Every hunk must then sit at its stated line, and every line it
shows must agree with what earlier patches left there.  That catches a hunk
whose counts are wrong, a patch that no longer fits the patches before it, and
context that a hand edit broke, all without the base tree.

It also gives the tests the series' own code: source_of() returns a file the
series creates, as it is after a given patch, and c_function() cuts one
function out of it.

  python3 kseries.py check SERIES_DIR          series checks, one line per error
  python3 kseries.py cat SERIES_DIR PATH [NNNN]  the file after patch NNNN (default: the last)
  python3 kseries.py manifest SERIES_DIR       the text of openbsd/pins/kernel-series.sha256 for this series
"""
import hashlib
import os
import re
import sys

HUNK_RE = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$')


class Hunk:
    def __init__(self, os_, ol, ns, nl, tail):
        self.old_start, self.old_len, self.new_start, self.new_len = os_, ol, ns, nl
        self.tail = tail
        self.lines = []  # (tag, text) tag in ' +-'

    def header(self):
        return '@@ -%d,%d +%d,%d @@%s' % (self.old_start, self.old_len,
                                          self.new_start, self.new_len, self.tail)


class Section:
    def __init__(self):
        self.head = []   # raw header lines (diff/index/---/+++)
        self.old = self.new = None
        self.hunks = []

    @property
    def path(self):
        p = self.new if self.new != '/dev/null' else self.old
        return p.split('/', 1)[1]

    @property
    def is_new(self):
        if self.old == '/dev/null':
            return True
        return len(self.hunks) == 1 and self.hunks[0].old_start == 0 and self.hunks[0].old_len == 0


class Patch:
    def __init__(self, path):
        self.file = path
        self.name = os.path.basename(path)
        self.header = []
        self.sections = []
        self.trailer = []
        self.errors = []
        self._parse()

    def _parse(self):
        with open(self.file, encoding='utf-8', errors='surrogateescape', newline='') as f:
            raw = f.read()
        if '\r' in raw:
            self.errors.append('CR in patch')
        lines = raw.split('\n')
        if lines and lines[-1] == '':
            lines.pop()
        else:
            self.errors.append('no trailing newline')
        i, n = 0, len(lines)
        sec = None

        def starts_section(k):
            l = lines[k]
            if l.startswith('diff ') or l.startswith('Index: '):
                return True
            if l.startswith('--- ') and k + 1 < n and lines[k + 1].startswith('+++ '):
                return True
            return False

        while i < n:
            l = lines[i]
            if sec is not None and sec.old is not None and sec.new is not None:
                m = HUNK_RE.match(l)
                if m:
                    h = Hunk(int(m.group(1)), int(m.group(2) or 1), int(m.group(3)),
                             int(m.group(4) or 1), m.group(5))
                    i += 1
                    o = nw = 0
                    while (o < h.old_len or nw < h.new_len) and i < n:
                        b = lines[i]
                        if b.startswith('\\'):
                            self.errors.append('%s: "no newline" marker unsupported' % sec.path)
                            i += 1
                            continue
                        tag, text = (b[0], b[1:]) if b else (' ', '')
                        if tag == ' ':
                            o += 1; nw += 1
                        elif tag == '-':
                            o += 1
                        elif tag == '+':
                            nw += 1
                        else:
                            self.errors.append('%s line %d: bad hunk line %r' % (self.name, i + 1, b[:40]))
                            break
                        h.lines.append((tag, text))
                        i += 1
                    if o != h.old_len or nw != h.new_len:
                        self.errors.append('%s: hunk %s counts wrong (old %d new %d)'
                                           % (sec.path, h.header(), o, nw))
                    sec.hunks.append(h)
                    continue
                if starts_section(i):
                    sec = None
                    continue
                # trailing material after the hunks of the last section
                self.trailer.append(l)
                i += 1
                continue
            if sec is None:
                if starts_section(i):
                    sec = Section()
                    self.sections.append(sec)
                    if self.trailer:
                        self.errors.append('text between sections')
                else:
                    self.header.append(l)
                    i += 1
                    continue
            sec.head.append(l)
            if l.startswith('--- '):
                sec.old = l[4:].split('\t')[0].strip()
            elif l.startswith('+++ '):
                sec.new = l[4:].split('\t')[0].strip()
            i += 1
        for s in self.sections:
            if s.old is None or s.new is None or not s.hunks:
                self.errors.append('section without hunks: %r' % s.head[:1])
            for a, b in zip(s.hunks, s.hunks[1:]):
                if b.old_start < a.old_start + a.old_len:
                    self.errors.append('%s: hunks overlap or out of order' % s.path)

    def render(self):
        out = list(self.header)
        for s in self.sections:
            out += s.head
            for h in s.hunks:
                out.append(h.header())
                out += [t + x for t, x in h.lines]
        out += self.trailer
        return '\n'.join(out) + '\n'


class Cell:
    __slots__ = ('text', 'base')

    def __init__(self, text=None, base=None):
        self.text, self.base = text, base


class SFile:
    """A sparse file: list of cells; base files extend lazily with unknown cells."""

    def __init__(self, path, new):
        self.path, self.new = path, new
        self.cells = []
        self.base_cells = []
        self.next_base = 1

    def _need(self, n):
        while len(self.cells) < n:
            if self.new:
                raise ValueError('past end of new file')
            c = Cell(None, self.next_base)
            self.cells.append(c)
            self.base_cells.append(c)
            self.next_base += 1

    def apply(self, h, strict=True):
        pos = h.old_start - 1 if h.old_len else h.old_start
        if h.old_start == 0:
            pos = 0
        old = [x for t, x in h.lines if t != '+']
        self._need(pos + len(old))
        for j, x in enumerate(old):
            c = self.cells[pos + j]
            if c.text is None:
                continue
            if c.text != x:
                raise ValueError('%s: hunk %s: line %d is %r, hunk expects %r'
                                 % (self.path, h.header(), pos + j + 1, c.text[:50], x[:50]))
        out = []
        j = pos
        for t, x in h.lines:
            if t == ' ':
                c = self.cells[j]; j += 1
                if c.text is None:
                    c.text = x
                out.append(c)
            elif t == '-':
                c = self.cells[j]; j += 1
                if c.text is None:
                    c.text = x
            else:
                out.append(Cell(x))
        if len(out) != h.new_len:
            raise ValueError('new_len')
        exp_new = h.new_start - 1 if h.new_len else h.new_start
        self.cells[pos:pos + len(old)] = out
        return exp_new

    def snapshot(self):
        return list(self.cells)


def load_series(d):
    names = sorted(f for f in os.listdir(d) if re.match(r'^00.*\.patch$', f))
    return [Patch(os.path.join(d, f)) for f in names]


def sparse_apply(patches, extent=None):
    """Return (files, stages, errors): stages[k] = {path: cells} after patch k (0 = base).

    A base file is as long as its last line any hunk refers to, at every stage:
    a first pass finds that extent, the second applies with the files that long."""
    if extent is None:
        f1, _, e1 = sparse_apply(patches, extent={})
        if e1:
            return f1, _, e1
        return sparse_apply(patches, extent={k: v.next_base - 1 for k, v in f1.items() if not v.new})
    files = {}
    errors = []
    snaps = [dict()]
    touched_order = []
    for p in patches:
        errors += ['%s: %s' % (p.name, e) for e in p.errors]
        for s in p.sections:
            path = s.path
            if path not in files:
                files[path] = SFile(path, s.is_new)
                touched_order.append(path)
                if not s.is_new and extent.get(path):
                    files[path]._need(extent[path])
            elif s.old == '/dev/null':
                errors.append('%s: %s created twice' % (p.name, path))
            f = files[path]
            delta = 0
            for h in s.hunks:
                try:
                    if h.new_start - h.old_start != delta and not (h.old_len == 0 or h.new_len == 0):
                        errors.append('%s: %s: hunk %s new-start is off (expected +%d)'
                                      % (p.name, path, h.header(), h.old_start + delta))
                    # apply at the position in the *current* file: old_start counts lines of
                    # the pre-patch file, earlier hunks of this section shifted it by delta
                    hh = Hunk(h.old_start + delta if h.old_start else 0, h.old_len,
                              h.new_start, h.new_len, h.tail)
                    hh.lines = h.lines
                    f.apply(hh)
                    delta += h.new_len - h.old_len
                except ValueError as e:
                    errors.append('%s: %s' % (p.name, e))
        snaps.append({k: v.snapshot() for k, v in files.items()})
    snaps[0] = {k: list(v.base_cells) for k, v in files.items() if not v.new}
    return files, snaps, errors


def source_of(series_dir, path, upto=None, patches=None):
    """The text of a file the series creates, after patch `upto` ('0016'; default: the last)."""
    patches = patches or load_series(series_dir)
    files, snaps, errors = sparse_apply(patches)
    if errors:
        raise ValueError('series does not apply: ' + '; '.join(errors[:3]))
    k = len(patches)
    if upto is not None:
        k = max(i + 1 for i, p in enumerate(patches) if p.name[:4] <= upto)
    cells = snaps[k].get(path)
    if cells is None:
        raise KeyError('%s is not in the series at that point' % path)
    if any(c.text is None for c in cells):
        raise ValueError('%s is a base file: only parts of it are known' % path)
    return ''.join(c.text + '\n' for c in cells)


def known_text(series_dir, path, patches=None):
    """The known lines of a file after the whole series, unknown base lines as empty lines."""
    patches = patches or load_series(series_dir)
    files, snaps, errors = sparse_apply(patches)
    if errors:
        raise ValueError('series does not apply: ' + '; '.join(errors[:3]))
    return ''.join((c.text if c.text is not None else '') + '\n' for c in snaps[-1][path])


def c_function(src, name):
    """The definition of function `name` (from its return type line to its closing brace)."""
    m = re.search(r'^(?:[A-Za-z_][^\n;{}()]*\n)?' + re.escape(name) + r'\([^;{]*\)\n\{\n', src, re.M)
    if m is None:
        raise KeyError('no function ' + name)
    end = src.index('\n}\n', m.end() - 1)
    return src[m.start():end + 3]


MANIFEST_HEAD = """\
# What openbsd/kernel/build-kern.sh applies to OpenBSD 8.0's sys.tar.gz, in this order, and nothing else:
# sha256 and file name, as sha256sum prints them.  First OpenBSD's errata with a kernel part, up to the
# level below (the signed files as fetched; the list of openbsd/kernel-patches/SERIES), then the patches
# of openbsd/kernel-patches and QVHCI_MAJOR.  The build stops if a file is missing, extra, renamed or
# changed.  Written by "python3 openbsd/kernel/tests/kseries.py manifest openbsd/kernel-patches": write
# it again after any change to the series, and add a new erratum here and to SERIES before building it.
"""


def manifest(series_dir):
    out = [MANIFEST_HEAD.rstrip('\n')]
    with open(os.path.join(series_dir, 'SERIES'), encoding='utf-8') as f:
        errata = re.findall(r'^\s+([0-9a-f]{64})\s+(\d{3}_\w+\.patch\.sig)$', f.read(), re.M)
    if not errata:
        raise ValueError('SERIES lists no errata')
    out.append('# errata-level: %s' % max(n[:3] for h, n in errata))
    out += ['%s  %s' % (h, n) for h, n in errata]
    names = sorted(f for f in os.listdir(series_dir) if re.match(r'^00.*\.patch$', f)) + ['QVHCI_MAJOR']
    for n in names:
        with open(os.path.join(series_dir, n), 'rb') as f:
            out.append('%s  %s' % (hashlib.sha256(f.read()).hexdigest(), n))
    return '\n'.join(out) + '\n'


def main(argv):
    if len(argv) >= 3 and argv[1] == 'manifest':
        sys.stdout.write(manifest(argv[2]))
        return 0
    if len(argv) >= 3 and argv[1] == 'check':
        patches = load_series(argv[2])
        files, snaps, errors = sparse_apply(patches)
        for e in errors:
            print('ERROR', e)
        print('%d patches, %d files, %d errors' % (len(patches), len(files), len(errors)))
        return 1 if errors else 0
    if len(argv) >= 4 and argv[1] == 'cat':
        sys.stdout.write(source_of(argv[2], argv[3], argv[4] if len(argv) > 4 else None))
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
