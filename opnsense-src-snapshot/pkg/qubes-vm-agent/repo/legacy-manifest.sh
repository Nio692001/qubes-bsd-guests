#!/bin/sh
# legacy-manifest.sh PKG: rewrite PKG (made by pkg 2.9.x) so that an older pkg reads it (2026-12-11;
# pkg 2.3.1 testing). OPNsense 26.7 ships pkg 2.3.1: it does not know the per-file
# object keys "sum" and "mtime" of pkg 2.9's +MANIFEST ("(manifest) Skipping unknown key ... sum / mtime" for every
# file), so its files carry no checksum and pkg 2.3.1 segfaults (SEGV_MAPERR) right after extracting them. Here the
# files map gets the plain form every pkg version reads ("/path": "<sum>"; owner and mode stay in the archive
# entries, as pkg wrote them), directories the plain form ("/dir": "y"); then the archive is written again in the
# same member order (+COMPACT_MANIFEST, +MANIFEST, the files) with zstd. Last line: LEGACY OK <pkg> <sha256>.
set -u
P=$(realpath ${1:?usage: legacy-manifest.sh PKG}); die() { echo "LEGACY FAIL: $*"; exit 1; }
X=$(mktemp -d /tmp/legacy.XXXXXX) || die mktemp; trap 'rm -rf $X' EXIT
mkdir $X/r && tar -xpf $P -C $X/r || die extract
tar -tf $P > $X/list || die list
python3 - $X/r/+MANIFEST <<'PY' || die "rewrite +MANIFEST"
import json, sys
p = sys.argv[1]; m = json.load(open(p))
files = m.get('files', {})
for k, v in list(files.items()):
    if isinstance(v, dict):
        if 'sum' not in v: sys.exit('no sum for ' + k)
        files[k] = v['sum']
dirs = m.get('directories', {})
for k, v in list(dirs.items()):
    if isinstance(v, dict): dirs[k] = 'y'
json.dump(m, open(p, 'w'), separators=(',', ':'))
print('files %d (plain), directories %d (plain)' % (len(files), len(dirs)))
PY
head -2 $X/list | tr '\n' ' ' | grep -q '^+COMPACT_MANIFEST +MANIFEST ' || die "unexpected member order: $(head -2 $X/list | tr '\n' ' ')"
# every member in the original order, relative to $X/r (-T before any operand; -n: a directory member alone;
# -P with -s: the names absolute again, as pkg wrote them)
sed 's|^/|./|' $X/list > $X/rel
( cd $X/r && tar -c -n -P --format pax -s ',^\./,/,' -f - -T $X/rel ) | zstd -q -19 > $X/new.pkg || die repack
tar -tf $X/new.pkg > $X/list2; cmp -s $X/list $X/list2 || die "member list differs"
cp $X/new.pkg $P || die copy
echo "LEGACY OK $P $(sha256 -q $P)"
