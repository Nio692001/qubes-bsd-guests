#!/bin/sh
# test-kern-pkg.sh PKG KERNDIR (2026-12-14): package script test of qubes-vm-kernel-xen's scripts with
# pkg -r on scratch roots (no boot): PKG (15.1.0.1) and a second package 15.1.0.2 built here by build-kern-pkg.sh from a
# copy of KERNDIR whose kernel has one byte appended (a different file, for the upgrade case).
#   A  install over the image's unowned kernel: kernel = PKG's, /boot/kernel.qubes.prev/kernel = the image's
#   B  upgrade 15.1.0.1 -> 15.1.0.2: kernel = the new one, prev = 15.1.0.1's
#   C  deinstall: kernel = prev again (15.1.0.1's), the package's files gone, loader.conf untouched
#   D  OPNsense root (/usr/local/opnsense, /boot/kernel.pvh): refused, nothing installed, its files untouched
#   E  install on a root without any kernel.qubes, then deinstall: no prev, says so, nothing left behind
#   F onward: boot identity, clock steps, module backup and fallback.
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
# F-G: two package upgrades in one boot followed by removal.
# A standalone package owns the modules, so deleting it must restore them.
R=$T/full; root "$R"; touch "$R/.qubes-test-hooks"
export QUBES_TEST_ROOT=$R QUBES_TEST_BOOTFILE=/boot/kernel.qubes/kernel QUBES_TEST_BOOT_ID=boot1
for v in "$VP" "$V2" "$V3"; do
	d=$T/in-$v; tree=$d/root/boot/kernel.qubes; mkdir -p "$tree"
	cp "$K/SERIES" "$K/BUILD.txt" "$d/"
	echo "$v" > "$d/kernel"; cp "$d/kernel" "$tree/kernel"
	echo "module-$v" > "$tree/pf.ko"; echo "hints-$v" > "$tree/linker.hints"
	sh "$H/build-kern-pkg.sh" "$d" "$T/full-pkgs" "$v" > "$T/build.log" || exit 1
	pkg -r "$R" add "$T/full-pkgs/qubes-vm-kernel-xen-$v.pkg" > "$T/add.log" 2>&1 || exit 1
	if [ "$v" = "$VP" ]; then QUBES_ROOT="$R" "$R/usr/local/sbin/qubes-fbsd-kernel" enable pvh || exit 1; fi
done
kd=$R/boot/kernel.qubes
[ "$(cat "$kd.prev/kernel")" = "$VP" ] && [ "$(cat "$kd.prev/pf.ko")" = "module-$VP" ] &&
	pass "F: two upgrades preserve first boot" || no "F: double upgrade"
pkg -r "$R" delete -y qubes-vm-kernel-xen > "$T/delete.log" 2>&1 &&
	[ "$(cat "$kd/kernel")" = "$VP" ] && [ "$(cat "$kd/pf.ko")" = "module-$VP" ] &&
	[ "$(cat "$kd/linker.hints")" = "hints-$VP" ] && grep -qx 'kernel="kernel.qubes"' "$R/boot/loader.conf.local" &&
	pass "G: standalone delete restores matching modules and kernel" || no "G: standalone delete"
scratch=$T/fixtures; PK=$P
ok() { pass "$@"; }
# Run the actual manifest hooks with controlled boot identity and time.
hook() {
	pkg info -F "$PK" -R --raw-format ucl | awk -v k="$1" '
	    $0 ~ "^[[:space:]]*" k "[[:space:]]*= *<<EOD" { s=1; next }
	    s && /^EOD/ { exit }
	    s { print }' | sed 's/%25/%/g' > "$scratch/hook"
	[ -s "$scratch/hook" ] && PKG_ROOTDIR="$R" sh "$scratch/hook" > "$scratch/hook.log" 2>&1
}
R=$scratch/root; kd=$R/boot/kernel.qubes; pd=$kd.prev
helper=$R/usr/local/sbin/qubes-fbsd-kernel
mkdir -p "$kd" "${helper%/*}" "$R/var/db/qubes" "$scratch/bin" "$scratch/other"
touch "$R/.qubes-test-hooks" "$scratch/other/.qubes-test-hooks"
cat > "$scratch/bin/sysctl" <<'SYS'
#!/bin/sh
case "$2" in
kern.bootfile) echo /boot/kernel.qubes/kernel ;;
kern.boot_id) [ "$1" = -nx ] && echo "$STUB_ID" ;;
kern.version) echo version-1 ;;
kern.boottime) echo "{ sec = $QUBES_TEST_BOOTTIME, usec = 0 }" ;;
*) exit 1 ;;
esac
SYS
chmod +x "$scratch/bin/sysctl"
export PATH="$scratch/bin:$PATH" STUB_ID=first QUBES_TEST_ROOT="$scratch/other"
export QUBES_TEST_BOOTFILE=/boot/other/kernel QUBES_TEST_BOOTTIME=100 QUBES_TEST_BOOT_ID=wrong
fixture() {
	for file in kernel test.ko linker.hints; do echo "$1-$file" > "$kd/$file"; done
}
fixture v1
hook pre-install && [ "$(cat "$pd/kernel")" = v1-kernel ] &&
	[ "$(cat "$pd/BOOT_ID")" = first ] && ok "unrelated test root ignored" || no "unrelated root"
fixture v2
QUBES_TEST_BOOTTIME=9999999999
hook pre-install && [ "$(cat "$pd/kernel")" = v1-kernel ] &&
	[ "$(cat "$pd/test.ko")" = v1-test.ko ] && [ "$(cat "$pd/linker.hints")" = v1-linker.hints ] &&
	ok "double upgrade and clock step preserve booted set" || no "double upgrade"
rm "$kd/kernel" "$kd/test.ko" "$kd/linker.hints"
hook post-deinstall && cmp -s "$pd/kernel" "$kd/kernel" && cmp -s "$pd/test.ko" "$kd/test.ko" &&
	cmp -s "$pd/linker.hints" "$kd/linker.hints" && ok "delete restores matching modules" || no "module restore"
fixture v3; STUB_ID=second
cat > "$scratch/bin/cp" <<'CP'
#!/bin/sh
exit 1
CP
chmod +x "$scratch/bin/cp"
! hook pre-install && [ "$(cat "$pd/kernel")" = v1-kernel ] && [ "$(cat "$pd/test.ko")" = v1-test.ko ] &&
	ok "failed staging leaves previous set" || no "atomic staging"
rm "$scratch/bin/cp"
export REAL_MV=$(command -v mv) FAIL_DEST=$pd/kernel
cat > "$scratch/bin/mv" <<'MV'
#!/bin/sh
for dest; do :; done
[ "$dest" != "$FAIL_DEST" ] || exit 1
exec "$REAL_MV" "$@"
MV
chmod +x "$scratch/bin/mv"
! hook pre-install && [ "$(cat "$pd/kernel")" = v1-kernel ] && [ "$(cat "$pd/test.ko")" = v1-test.ko ] &&
	[ "$(cat "$pd/BOOT_ID")" = first ] && [ ! -e "$pd/INCOMPLETE" ] &&
	ok "failed kernel rename rolls back modules" || no "rename rollback"
rm "$scratch/bin/mv"
hook pre-install && [ "$(cat "$pd/kernel")" = v3-kernel ] && [ "$(cat "$pd/test.ko")" = v3-test.ko ] &&
	ok "new boot advances backup" || no "new boot"
STUB_ID=
fixture v4
hook pre-install && [ "$(cat "$pd/BOOT_ID")" = version-1 ] && ok "kern.version fallback" || no "version fallback"
QUBES_TEST_ROOT=$R
fixture v5
hook pre-install && [ ! -e "$pd/BOOT_ID" ] && [ "$(cat "$pd/kernel")" = v5-kernel ] &&
	ok "explicit test root with alternate bootfile" || no "alternate boot"
mv "$pd" "$pd.real"; ln -s "$pd.real" "$pd"
! hook pre-install && ok "linked prev refused" || no "linked prev"
rm "$pd"; mv "$pd.real" "$pd"
mv "$R/boot" "$R/real"; ln -s real "$R/boot"
! hook pre-install && ! hook pre-deinstall && ok "linked boot refused" || no "linked boot"
rm "$R/boot"; mv "$R/real" "$R/boot"
echo pvh > "$R/var/db/qubes/fbsd-kernel.enabled"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$scratch" > "$scratch/standin"
chmod +x "$scratch/standin"; ln -s "$scratch/standin" "$helper"
! hook pre-install && ! hook post-install && ! hook pre-deinstall && [ ! -e "$scratch/ran" ] &&
	ok "linked helper refused" || no "linked helper"
rm "$helper"
rm -rf "$pd"
echo 'console="old"' > "$R/var/db/qubes/fbsd-kernel.saved"
printf '%s\n' 'kernel="kernel.qubes"' 'console="new"' > "$R/boot/loader.conf.local"
hook pre-deinstall && ! grep -q kernel.qubes "$R/boot/loader.conf.local" &&
	[ "$(tail -1 "$R/boot/loader.conf.local")" = 'console="new"' ] &&
	ok "fallback disables and preserves newer assignment" || no "fallback order"
echo "TEST-KERN-PKG: $ok pass, $bad fail"
[ "$bad" -eq 0 ]
