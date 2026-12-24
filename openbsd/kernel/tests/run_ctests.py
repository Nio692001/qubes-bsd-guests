#!/usr/bin/env python3
# SPDX-License-Identifier: ISC
"""run_ctests.py: build and run the host tests of the kernel series' own code.

Each test includes a driver source written out of the patch series (kseries.py)
and gets kmock/kmock.h in place of every kernel header that source includes.
Needs a C compiler (cc, or CC=...); without one it says so and skips.

  python3 run_ctests.py [--root REPO] [--series DIR] [--only NAME] [--keep DIR] [--require-cc]

--root names the tree whose series is tested (default: the tree this file is
in).  The tests themselves are always the ones beside this file, so an older
tree can be given to see what they find there.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import kseries  # noqa: E402

# test name, test source, and the driver file the series creates; None: test_<name>_gen.py cuts what the test needs
TESTS = [
    ('xnb', 'test_xnb.c', 'sys/dev/pv/if_xnb.c'),
    ('xendev', 'test_xendev.c', 'sys/dev/pv/xendev.c'),
    ('qvhci', 'test_qvhci.c', None),
    ('xbf-discard', 'test_xbf_discard.c', None),
    ('xengnt', 'test_xengnt.c', None),
]


def find_cc(want):
    for c in [want, os.environ.get('CC'), 'cc', 'clang', 'gcc']:
        if c and shutil.which(c):
            return c
    return None


def compile_run(cc, args, exe, log):
    # sanitizers when the compiler has them; a plain build otherwise
    for san in (['-fsanitize=address,undefined', '-fno-sanitize-recover=undefined'], []):
        r = subprocess.run([cc, '-std=gnu11', '-g', '-O1', '-Wall', '-Wno-unused-function',
                            '-Wno-unused-variable', '-Wno-unused-but-set-variable',
                            '-Wno-address-of-packed-member'] + san + args + ['-o', exe],
                           capture_output=True, text=True)
        if r.returncode == 0:
            break
    if r.returncode != 0:
        log.append(r.stderr[-6000:])
        return None
    env = dict(os.environ, ASAN_OPTIONS='detect_leaks=0:abort_on_error=0', UBSAN_OPTIONS='print_stacktrace=1')
    r = subprocess.run([exe], capture_output=True, text=True, env=env)
    log.append(r.stdout + r.stderr[-4000:])
    return r.returncode


def write_shadow(shadow, src):
    """Every header the driver includes resolves to kmock.h."""
    for inc in re.findall(r'^#include\s+[<"]([^>"]+)[>"]', src, re.M):
        p = os.path.join(shadow, inc)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, 'w') as f:
            f.write('#include "kmock.h"\n')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', default=os.path.normpath(os.path.join(HERE, '..', '..', '..')))
    ap.add_argument('--series')
    ap.add_argument('--only')
    ap.add_argument('--keep')
    ap.add_argument('--cc')
    ap.add_argument('--require-cc', action='store_true')
    a = ap.parse_args()
    series = a.series or os.path.join(a.root, 'openbsd', 'kernel-patches')
    cc = find_cc(a.cc)
    if cc is None:
        print('SKIP: no C compiler here (cc, clang, gcc); the host tests were not run')
        return 1 if a.require_cc else 0
    work = a.keep or tempfile.mkdtemp(prefix='ktests-')
    os.makedirs(work, exist_ok=True)
    patches = kseries.load_series(series)
    failed = []
    ran = 0
    for name, test, path in TESTS:
        if a.only and a.only != name:
            continue
        tsrc = os.path.join(HERE, test)
        if not os.path.exists(tsrc):
            continue
        d = os.path.join(work, name)
        shadow = os.path.join(d, 'shadow')
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(shadow)
        args = ['-I', shadow, '-I', os.path.join(HERE, 'kmock'), '-I', HERE, '-I', d]
        log = []
        try:
            if path is not None:
                src = kseries.source_of(series, path, patches=patches)
                drv = os.path.join(d, os.path.basename(path))
                with open(drv, 'w') as f:
                    f.write(src)
                write_shadow(shadow, src)
                args += ['-DKSRC="%s"' % os.path.basename(path)]
            else:
                # the test names what it needs from files of which only parts are known
                gen = subprocess.run([sys.executable, os.path.join(HERE, test.replace('.c', '_gen.py')),
                                      series, d], capture_output=True, text=True)
                if gen.returncode != 0:
                    raise RuntimeError(gen.stdout + gen.stderr)
            rc = compile_run(cc, args + [tsrc], os.path.join(d, 'test'), log)
        except Exception as e:  # the series itself does not give the code
            log.append('cannot prepare the code under test: %s' % e)
            rc = None
        ran += 1
        print('=== %s: %s' % (name, 'PASS' if rc == 0 else ('FAIL' if rc is not None else 'DOES NOT BUILD')))
        print('\n'.join(log).rstrip())
        if rc != 0:
            failed.append(name)
    if not a.keep:
        shutil.rmtree(work, ignore_errors=True)
    print('host tests: %d run, %d failed%s' % (ran, len(failed), (': ' + ' '.join(failed)) if failed else ''))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
