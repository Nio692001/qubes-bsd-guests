#!/bin/ksh
# mk-qvhci-patch.sh LEVEL ERRATA_DIR SERIES_IN SERIES_OUT [ERRATA_PUB] (LAB, 2026-12-12): SERIES_OUT = SERIES_IN + one patch
# NNNN-qvhci-usb-host-controller.patch (qvhci(4): qvhci.c, qvhcivar.h, conf/files, GENERIC, init_main.c, amd64 conf.c's
# cdevsw LAST slot), made by applying the errata <= LEVEL and SERIES_IN to the signed sys.tar.gz (as build-kern.sh does),
# then qvhci-diff.sh, then diff. Writes SERIES_OUT/QVHCI_MAJOR (the slot's index). Work tree /build/kx/qvhci-mk (removed).
set -u
L=${1:?level}; E=${2:?errata}; SI=${3:?series in}; SO=${4:?series out}; PUB=${5:-/etc/signify/openbsd-80-base.pub}
H=$(cd $(dirname $0) && pwd); W=/build/kx/qvhci-mk
die() { echo "MK-QVHCI FAIL $*"; exit 1; }
[ ! -e $SO ] || die "$SO exists"
rm -rf $W; mkdir -p $W/a $W/e || die mkdir
(cd /build/sets/src && signify -C -p /etc/signify/openbsd-80-base.pub -x SHA256.sig sys.tar.gz >/dev/null) || die "sys.tar.gz signature"
tar -xzf /build/sets/src/sys.tar.gz -C $W/a || die untar
for s in $(ls $E/[0-9][0-9][0-9]_*.patch.sig | sort); do
	n=$(basename $s .patch.sig); [ ${n%%_*} -le $L ] || continue
	signify -Vep $PUB -x $s -m $W/e/$n.patch >/dev/null 2>&1 || die "errata $n"
	awk '/^Index: /{keep = ($2 ~ /^sys\//)} keep' $W/e/$n.patch > $W/e/$n.sys
	[ -s $W/e/$n.sys ] && { patch -s -p0 -d $W/a < $W/e/$n.sys || die "errata $n patch"; }
done
for p in $(ls $SI/00*.patch | sort); do patch -s -p1 -d $W/a < $p || die "series $(basename $p)"; done
find $W/a -name '*.orig' -delete
cp -Rp $W/a $W/b && ksh $H/qvhci-diff.sh $W/b > $W/diff.log 2>&1 || { cat $W/diff.log; die qvhci-diff; }
grep -q 'cdev_qvhci_init' $W/b/sys/arch/amd64/amd64/conf.c || die "cdevsw entry not added"
# the major: one more than the index in the comment of the entry before it ("/* 103: ... */"); conf.c numbers every
# slot that way. (Counting the cdev_ lines gave one too many: a line in the table is not an entry of its own.)
prev=$(awk '/^struct cdevsw\tcdevsw\[\] =/{f=1; next} f && /cdev_qvhci_init/{print l; exit} f && /^\tcdev_/{l=$0}' $W/b/sys/arch/amd64/amd64/conf.c)
pi=$(echo "$prev" | sed -n 's#.*/\* *\([0-9][0-9]*\):.*#\1#p')
[ -n "$pi" ] || die "no index in the entry before qvhci: $prev"
M=$((pi + 1))
mkdir -p $SO && cp $SI/00*.patch $SO/ || die "copy series"
N=$(ls $SI/00*.patch | wc -l | tr -d ' '); N=$(printf %04d $((N + 1)))
P=$SO/$N-qvhci-usb-host-controller.patch
{ echo "qvhci(4): Qubes USB proxy virtual host controller (Development, USB thread's qvhci.c e43db202; cdevsw last slot, major $M)"; echo
  (cd $W && diff -ruN a/sys b/sys); } > $P
grep -q '^+++ b/sys/dev/usb/qvhci.c' $P || die "patch has no qvhci.c"
echo $M > $SO/QVHCI_MAJOR
rm -rf $W
echo "MK-QVHCI OK $P $(sha256 -q $P) major $M (after: $(echo "$prev" | tr -s '\t ' ' ' | cut -c1-70))"
