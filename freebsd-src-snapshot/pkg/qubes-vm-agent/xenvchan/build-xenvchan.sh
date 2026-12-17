#!/bin/sh
# build-xenvchan.sh XEN_TGZ OUTDIR: libxenvchan.so.4.21 for FreeBSD 15 with the close-unmap fix (0002, as the images run
# required on FreeBSD/OPNsense) and the calloc fix (0001) (2026-12-11).
# Xen 4.21.0's tools/libs/vchan (init.c, io.c) + 0001-vchan-calloc-server-init.patch (fix:
# libxenvchan_server_init() allocates its control struct with calloc, so a refused grant
# allocation takes the error path with xs_path NULL instead of freeing a garbage pointer).
# Built against system xen-tools 4.21 (libxengnttab, libxenevtchn, libxenstore), as the agents'
# libxenvchan is: same SONAME, same NEEDED, same exported symbols (checked). Also builds the
# unpatched control the same way. XEN_TGZ: the signature-checked xen-4.21.0.tar.gz (sha256 6b929679...).
# Last line: XENVCHAN OK <patched sha256> or XENVCHAN FAIL.
set -u
T=${1:?xen tgz}; O=${2:?outdir}; H=$(cd "$(dirname "$0")" && pwd)
die() { echo "XENVCHAN FAIL: $*"; exit 1; }
[ "$(sha256 -q $T)" = 6b92967972576c87e210e4a3b9d6f3cf0080739971efcf3c114fe07a2681fe92 ] || die "xen tarball hash"
W=$(mktemp -d "${TMPDIR:-/tmp}/xv.XXXXXX") || die mktemp; trap 'rm -rf "$W"' EXIT
tar xzf $T -C $W xen-4.21.0/tools/include xen-4.21.0/tools/libs/vchan || die untar
X=$W/xen-4.21.0/tools; mkdir -p $W/inc/xen && cp -R $X/include/xen-sys/FreeBSD $W/inc/xen/sys || die headers
# FreeBSD has no gntalloc.h (gntalloc is part of its gntdev.h); init.c only includes it: an empty stub, as the
# earlier Xen build had (/opt/qubes/stub/xen/sys/gntalloc.h, empty)
: > $W/inc/xen/sys/gntalloc.h
mkdir -p $O
for v in control patched; do
	S=$W/$v; cp -R $X/libs/vchan $S
	if [ $v = patched ]; then
		# 0002 first: unmap through the grant API on close, as FreeBSD requires;
		# then 0001: calloc in server_init/client_init.
		patch -s -p4 -d $S < $H/0002-vchan-close-unmap.patch || die "patch 0002"
		patch -s -p4 -d $S < $H/0001-vchan-calloc-server-init.patch || die "patch 0001"
	fi
	for c in init io; do
		cc -O2 -fPIC -Wall -Werror -Wno-unused-function -D__XEN_TOOLS__ -I$W/inc -I$X/include -I/usr/local/include -c $S/$c.c -o $S/$c.o || die "cc $v $c"
	done
	cc -shared -Wl,-soname,libxenvchan.so.4.21 -o $O/libxenvchan.so.4.21.$v $S/init.o $S/io.o -L/usr/local/lib -lxengnttab -lxenevtchn -lxenstore || die "link $v"
	strip $O/libxenvchan.so.4.21.$v
done
nm -D $O/libxenvchan.so.4.21.patched | grep -q ' U calloc' && ! nm -D $O/libxenvchan.so.4.21.control | grep -q ' U calloc' || die "calloc check"
CALLOC_RELOCS=$(objdump -dr $W/patched/init.o | grep -cE 'R_X86_64_(PLT32|PC32)[[:space:]]+calloc([+-]|$)' || true)
MALLOC_RELOCS=$(objdump -dr $W/patched/init.o | grep -cE 'R_X86_64_(PLT32|PC32)[[:space:]]+malloc([+-]|$)' || true)
[ "$CALLOC_RELOCS" -ge 2 ] || die "expected >= 2 calloc relocations in patched init.o ($CALLOC_RELOCS)"
[ "$MALLOC_RELOCS" -eq 0 ] || die "unexpected malloc relocation in patched init.o ($MALLOC_RELOCS)"
# close-unmap: libxenvchan_close unmaps non-NULL buffers through the grant API only in the patched source
grep -q 'ctrl->read.buffer && ctrl->read.order >= PAGE_SHIFT' $W/patched/io.c || die "close-unmap null-buffer guard missing"
grep -q 'xengnttab_unmap(ctrl->gnttab, ctrl->read.buffer' $W/patched/io.c && ! grep -q 'xengnttab_unmap(ctrl->gnttab, ctrl->read.buffer' $W/control/io.c || die "close-unmap check"
cp $O/libxenvchan.so.4.21.patched $O/libxenvchan.so.4.21
echo "XENVCHAN OK $(sha256 -q $O/libxenvchan.so.4.21)"
