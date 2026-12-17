#!/bin/sh
# FreeBSD amd64. WORK must be fresh. Its out/ is build-kern-pkg.sh's input.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
die() { echo "FBSK-SRC FAIL: $*" >&2; exit 1; }
. "$H/../source-lib.sh"
SRC_TXZ_URL=https://download.freebsd.org/releases/amd64/15.1-RELEASE/src.txz
pin=cf5762da53fd52e1eaf0f9ceee9bf58cbe314c821031d0d9ffa76823185a89e1
pins=$H/../../pins/freebsd.sha256
series=$(cd "${KSERIES_DIR:-$H/../../series/freebsd-src}" && pwd)
mode=${1:-build}
case "$mode:$#" in build:0|--dry-run:1|--fetch-only:1) ;; *) die "usage: $0 [--dry-run|--fetch-only]" ;; esac
FULL_MODULES=${FULL_MODULES:-0}
echo "$SRC_TXZ_URL sha256 $pin"
check_series "$series" "$pins"
echo "config: GENERIC"
case "$FULL_MODULES" in
0) echo "kernel only: NO_MODULES=yes (use FULL_MODULES=1 for standalone installs)" ;;
1) echo "FULL_MODULES=1 modules: built, install under root/boot/kernel.qubes and run kldxref" ;;
*) die "FULL_MODULES must be 0 or 1" ;;
esac
if [ "$mode" = --dry-run ]; then echo "FBSK-SRC DRY-RUN OK"; exit 0; fi

WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/fbsk.XXXXXX")}
mkdir -p "$WORK"
W=$(cd "$WORK" && pwd)
echo "WORK=$W"
S=$W/src
O=$W/out
dl=0
if [ -z "${SRC_TXZ:-}" ]; then
	SRC_TXZ=$(mktemp "$W/src.txz.XXXXXX")
	dl=1
	fetch -o "$SRC_TXZ" "$SRC_TXZ_URL"
fi
if [ "$(digest "$SRC_TXZ")" != "$pin" ]; then
	[ "$dl" = 0 ] || rm -f "$SRC_TXZ"
	die "src.txz must have SHA-256 $pin"
fi
mkdir "$S"
# Module builds can reference contributed sources outside sys.
tree=usr/src/sys
if [ "$FULL_MODULES" = 1 ]; then tree=usr/src; fi
tar -xf "$SRC_TXZ" -C "$S" --strip-components 2 "$tree"
grep -q '^REVISION="15\.1"$' "$S/sys/conf/newvers.sh" &&
	grep -q '^BRANCH="RELEASE"$' "$S/sys/conf/newvers.sh" || die "expected 15.1-RELEASE"
while read -r hash name; do
	[ "$(digest "$series/$name")" = "$hash" ] || die "changed or missing $name"
	patch -s -p1 -d "$S" -F 0 -f < "$series/$name" || die "apply $name"
done < "$pins"
find "$S/sys" -name '*.orig' -delete
if [ "$mode" = --fetch-only ]; then echo "FBSK-SRC FETCH OK $S"; exit 0; fi

unset NO_MODULES MODULES_OVERRIDE
mkdir "$W/kobj" "$O"
cd "$S/sys/amd64/conf"
config -s "$S/sys" -d "$W/kobj" GENERIC
cd "$W/kobj"
set -- SRCTOP="$S" WITHOUT_KERNEL_SYMBOLS=yes
if [ "$FULL_MODULES" = 0 ]; then set -- "$@" NO_MODULES=yes; fi
make -j"${JOBS:-8}" "$@"
for feature in hotplug_wait xbd_enable_discard; do
	strings kernel | grep -q "$feature" || die "missing $feature"
done
if [ "$FULL_MODULES" = 1 ]; then
	mkdir -p "$O/root/boot"
	make install "$@" DESTDIR="$O/root" KODIR=/boot/kernel.qubes NO_ROOT=yes
	D=$O/root/boot/kernel.qubes
	cmp kernel "$D/kernel" || die "installed kernel differs"
	[ -s "$D/pf.ko" ] || die "missing pf.ko"
	find "$D" -name '*.debug' -delete
	rm -f "$D/linker.hints" "$O/root/METALOG"
	kldxref "$D"
	[ -s "$D/linker.hints" ] || die "missing linker.hints"
fi
install -m 555 kernel "$O/kernel"
cp "$pins" "$O/SERIES"
hash=$(digest "$O/kernel")
{
	echo "FreeBSD 15.1-RELEASE GENERIC FULL_MODULES=$FULL_MODULES"
	echo "src.txz $pin"
	echo "kernel $hash"
	cat "$pins"
} > "$O/BUILD.txt"
echo "FBSK-SRC OK $O kernel $hash"
