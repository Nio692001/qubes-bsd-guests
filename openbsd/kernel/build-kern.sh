#!/bin/ksh
# build-kern.sh LEVEL ERRATA_DIR SERIES OUT [ERRATA_PUB]: our Xen kernel (bsd.xen) rebuilt with OpenBSD's errata up to
# LEVEL, packaged as qubes-vm-kernel-xen-8.0.<LEVEL> (LAB, 2026-12-11; the builder side of the kernel update path).
# Runs in the OpenBSD build machine as root; one kernel build (about 9 minutes, make -j8). Work tree /build/kx/<LEVEL>.
# REUSE=1: package the kernel already built in that tree (after a packaging fix), no rebuild.
#   source      /build/sets/src/sys.tar.gz, checked against SHA256.sig with /etc/signify/openbsd-80-base.pub (as kbuild5)
#   ERRATA_DIR  NNN_name.patch.sig files as OpenBSD publishes them (signify-embedded, ERRATA_PUB default
#               /etc/signify/openbsd-80-base.pub); every one with NNN <= LEVEL is verified, and its sys/ part applied
#               (patch -p0 from the source root, as "cd /usr/src; signify -Vep ... | patch -p0"); errata without a sys/
#               part are recorded but change nothing here (syspatch installs those in the template)
#   SERIES      our series (series/openbsd-src: 00*.patch, git format, patch -p1), applied after the errata
#   OUT         bsd.xen, ERRATA (every erratum name <= LEVEL, one per line: what qubes-kernel-errata checks the mark
#               against), BUILD.txt, qubes-vm-kernel-xen-8.0.<LEVEL>.tgz (unsigned: repo/mkrepo.sh signs it)
# The package puts the kernel in /usr/local/share/qubes/kernel and, at install or update, copies it over /bsd.xen
# (the old one kept as /bsd.xen.prev): used from the qube's next start. Deleting the package leaves /bsd.xen alone.
# Last line: BUILD-KERN OK <pkg> <sha256> or BUILD-KERN FAIL <why>.
set -u
L=${1:?usage: build-kern.sh LEVEL ERRATA_DIR SERIES OUT [ERRATA_PUB]}; E=${2:?errata dir}; SE=${3:?series}; OUT=${4:?out}
PUB=${5:-/etc/signify/openbsd-80-base.pub}
die() { echo "BUILD-KERN FAIL $*"; exit 1; }
case $L in [0-9][0-9][0-9]) ;; *) die "LEVEL must be three digits (e.g. 035)" ;; esac
W=/build/kx/$L${KREV:+.$KREV}; LOG=$W/build.log; mkdir -p $W $OUT || die mkdir
echo "Development packaging thread (Claude), 2026-12-11: bsd.xen rebuild for errata level $L. Removable." > $W/OWNER.txt
(cd /build/sets/src && signify -C -p /etc/signify/openbsd-80-base.pub -x SHA256.sig sys.tar.gz >/dev/null) || die "sys.tar.gz signature"
k=$W/src/sys/arch/amd64/compile/GENERIC.MP/obj/bsd
# REPACK=1: package again from OUT (bsd.xen, ERRATA, LEVEL, BUILD.txt of an earlier build; the work tree may be gone),
# e.g. after a packaging change; the kernel itself is not touched
if [ "${REPACK:-0}" = 1 ]; then
	for f in bsd.xen ERRATA LEVEL BUILD.txt; do [ -f $OUT/$f ] || die "REPACK: no $OUT/$f"; done
	echo "REPACK: $(sed -n 1p $OUT/BUILD.txt | cut -c1-80)"
elif [ "${REUSE:-0}" = 1 ] && [ -f $W/built.ok ] && [ -f $k ]; then
	echo "REUSE: kernel of $(cat $W/built.ok)"
else
rm -rf $W/src $W/obj $W/e $W/built.ok; mkdir -p $W/src $W/obj $W/e && chown build:wobj $W/obj && chmod 770 $W/obj
tar -xzf /build/sets/src/sys.tar.gz -C $W/src || die untar
: > $W/ERRATA; nk=0
for s in $(ls $E/[0-9][0-9][0-9]_*.patch.sig 2>/dev/null | sort); do
	n=$(basename $s .patch.sig); [ ${n%%_*} -le $L ] || continue
	signify -Vep $PUB -x $s -m $W/e/$n.patch >/dev/null 2>&1 || die "errata $n: signature"
	echo $n >> $W/ERRATA
	# the sys/ part: sections from an "Index: sys/..." line to the next "Index:" line
	awk '/^Index: /{keep = ($2 ~ /^sys\//)} keep' $W/e/$n.patch > $W/e/$n.sys
	[ -s $W/e/$n.sys ] || continue
	patch -s -p0 -d $W/src < $W/e/$n.sys || die "errata $n: patch"
	nk=$((nk + 1)); echo "kernel erratum $n"
done
[ -s $W/ERRATA ] || die "no errata <= $L in $E"
ns=0; for p in $(ls $SE/00*.patch | sort); do patch -s -p1 -d $W/src < $p || die "series $(basename $p)"; ns=$((ns + 1)); done
find $W/src -name '*.rej' | grep -q . && die "rejects"
echo "errata: $(wc -l < $W/ERRATA | tr -d ' ') (kernel: $nk), series patches: $ns; building"
{ export BSDOBJDIR=$W/obj BSDSRCDIR=$W/src
  cd $W/src/sys/arch/amd64/conf && config GENERIC.MP && cd ../compile/GENERIC.MP && make obj && make -j8; echo "make-exit=$?"; } > $LOG 2>&1
grep -q '^make-exit=0$' $LOG || die "make (log $LOG)"
[ -f $k ] || die no-kernel
echo "$(date -u +%FT%TZ) errata $(wc -l < $W/ERRATA | tr -d ' ') kernel $nk series $ns" > $W/built.ok
fi
if [ "${REPACK:-0}" != 1 ]; then
nk=$(ls $W/e/*.sys 2>/dev/null | while read f; do [ -s $f ] && echo; done | wc -l | tr -d ' '); ns=$(ls $SE/00*.patch | wc -l | tr -d ' ')
cp $k $OUT/bsd.xen && cp $W/ERRATA $OUT/ERRATA && echo $L > $OUT/LEVEL || die copy
# KREV=n: a rebuild at the same errata level (a series change): 8.0.<L>.<n> sorts above 8.0.<L>, so pkg_add -u takes it;
# LEVEL stays <L> (what qubes-kernel-errata compares)
V=8.0.$((10#$L))${KREV:+.$KREV}; NAME=qubes-vm-kernel-xen-$V
{ echo "$NAME: GENERIC.MP from /build/sets/src/sys.tar.gz (signed 8.0), errata <= $L ($(wc -l < $W/ERRATA | tr -d ' '), kernel $nk) from $E, series $SE ($ns patches)"
  echo "bsd.xen $(sha256 -q $OUT/bsd.xen)"; echo "built $(date -u +%FT%TZ)"; } > $OUT/BUILD.txt
fi
V=8.0.$((10#$L))${KREV:+.$KREV}; NAME=qubes-vm-kernel-xen-$V
S=$(mktemp -d /tmp/kx-stage.XXXXXX); trap 'rm -rf $S' EXIT
mkdir -p $S/usr/local/share/qubes/kernel && cp $OUT/bsd.xen $OUT/ERRATA $OUT/LEVEL $OUT/BUILD.txt $S/usr/local/share/qubes/kernel/
# 8.0.35.2: a series with qvhci(4) records its char major (mk-qvhci-patch.sh): shipped as QVHCI_MAJOR, and /dev/qvhci made
# from it at install (qubes.USBAttach does the same when it is missing)
qm=; [ -f $SE/QVHCI_MAJOR ] && { qm=$(cat $SE/QVHCI_MAJOR); cp $SE/QVHCI_MAJOR $OUT/QVHCI_MAJOR && cp $OUT/QVHCI_MAJOR $S/usr/local/share/qubes/kernel/; }
cat > $S/PLIST <<EOP
@comment $NAME (LAB): the Qubes Xen kernel for OpenBSD qubes, errata <= $L
@owner root
@group wheel
@mode 644
share/qubes/kernel/BUILD.txt
share/qubes/kernel/ERRATA
share/qubes/kernel/LEVEL
share/qubes/kernel/bsd.xen
@mode
@exec cmp -s /usr/local/share/qubes/kernel/bsd.xen /bsd.xen || { [ -f /bsd.xen ] && cp -p /bsd.xen /bsd.xen.prev; cp /usr/local/share/qubes/kernel/bsd.xen /bsd.xen.new && chmod 644 /bsd.xen.new && mv /bsd.xen.new /bsd.xen && echo "qubes-vm-kernel-xen: /bsd.xen replaced (errata to $L; the old one is /bsd.xen.prev): takes effect after the qube restarts"; }
@unexec-delete echo "qubes-vm-kernel-xen: /bsd.xen left in place"
EOP
if [ -n "$qm" ]; then
	printf '@mode 644\nshare/qubes/kernel/QVHCI_MAJOR\n@mode\n@exec rm -f /dev/qvhci; mknod -m 600 /dev/qvhci c %s 0 || echo "qubes-vm-kernel-xen: /dev/qvhci not made here (qubes.USBAttach makes it at the first attach)"; true\n' $qm >> $S/PLIST
fi
echo "The Xen kernel (bsd.xen) of OpenBSD Qubes qubes: OpenBSD 8.0 GENERIC.MP with the errata up to $L and the lab Xen series. Lab build; not an OpenBSD package." > $S/DESCR
pkg_create -D COMMENT="Qubes Xen kernel for OpenBSD qubes, errata $L (lab)" -D FULLPKGPATH=sysutils/qubes-vm-kernel-xen \
    -D HOMEPAGE=https://www.qubes-os.org/ -D MAINTAINER="qubes-bsd-redox-guests <noreply@example.org>" -D FTP=no -D CDROM=no \
    -A amd64 -d $S/DESCR -f $S/PLIST -B $S -p /usr/local $OUT/$NAME.tgz > $S/create.log 2>&1 || { cat $S/create.log; die pkg_create; }
echo "BUILD-KERN OK $OUT/$NAME.tgz $(sha256 -q $OUT/$NAME.tgz)"
