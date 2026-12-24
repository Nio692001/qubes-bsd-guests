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
# 2026-12-14 (gui5 v3 run 20261214-003358): /bsd.xen.prev is the kernel the qube is RUNNING. Before, every replacement
# copied /bsd.xen to .prev, so two updates without a restart in between (8.0.35.3 booted, the agent update pulled 8.0.35.4
# as a dependency, then 8.0.35.7) left .prev = 8.0.35.4, a kernel that never ran. Now .prev is kept when /bsd.xen is not the
# running kernel and .prev is (kern.version's first line found in the file with grep -a -F; base tools only).
# 2026-12-14 (release scrub, 8.0.35.10p1): BUILD.txt is neutral (version, base, errata level, series patch names, the
# kernel's sha256; no build paths), also on REPACK (written again from LEVEL, ERRATA and SERIES; the kernel untouched);
# COMMENT, DESCR, MAINTAINER and the packing-list comment are neutral. KREV=10p1 gives 8.0.35.10p1, a packaging-only
# revision that sorts above 8.0.35.10. (Not shipped: bsd.xen itself carried the builder's name and paths.)
# 8.0.35.11 (same source, errata and series as 8.0.35.10): no build-lab names or paths in bsd.xen. newvers.sh's
# user@host:dir (kern.version, dmesg) is set to build@build:/usr/src/sys/arch/amd64/compile/GENERIC.MP in the work tree's
# copy (the builder's hostname is not changed), and the compiler maps the work tree's src and obj to /usr/src and /usr/obj
# (-ffile-prefix-map: __FILE__ strings and debug info). Checked after the build: no "/build/" and no builder name in bsd.xen.
# 2026-12-23 (review): the inputs are pinned. MANIFEST (default ../pins/kernel-series.sha256 beside this script, in the
# repository openbsd/pins/kernel-series.sha256) lists, in the order they are applied, the sha256 of every errata file
# with a kernel part and of every series patch (and QVHCI_MAJOR). Before anything is unpacked or built:
#   - SERIES must hold exactly the manifest's 00*.patch files: none missing, none extra, none renamed, none changed;
#   - ERRATA_DIR must hold every manifest erratum up to LEVEL, unchanged; LEVEL may not be above the manifest's
#     "errata-level" (a new erratum is added to the manifest first); and while the errata are applied, one that has a
#     kernel part and is not in the manifest stops the build (userland-only errata are not listed: they change nothing here).
# Before, any 00*.patch found was applied, and any non-empty set of errata was enough, so a missing patch or erratum still
# gave a kernel with the release's version. Errata and series are applied with patch -F 0: a hunk whose context does not
# match exactly is an error, not a guess. REUSE and REPACK check the same manifest, and that it is the one the kernel was
# built from (MANIFEST.sha256 in the work tree and in OUT). CHECK=1 stops after the checks ("BUILD-KERN CHECK OK"),
# having written nothing: for tests and for a look before a build.
# Last line: BUILD-KERN OK <pkg> <sha256> or BUILD-KERN FAIL <why>.
set -u
export TZ=UTC   # 8.0.35.11: kern.version's build time in UTC
L=${1:?usage: build-kern.sh LEVEL ERRATA_DIR SERIES OUT [ERRATA_PUB]}; E=${2:?errata dir}; SE=${3:?series}; OUT=${4:?out}
PUB=${5:-/etc/signify/openbsd-80-base.pub}
die() { echo "BUILD-KERN FAIL $*"; exit 1; }
case $L in [0-9][0-9][0-9]) ;; *) die "LEVEL must be three digits (e.g. 035)" ;; esac
MAN=${MANIFEST:-$(dirname "$0")/../pins/kernel-series.sha256}
# sha256 of one file (OpenBSD's sha256; sha256sum where the checks are run elsewhere, as in the tests)
sum256() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
# check_manifest_entries: compare manifest entries with files on disk (kept outside $(...) for OpenBSD ksh)
check_manifest_entries() {
	grep -v '^#' "$MAN" | while read h n; do
		[ -n "$n" ] || continue
		case $n in
		(00*.patch|QVHCI_MAJOR)
			if [ ! -f "$SE/$n" ]; then echo "missing $n"
			elif [ "$(sum256 "$SE/$n")" != "$h" ]; then echo "changed $n"; fi ;;
		([0-9][0-9][0-9]_*.patch.sig)
			[ $((10#${n%%_*})) -le $((10#$L)) ] || continue
			if [ ! -f "$E/$n" ]; then echo "missing erratum $n"
			elif [ "$(sum256 "$E/$n")" != "$h" ]; then echo "changed erratum $n"; fi ;;
		(*) echo "unknown manifest entry $n" ;;
		esac
	done
}
# verify_inputs: the series and the errata are the manifest's (see the note of 2026-12-23 above); prints nothing when they are
verify_inputs() {
	[ -f "$MAN" ] || die "manifest $MAN not found (MANIFEST=...)"
	ml=$(sed -n 's/^# errata-level: \([0-9][0-9][0-9]\)$/\1/p' "$MAN")
	case $ml in [0-9][0-9][0-9]) ;; *) die "manifest: no '# errata-level: NNN' line" ;; esac
	[ $((10#$L)) -le $((10#$ml)) ] || die "manifest lists the errata up to $ml, the build asks for $L: add the new errata to the manifest first"
	want=$(grep -v '^#' "$MAN" | awk '$2 ~ /^00.*\.patch$/ { print $2 }')
	have=$(cd "$SE" 2>/dev/null && ls 00*.patch 2>/dev/null | sort)
	[ -n "$want" ] || die "manifest: no series patches listed"
	[ "$want" = "$have" ] || die "series: $SE does not hold exactly the manifest's patches, in its order (missing, extra or renamed): manifest $(echo "$want" | wc -l | tr -d ' '), found $(echo "$have" | grep -c .)"
	bad=$(check_manifest_entries)
	[ -z "$bad" ] || die "inputs are not the manifest's: $(echo "$bad" | tr '\n' ';')"
	grep -v '^#' "$MAN" | grep -q '_.*\.patch\.sig$' || die "manifest: no errata listed"
}
verify_inputs
MSUM=$(sum256 "$MAN")
if [ "${CHECK:-0}" = 1 ]; then echo "BUILD-KERN CHECK OK $MSUM"; exit 0; fi
W=/build/kx/$L${KREV:+.$KREV}; LOG=$W/build.log; mkdir -p $W $OUT || die mkdir
echo "Development packaging thread (Claude), 2026-12-11: bsd.xen rebuild for errata level $L. Removable." > $W/OWNER.txt
(cd /build/sets/src && signify -C -p /etc/signify/openbsd-80-base.pub -x SHA256.sig sys.tar.gz >/dev/null) || die "sys.tar.gz signature"
k=$W/src/sys/arch/amd64/compile/GENERIC.MP/obj/bsd
# REPACK=1: package again from OUT (bsd.xen, ERRATA, LEVEL, BUILD.txt of an earlier build; the work tree may be gone),
# e.g. after a packaging change; the kernel itself is not touched
if [ "${REPACK:-0}" = 1 ]; then
	for f in bsd.xen ERRATA LEVEL MANIFEST.sha256; do [ -f $OUT/$f ] || die "REPACK: no $OUT/$f"; done
	[ "$(cat $OUT/LEVEL)" = "$L" ] || die "REPACK: $OUT/LEVEL is $(cat $OUT/LEVEL), not $L"
	[ "$(cat $OUT/MANIFEST.sha256)" = "$MSUM" ] || die "REPACK: $OUT/bsd.xen was built from another manifest ($(cat $OUT/MANIFEST.sha256)), not $MAN ($MSUM)"
	echo "REPACK: bsd.xen $(sha256 -q $OUT/bsd.xen)"
elif [ "${REUSE:-0}" = 1 ] && [ -f $W/built.ok ] && [ -f $k ]; then
	[ -f $W/MANIFEST.sha256 ] && [ "$(cat $W/MANIFEST.sha256)" = "$MSUM" ] || die "REUSE: the kernel in $W was not built from this manifest ($MSUM): build again"
	echo "REUSE: kernel of $(cat $W/built.ok)"
else
rm -rf $W/src $W/obj $W/e $W/built.ok $W/MANIFEST.sha256; mkdir -p $W/src $W/obj $W/e && chown build:wobj $W/obj && chmod 770 $W/obj
tar -xzf /build/sets/src/sys.tar.gz -C $W/src || die untar
: > $W/ERRATA; nk=0
for s in $(ls $E/[0-9][0-9][0-9]_*.patch.sig 2>/dev/null | sort); do
	n=$(basename $s .patch.sig); [ ${n%%_*} -le $L ] || continue
	signify -Vep $PUB -x $s -m $W/e/$n.patch >/dev/null 2>&1 || die "errata $n: signature"
	echo $n >> $W/ERRATA
	# the sys/ part: sections from an "Index: sys/..." line to the next "Index:" line
	awk '/^Index: /{keep = ($2 ~ /^sys\//)} keep' $W/e/$n.patch > $W/e/$n.sys
	[ -s $W/e/$n.sys ] || continue
	grep -v '^#' "$MAN" | grep -q " $n\.patch\.sig\$" || die "errata $n has a kernel part and is not in the manifest $MAN"
	patch -s -p0 -F 0 -d $W/src < $W/e/$n.sys || die "errata $n: patch"
	nk=$((nk + 1)); echo "kernel erratum $n"
done
[ -s $W/ERRATA ] || die "no errata <= $L in $E"
ns=0; for p in $(ls $SE/00*.patch | sort); do patch -s -p1 -F 0 -d $W/src < $p || die "series $(basename $p)"; ns=$((ns + 1)); done
find $W/src -name '*.rej' | grep -q . && die "rejects"
NV=$W/src/sys/conf/newvers.sh
grep -q '^v=`cat version` u=`logname` d=${PWD%/obj} h=`hostname` t=`date`$' $NV || die "newvers.sh: the u/d/h line is not the expected one"
sed -i 's|^v=`cat version` u=`logname` d=${PWD%/obj} h=`hostname` t=`date`$|v=`cat version` u=build d=/usr/src/sys/arch/amd64/compile/GENERIC.MP h=build t=`date`|' $NV || die "newvers.sh edit"
echo "errata: $(wc -l < $W/ERRATA | tr -d ' ') (kernel: $nk), series patches: $ns; building"
{ export BSDOBJDIR=$W/obj BSDSRCDIR=$W/src
  cd $W/src/sys/arch/amd64/conf && config GENERIC.MP && cd ../compile/GENERIC.MP && make obj &&
  make -j8 COPTS="-ffile-prefix-map=$W/src=/usr/src -ffile-prefix-map=$W/obj=/usr/obj"; echo "make-exit=$?"; } > $LOG 2>&1
grep -q '^make-exit=0$' $LOG || die "make (log $LOG)"
[ -f $k ] || die no-kernel
# LEAKRE (published copy: a setting): build-host paths and names that must not be in bsd.xen
LEAKRE=${LEAKRE:-/build/}
nb=$(strings -a $k | grep -cE "$LEAKRE"); [ "$nb" = 0 ] || die "bsd.xen still holds $nb build-host path/name strings (e.g. $(strings -a $k | grep -E "$LEAKRE" | head -1))"
strings -a $k | grep -E '^OpenBSD 8\.0 .*UTC 20[0-9][0-9]$' | grep -q . || die "kern.version is not a UTC time stamp: $(strings -a $k | grep -E '^OpenBSD 8\.0 ' | head -1)"
echo "$MSUM" > $W/MANIFEST.sha256 || die MANIFEST.sha256
echo "$(date -u +%FT%TZ) errata $(wc -l < $W/ERRATA | tr -d ' ') kernel $nk series $ns" > $W/built.ok
fi
if [ "${REPACK:-0}" != 1 ]; then
nk=$(ls $W/e/*.sys 2>/dev/null | while read f; do [ -s $f ] && echo; done | wc -l | tr -d ' '); ns=$(ls $SE/00*.patch | wc -l | tr -d ' ')
cp $k $OUT/bsd.xen && cp $W/ERRATA $OUT/ERRATA && echo $L > $OUT/LEVEL && cp $W/MANIFEST.sha256 $OUT/MANIFEST.sha256 || die copy
# KREV=n: a rebuild at the same errata level (a series change): 8.0.<L>.<n> sorts above 8.0.<L>, so pkg_add -u takes it;
# LEVEL stays <L> (what qubes-kernel-errata compares)
fi
V=8.0.$((10#$L))${KREV:+.$KREV}; NAME=qubes-vm-kernel-xen-$V
# BUILD.txt: what the kernel is, without build paths (written on every build and repack)
{ echo "$NAME"
  echo "base: OpenBSD 8.0 release sources (sys.tar.gz of the signed 8.0 source sets, OPENBSD_8_0_BASE), kernel GENERIC.MP"
  echo "errata: up to $L ($(wc -l < $OUT/ERRATA | tr -d ' ') errata, listed in ERRATA)"
  echo "series: $(ls $SE/00*.patch | wc -l | tr -d ' ') patches, applied in this order after the errata:"
  ls $SE/00*.patch | sort | sed 's|.*/|  |'
  echo "bsd.xen sha256 $(sha256 -q $OUT/bsd.xen)"; } > $OUT/BUILD.txt || die BUILD.txt
S=$(mktemp -d /tmp/kx-stage.XXXXXX); trap 'rm -rf $S' EXIT
mkdir -p $S/usr/local/share/qubes/kernel && cp $OUT/bsd.xen $OUT/ERRATA $OUT/LEVEL $OUT/BUILD.txt $S/usr/local/share/qubes/kernel/
# 8.0.35.2: a series with qvhci(4) records its char major (mk-qvhci-patch.sh): shipped as QVHCI_MAJOR, and /dev/qvhci made
# from it at install (qubes.USBAttach does the same when it is missing)
qm=; [ -f $SE/QVHCI_MAJOR ] && { qm=$(cat $SE/QVHCI_MAJOR); cp $SE/QVHCI_MAJOR $OUT/QVHCI_MAJOR && cp $OUT/QVHCI_MAJOR $S/usr/local/share/qubes/kernel/; }
# The install step, run by pkg_add (@exec, with sh -c) at install and update. Written here over several lines; for the
# packing list the line ends become spaces, so every line ends where sh takes a space for a line end (after ";", "then",
# "{"), and @L@ becomes the errata level. Kept apart from the packing list so that openbsd/kernel/tests can run it.
# 2026-12-23 (review): the kernel in use is kept first, and only if that worked is /bsd.xen replaced. Before, a failed
# "cp -p /bsd.xen /bsd.xen.prev" (a full /) went unnoticed: the new kernel was installed with no kernel to go back to, or
# with a cut-off one. Now the copy goes to /bsd.xen.prev.new, is compared, and is moved into place (so /bsd.xen.prev is
# always a whole kernel: the old one or the new one); if any of that fails, /bsd.xen stays and the step fails. The running
# kernel's version is given to grep after "--", so a version text can never be read as an option.
cat > $S/kinstall <<'EOI'
cmp -s /usr/local/share/qubes/kernel/bsd.xen /bsd.xen || {
v=$(sysctl -n kern.version | head -1); p=current;
if [ -f /bsd.xen ] && [ -n "$v" ] && ! grep -a -q -F -- "$v" /bsd.xen && [ -f /bsd.xen.prev ] && grep -a -q -F -- "$v" /bsd.xen.prev; then p=kept;
elif [ -f /bsd.xen ]; then rm -f /bsd.xen.prev.new;
if cp -p /bsd.xen /bsd.xen.prev.new && cmp -s /bsd.xen /bsd.xen.prev.new && mv -f /bsd.xen.prev.new /bsd.xen.prev; then :; else rm -f /bsd.xen.prev.new; p=nobackup; fi;
fi;
if [ $p = nobackup ]; then echo "qubes-vm-kernel-xen: the kernel in use could not be kept as /bsd.xen.prev, so /bsd.xen is NOT replaced (errata to @L@ are not installed): make room on / and install this package again"; false;
elif cp /usr/local/share/qubes/kernel/bsd.xen /bsd.xen.new && chmod 644 /bsd.xen.new && mv -f /bsd.xen.new /bsd.xen; then
if [ $p = kept ]; then echo "qubes-vm-kernel-xen: /bsd.xen replaced (errata to @L@); /bsd.xen.prev kept: it is the kernel this qube is running (an update since the last start had already replaced /bsd.xen): takes effect after the qube restarts";
else echo "qubes-vm-kernel-xen: /bsd.xen replaced (errata to @L@; the old one is /bsd.xen.prev): takes effect after the qube restarts"; fi;
else rm -f /bsd.xen.new; echo "qubes-vm-kernel-xen: /bsd.xen could not be replaced (errata to @L@ are not installed); the kernel in use is unchanged"; false; fi; }
EOI
KINSTALL=$(tr '\n' ' ' < $S/kinstall | sed "s/@L@/$L/g") && [ -n "$KINSTALL" ] || die "install step"
cat > $S/PLIST <<EOP
@comment $NAME: the Qubes Xen kernel for OpenBSD qubes, errata <= $L
@owner root
@group wheel
@mode 644
share/qubes/kernel/BUILD.txt
share/qubes/kernel/ERRATA
share/qubes/kernel/LEVEL
share/qubes/kernel/bsd.xen
@mode
@exec $KINSTALL
@unexec-delete echo "qubes-vm-kernel-xen: /bsd.xen left in place"
EOP
if [ -n "$qm" ]; then
	printf '@mode 644\nshare/qubes/kernel/QVHCI_MAJOR\n@mode\n@exec rm -f /dev/qvhci; mknod -m 600 /dev/qvhci c %s 0 || echo "qubes-vm-kernel-xen: /dev/qvhci not made here (qubes.USBAttach makes it at the first attach)"; true\n' $qm >> $S/PLIST
fi
echo "The Xen kernel (bsd.xen) of OpenBSD Qubes qubes: OpenBSD 8.0 GENERIC.MP with the errata up to $L and the Qubes Xen patch series (share/qubes/kernel/BUILD.txt). Not an official OpenBSD or Qubes OS package." > $S/DESCR
pkg_create -D COMMENT="Qubes Xen kernel for OpenBSD qubes, errata $L" -D FULLPKGPATH=sysutils/qubes-vm-kernel-xen \
    -D HOMEPAGE=https://www.qubes-os.org/ -D MAINTAINER="qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>" -D FTP=no -D CDROM=no \
    -A amd64 -d $S/DESCR -f $S/PLIST -B $S -p /usr/local $OUT/$NAME.tgz > $S/create.log 2>&1 || { cat $S/create.log; die pkg_create; }
echo "BUILD-KERN OK $OUT/$NAME.tgz $(sha256 -q $OUT/$NAME.tgz)"
