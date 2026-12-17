#!/bin/sh
# FreeBSD amd64. OPNSRC may name a local checkout (never modified).
# WORK/out is KDIR for pkg/build-kernel-pkg.sh. Use a fresh work directory.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
die() { echo "OPNK-SRC FAIL: $*" >&2; exit 1; }
. "$H/../source-lib.sh"
url=https://github.com/opnsense/src
tag=26.7.11
rev=650e2eeef1259d7f464e71df1cf5bbf10e31f71a
series=$(cd "${KSERIES_DIR:-$H/series}" && pwd)
pins=$H/../../pins/opnsense.sha256
mode=${1:-build}
case "$mode:$#" in build:0|--dry-run:1|--fetch-only:1) ;; *) die "usage: $0 [--dry-run|--fetch-only]" ;; esac
echo "$url tag $tag $rev"
check_series "$series" "$pins"
echo 'config: SMP (%%DEBUG%% removed)'
echo 'modules: built (NO_MODULES not set)'
echo 'install kernel and modules under root/boot/kernel.pvh, rebuild linker.hints with kldxref'
if [ "$mode" = --dry-run ]; then echo "OPNK-SRC DRY-RUN OK"; exit 0; fi

WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/opnk.XXXXXX")}
mkdir -p "$WORK"
W=$(cd "$WORK" && pwd)
echo "WORK=$W"
S=$W/src
if [ -n "${OPNSRC:-}" ]; then
	[ "$(git -C "$OPNSRC" rev-parse HEAD)" = "$rev" ] || die "OPNSRC is not the pinned commit $rev"
	git clone --no-local --no-checkout "$OPNSRC" "$S"
	git -C "$S" checkout --detach "$rev"
else
	git clone --depth 1 --branch "$tag" "$url" "$S"
fi
[ "$(git -C "$S" rev-parse HEAD)" = "$rev" ] || die "checkout is not the pinned commit $rev"
grep -q 'BRANCH="RELEASE-p8"' "$S/sys/conf/newvers.sh" || die "expected RELEASE-p8"
apply_series "$S" "$series" "$pins"
if [ "$mode" = --fetch-only ]; then echo "OPNK-SRC FETCH OK $S"; exit 0; fi

unset NO_MODULES MODULES_OVERRIDE
O=$W/out
mkdir "$O"
mkdir -p "$O/root/boot"
cd "$S/sys/amd64/conf"
sed 's/^%%DEBUG%%//' "$H/SMP" > SMP
config SMP
cd ../compile/SMP
set -- SRCTOP="$S" MAKESYSPATH="$S/share/mk" WITHOUT_KERNEL_SYMBOLS=yes
make -j"${JOBS:-8}" "$@"
strings kernel | grep -q hotplug_wait || die "missing hotplug_wait"
strings kernel | grep -q '^FreeBSD 15.1-RELEASE-p8 ' || die "unexpected kernel version"
cp kernel "$O/kernel-opn267-pvh"
gzip -9 -k "$O/kernel-opn267-pvh"
make install "$@" DESTDIR="$O/root" KODIR=/boot/kernel.pvh NO_ROOT=yes
D=$O/root/boot/kernel.pvh
cmp kernel "$D/kernel" || die "installed kernel differs"
for m in pf pflog pfsync carp if_enc; do [ -s "$D/$m.ko" ] || die "missing $m.ko"; done
find "$D" -name '*.debug' -delete
rm -f "$D/linker.hints" "$O/root/METALOG"
kldxref "$D"
[ -s "$D/linker.hints" ] || die "missing linker.hints"
set -- "$D"/*.ko
hash=$(digest kernel)
{
	echo "opnsense/src $tag $rev + Qubes Xen series, SMP with modules"
	echo "kernel $hash"
	echo "modules $#"
	cat "$pins"
} > "$O/BUILD.txt"
echo "OPNK-SRC OK $O kernel $hash modules=$#"
