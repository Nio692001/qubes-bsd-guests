#!/bin/sh
# test-kern-pkg.sh PKG KERNDIR (2026-12-14): package script test of qubes-vm-kernel-xen's scripts with
# pkg -r on scratch roots (no boot): PKG (15.1.0.1) and a second package 15.1.0.2 built here by build-kern-pkg.sh from a
# copy of KERNDIR whose kernel has one byte appended (a different file, for the upgrade case).
#   A  install over the image's unowned kernel: kernel = PKG's, /boot/kernel.qubes.prev/kernel = the image's
#   B  upgrade 15.1.0.1 -> 15.1.0.2: kernel = the new one, prev = 15.1.0.1's
#   C  deinstall: kernel = prev again (15.1.0.1's), the package's files gone, loader.conf untouched
#   D  OPNsense root (/usr/local/opnsense, /boot/kernel.pvh): refused, nothing installed, its files untouched
#   E  install on a root without any kernel.qubes, then deinstall: no prev, says so, nothing left behind
#   F-J the booted-kernel prev cases (see below)
# R: the kern.boottime parse of the built package against the real sysctl output (not the QUBES_TEST_BOOTTIME stub).
# Last line: TEST-KERN-PKG: n pass, m fail.
set -u
P=$(realpath "${1:?usage: test-kern-pkg.sh PKG KERNDIR}") || exit 1
K=$(realpath "${2:?kerndir}") || exit 1
H=$(cd "$(dirname "$0")" && pwd)
ok=0; bad=0; pass() { echo "PASS $*"; ok=$((ok+1)); }; no() { echo "FAIL $*"; bad=$((bad+1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/tkp.XXXXXX") || exit 1
[ -n "$T" ] || exit 1
trap 'rm -rf "$T"' EXIT
h() { sha256 -q "$1" 2>/dev/null; }
h8() { echo "$1" | cut -c1-8; }
root() { mkdir -p $1/boot $1/var/db/pkg $1/usr/local/share; printf 'kernel="kernel.qubes"\n' > $1/boot/loader.conf; }
KS=$(h $K/kernel)
[ -n "$KS" ] || { echo "FAIL: missing $K/kernel"; exit 1; }
V2=${V2:-15.1.0.2}
V3=${V3:-15.1.0.3}
VP=$(pkg query -F "$P" %v) || { echo "FAIL: cannot query version of $P"; exit 1; }
[ "$(pkg version -t "$VP" "$V2")" = "<" ] || { echo "FAIL: V2 ($V2) must sort above PKG ($VP)"; exit 1; }
[ "$(pkg version -t "$V2" "$V3")" = "<" ] || { echo "FAIL: V3 ($V3) must sort above V2 ($V2)"; exit 1; }
# the second package: one byte more
mkdir -p $T/k2 && cp $K/SERIES $K/BUILD.txt $T/k2/ && cp $K/kernel $T/k2/kernel && printf 'x' >> $T/k2/kernel
sh $H/build-kern-pkg.sh $T/k2 $T/o2 $V2 | tail -1 | grep -q '^BUILD-KERN-PKG OK' && pass "$V2 built for the upgrade case" || no "build $V2"
P2=$T/o2/qubes-vm-kernel-xen-$V2.pkg; K2=$(h $T/k2/kernel)
# A
R=$T/a; root $R; mkdir -p $R/boot/kernel.qubes; printf 'image kernel 4827aa49 stand-in\n' > $R/boot/kernel.qubes/kernel; printf 'module\n' > $R/boot/kernel.qubes/xen_mod.ko
IMG=$(h $R/boot/kernel.qubes/kernel)
pkg -r $R add $P > $T/a.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$KS" ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$IMG" ] && pass "A: installed over the image's kernel, image's kept as prev ($(h8 "$IMG"))" || { no "A: rc=$r kernel=$(h8 "$(h $R/boot/kernel.qubes/kernel)") prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/a.log; }
[ -f $R/boot/kernel.qubes/xen_mod.ko ] && pass "A: the image's modules in kernel.qubes untouched" || no "A: modules"
[ "$(stat -f %Lp:%Su:%Sg $R/boot/kernel.qubes/kernel)" = 555:root:wheel ] && [ "$(stat -f %Lp $R/usr/local/share/qubes/kernel/SERIES)" = 444 ] && pass "A: modes 555 kernel, 444 SERIES" || no "A: modes"
# B
pkg -r $R add $P2 > $T/b.log 2>&1; r=$?
v=$(pkg -r $R query %v qubes-vm-kernel-xen 2>/dev/null)
[ $r = 0 ] && [ "$v" = "$V2" ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$K2" ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$KS" ] && pass "B: upgraded to $V2, prev = PKG's ($(h8 "$KS"))" || { no "B: rc=$r v=$v kernel=$(h8 "$(h $R/boot/kernel.qubes/kernel)") prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/b.log; }
# C
pkg -r $R delete -y qubes-vm-kernel-xen > $T/c.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$KS" ] && pass "C: deinstalled, kernel.qubes/kernel = prev again ($(h8 "$KS"))" || { no "C: rc=$r kernel=$(h8 "$(h $R/boot/kernel.qubes/kernel)")"; cat $T/c.log; }
[ ! -e $R/usr/local/share/qubes/kernel/SERIES ] && pkg -r $R info -e qubes-vm-kernel-xen >/dev/null 2>&1; [ $? != 0 ] && [ ! -e $R/usr/local/share/qubes/kernel/SERIES ] && pass "C: package and its files gone" || no "C: leftovers"
[ "$(cat $R/boot/loader.conf)" = 'kernel="kernel.qubes"' ] && pass "C: loader.conf untouched" || no "C: loader.conf"
# D
R=$T/d; root $R; mkdir -p $R/usr/local/opnsense $R/boot/kernel.pvh $R/boot/kernel.qubes; printf 'opn\n' > $R/boot/kernel.qubes/kernel
pkg -r $R add $P > $T/d.log 2>&1; r=$?
[ $r != 0 ] && ! pkg -r $R info -e qubes-vm-kernel-xen >/dev/null 2>&1 && [ "$(cat $R/boot/kernel.qubes/kernel)" = opn ] && [ ! -e $R/boot/kernel.qubes.prev ] && grep -q 'OPNsense' $T/d.log && pass "D: refused on OPNsense, nothing touched ($(grep -m1 OPNsense $T/d.log | cut -c1-90))" || { no "D: rc=$r"; cat $T/d.log; }
# E
R=$T/e; root $R
pkg -r $R add $P > $T/e.log 2>&1 && [ ! -e $R/boot/kernel.qubes.prev ] && pass "E: fresh install, no prev made" || no "E: install"
pkg -r $R delete -y qubes-vm-kernel-xen > $T/e2.log 2>&1; r=$?
[ $r = 0 ] && [ ! -e $R/boot/kernel.qubes/kernel ] && grep -q 'no /boot/kernel.qubes.prev/kernel' $T/e2.log && pass "E: deinstall without prev says so" || { no "E: deinstall rc=$r"; cat $T/e2.log; }
# F-H (2026-12-14, the prev-is-the-booted-kernel fix; QUBES_TEST_BOOTTIME stands in for kern.boottime):
#   F  two updates without a restart (image kernel booted; 15.1.0.1; then 15.1.0.2): prev stays the image's kernel
#   G  after a "restart" (a later boot time): the next update moves prev to the kernel that was in place (15.1.0.2)
#   H  neither kernel.qubes nor prev is the booted kernel (no BOOTTIME record): no error, prev = the replaced kernel as before
mkdir -p $T/k3 && cp $K/SERIES $K/BUILD.txt $T/k3/ && cp $K/kernel $T/k3/kernel && printf 'yy' >> $T/k3/kernel
sh $H/build-kern-pkg.sh $T/k3 $T/o3 $V3 | tail -1 | grep -q '^BUILD-KERN-PKG OK' && pass "$V3 built for the restart case" || no "build $V3"
P3=$T/o3/qubes-vm-kernel-xen-$V3.pkg; K3=$(h $T/k3/kernel)
R=$T/f; root $R; mkdir -p $R/boot/kernel.qubes; printf 'image kernel F\n' > $R/boot/kernel.qubes/kernel; IMGF=$(h $R/boot/kernel.qubes/kernel)
sleep 2; BT=$(date +%s); sleep 2
export QUBES_TEST_BOOTFILE=/boot/kernel.qubes/kernel
QUBES_TEST_BOOTTIME=$BT pkg -r $R add $P > $T/f1.log 2>&1 && QUBES_TEST_BOOTTIME=$BT pkg -r $R add $P2 > $T/f2.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$K2" ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$IMGF" ] && grep -q 'kept: it is the kernel this qube booted' $T/f2.log && pass "F: two updates without a restart: prev is still the booted image kernel ($(h8 "$IMGF"))" || { no "F: rc=$r kernel=$(h8 "$(h $R/boot/kernel.qubes/kernel)") prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/f1.log $T/f2.log; }
sleep 2; BT2=$(date +%s); sleep 1
QUBES_TEST_BOOTTIME=$BT2 pkg -r $R add $P3 > $T/g.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$K3" ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$K2" ] && pass "G: after a restart the next update keeps the kernel that ran ($V2, $(h8 "$K2"))" || { no "G: rc=$r kernel=$(h8 "$(h $R/boot/kernel.qubes/kernel)") prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/g.log; }
R=$T/hh; root $R; mkdir -p $R/boot/kernel.qubes $R/boot/kernel.qubes.prev; sleep 2; BT3=$(date +%s); sleep 2
printf 'replaced since boot\n' > $R/boot/kernel.qubes/kernel; printf 'some old prev\n' > $R/boot/kernel.qubes.prev/kernel; HH=$(h $R/boot/kernel.qubes/kernel)
QUBES_TEST_BOOTTIME=$BT3 pkg -r $R add $P > $T/hh.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes/kernel)" = "$KS" ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$HH" ] && [ ! -e $R/boot/kernel.qubes.prev/BOOTTIME ] && pass "H: neither is the booted kernel: no error, prev = the replaced kernel, no BOOTTIME claimed" || { no "H: rc=$r prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/hh.log; }
# I  booted from another directory (kern.bootfile /boot/kernel.alt/kernel), two updates: treated as "neither booted":
#    copy as before (prev = 15.1.0.1), no BOOTTIME, one line saying which kernel booted
R=$T/ii; root $R; mkdir -p $R/boot/kernel.qubes; printf 'image kernel I\n' > $R/boot/kernel.qubes/kernel; sleep 2; BT4=$(date +%s); sleep 2
QUBES_TEST_BOOTFILE=/boot/kernel.alt/kernel QUBES_TEST_BOOTTIME=$BT4 pkg -r $R add $P > $T/i1.log 2>&1 && QUBES_TEST_BOOTFILE=/boot/kernel.alt/kernel QUBES_TEST_BOOTTIME=$BT4 pkg -r $R add $P2 > $T/i2.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$KS" ] && [ ! -e $R/boot/kernel.qubes.prev/BOOTTIME ] && grep -q 'this qube booted /boot/kernel.alt/kernel, not /boot/kernel.qubes/kernel' $T/i2.log && pass "I: booted another directory: copy as before, says so" || { no "I: rc=$r prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/i1.log $T/i2.log; }
# J  the booted kernel's ctime touched after boot (chmod), no record yet: copied (fails safe) with the note line
R=$T/jj; root $R; mkdir -p $R/boot/kernel.qubes; printf 'image kernel J\n' > $R/boot/kernel.qubes/kernel; IMGJ=$(h $R/boot/kernel.qubes/kernel); sleep 2; BT5=$(date +%s); sleep 2
chmod 555 $R/boot/kernel.qubes/kernel
QUBES_TEST_BOOTTIME=$BT5 pkg -r $R add $P > $T/j.log 2>&1; r=$?
[ $r = 0 ] && [ "$(h $R/boot/kernel.qubes.prev/kernel)" = "$IMGJ" ] && grep -q 'note: /boot/kernel.qubes/kernel changed since this boot' $T/j.log && pass "J: ctime touched after boot: prev = that kernel, with the note line" || { no "J: rc=$r prev=$(h8 "$(h $R/boot/kernel.qubes.prev/kernel)")"; cat $T/j.log; }
# R (2026-12-14): verify the package's own kern.boottime parse, cut from
#    its +MANIFEST, run against the REAL `sysctl -n kern.boottime` (no QUBES_TEST_BOOTTIME): it must give the sec field. The
#    control shows the earlier unanchored parse ('s/.*sec = ...') gives the usec field on the same output.
real=$(sysctl -n kern.boottime); want=$(echo "$real" | awk '{ gsub(",", "", $4); print $4 }'); echo "kern.boottime: $real"
line=$(tar xOf $P +MANIFEST 2>/dev/null | sed 's/\\n/\
/g' | grep '^bt=' | head -1 | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g')
got=$(env -u QUBES_TEST_BOOTTIME sh -c "$line; echo \$bt" 2>&1)
[ -n "$line" ] && [ -n "$want" ] && [ "$got" = "$want" ] && [ "$got" -gt 1000000000 ] 2>/dev/null && pass "R: the shipped parse gives kern.boottime's sec ($got) on the real sysctl output" || no "R: parse [$line] gave [$got], want [$want]"
old=$(echo "$real" | sed -n 's/.*sec = \([0-9]*\).*/\1/p'); [ "$old" != "$want" ] && pass "R control: the earlier unanchored parse gives [$old] (usec) on the same output" || no "R control: old parse gave [$old]"
echo "TEST-KERN-PKG: $ok pass, $bad fail"
[ "$bad" -eq 0 ]
