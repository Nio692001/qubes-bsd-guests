#!/bin/sh
# legacy-manifest.sh PKG: rewrite PKG (made by pkg 2.9.x) so that an older pkg reads it (2026-12-11;
# pkg 2.3.1 testing). OPNsense 26.7 ships pkg 2.3.1: it does not know the per-file
# object keys "sum" and "mtime" of pkg 2.9's +MANIFEST ("(manifest) Skipping unknown key ... sum / mtime" for every
# file), so its files carry no checksum and pkg 2.3.1 segfaults (SEGV_MAPERR) right after extracting them. Here the
# files map gets the plain form every pkg version reads ("/path": "<sum>"; owner and mode stay in the archive
# entries, as pkg wrote them), directories the plain form ("/dir": "y"); then the archive is written again in the
# same member order (+COMPACT_MANIFEST, +MANIFEST, the files) with zstd. Last line: LEGACY OK <pkg> <sha256>.
set -u
die() { echo "LEGACY FAIL: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "must run as root"
[ -f "${1:?usage: legacy-manifest.sh PKG}" ] && [ ! -L "$1" ] || die "invalid package"
P=$(realpath "$1") || die realpath
X=$(mktemp -d "$P.work.XXXXXXXX") || die mktemp
trap 'rm -rf "$X"' EXIT
trap 'exit 1' INT TERM HUP
mkdir "$X/r" && tar -xpf "$P" -C "$X/r" || die extract
tar -tf "$P" > "$X/list" || die list
[ -f "$X/r/+MANIFEST" ] && [ ! -L "$X/r/+MANIFEST" ] || die "manifest"
PYTHONDONTWRITEBYTECODE=1 python3 -B - "$X/r/+MANIFEST" <<'PY' || die "rewrite +MANIFEST"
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
awk 'NR==1 && $0!="+COMPACT_MANIFEST" {exit 1} NR==2 && $0!="+MANIFEST" {exit 1}
     END {if (NR<2) exit 1}' "$X/list" || die "unexpected member order"
sed 's|^/|./|' "$X/list" > "$X/rel" || die list
(cd "$X/r" && tar -c -n -P --uid 0 --gid 0 --format pax -s ',^\./,/,' -f "$X/new.tar" -T "$X/rel") || die repack
zstd -q -19 -c "$X/new.tar" > "$X/new.pkg" || die compress
tar -tf "$X/new.pkg" > "$X/list2" && cmp -s "$X/list" "$X/list2" || die "member list differs"
digest=$(sha256 -q "$X/new.pkg") || die digest
mv -f "$X/new.pkg" "$P" || die publish
echo "LEGACY OK $P $digest"
