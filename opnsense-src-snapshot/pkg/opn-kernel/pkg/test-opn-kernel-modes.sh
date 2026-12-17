#!/bin/sh
# test-opn-kernel-modes.sh [HELPER] [BUILD_KPKG] (2026-12-16; 26.7.11_4): qubes-opn-kernel's HVM and PVH modes,
# run directly on scratch roots (no pkg; FreeBSD or Linux). HELPER defaults to this tree's files/usr/local/sbin/qubes-opn-kernel,
# BUILD_KPKG to build-kernel-pkg.sh (its post-install is cut out of the manifest heredoc and run with PKG_ROOTDIR).
# The virtualization mode comes from the test hook (QUBES_VIRT_MODE with ROOT/.qubes-test-hooks), as in test-kpkg-hvm.sh.
# Cases:
#  M1  HVM qube + plain enable: allowed with no override file, HVM mode: kernel/module_path block only, the owner's console
#      lines stay in loader.conf.local (not moved out), mode file says hvm
#  M2  explicit enable hvm on a PVH qube: HVM mode too (prepares the switch back to HVM)
#  M3  PVH qube + plain enable: PVH mode, exactly as enable pvh (console="efi" ... block, console line moved out, mode pvh)
#  M4  enable pvh on an HVM qube: PVH mode (unchanged behaviour)
#  M5  pvh -> hvm while enabled: the console keys enable pvh moved out come back, the block loses the PVH keys, the
#      kernel line stays saved; disable then restores the start (same lines)
#  M6  hvm -> pvh while enabled: console moved out once; disable restores the start
#  M7  enable hvm twice: one block, saved file unchanged
#  M8  unknown mode word: usage (64), nothing changed
#  M9  post-install with a remembered hvm choice on a PVH qube: HVM mode kept (no console="efi"), mode file hvm
#  M10 post-install with a remembered pvh choice on an HVM qube: PVH mode kept
#  M11 status names the mode
# Last line: TEST-OPN-KERNEL-MODES: n pass, m fail.
set -u
D=$(cd "$(dirname "$0")" && pwd)
HS=$(realpath "${1:-$D/files/usr/local/sbin/qubes-opn-kernel}") || exit 1
BK=$(realpath "${2:-$D/build-kernel-pkg.sh}") || exit 1
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
K1='kernel="kernel.2611r"'; CC='console="comconsole,vidconsole"'; HI='hint.foo.0.at="bar"'
PV='console="efi"|boot_serial="NO"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"'
T=
clean_t() { [ -n "${T:-}" ] && [ "$T" != / ] && rm -rf "$T"; T=; }
trap clean_t EXIT
mk() { clean_t; T=$(mktemp -d "${TMPDIR:-/tmp}/okm.XXXXXX") && [ -d "$T" ] || { echo "FAIL mktemp"; exit 1; }
	F=$T/boot/loader.conf.local; SV=$T/var/db/qubes/opn-kernel.saved; M=$T/var/db/qubes/opn-kernel.enabled
	mkdir -p "$T/boot/kernel.pvh" "$T/usr/local/sbin" "$T/var/db" && printf 'kernel\n' > "$T/boot/kernel.pvh/kernel" && touch "$T/.qubes-test-hooks" &&
	install -m 555 "$HS" "$T/usr/local/sbin/qubes-opn-kernel" && printf '%s\n' "$@" > "$F" && cp -p "$F" "$T/orig" || { echo "FAIL setup"; exit 1; }; }
q() { v=$1; shift; env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE="$v" QUBES_ROOT="$T" "$T/usr/local/sbin/qubes-opn-kernel" "$@" > "$T/out" 2>&1; }
blk() { awk '/^# >>> qubes-vm-kernel-opnsense/{s=1;next} /^# <<< qubes-vm-kernel-opnsense/{s=0} s' "$F"; }
outside() { awk '/^# >>> qubes-vm-kernel-opnsense/{s=1;next} /^# <<< qubes-vm-kernel-opnsense/{s=0;next} !s' "$F"; }
same() { [ "$(grep -v '^#' "$1" | grep . | sort)" = "$(grep -v '^#' "$2" | grep . | sort)" ]; }
lines() { tr '\n' '|' < "$1"; }
post() { sed -n '/^  post-install: <<EOS$/,/^EOS$/p' "$BK" | sed '1d;$d' > "$T/post.sh"; [ -s "$T/post.sh" ] || { echo "FAIL no post-install in $BK"; exit 1; }
	( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE="$1" sh "$T/post.sh" ) > "$T/post.out" 2>&1; }

# M1
mk "$K1" "$CC" "$HI"
q hvm enable; r=$?
[ $r = 0 ] && [ ! -e "$T/usr/local/etc/qubes/opn-kernel-allow-hvm" ] && [ "$(blk)" = "$(printf '%s\n%s' 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"')" ] &&
	! grep -qE "$PV" "$F" && outside | grep -qxF "$CC" && outside | grep -qxF "$HI" && ! outside | grep -qxF "$K1" &&
	[ "$(cat "$SV")" = "$K1" ] && [ "$(cat "$M")" = hvm ] && grep -q 'enabled (hvm)' "$T/out" &&
	ok "M1 HVM + enable: HVM mode without an override (kernel/module_path only, console kept, mode hvm)" || no "M1 rc $r: $(lines "$F") / sv $(cat "$SV" 2>/dev/null) / $(lines "$T/out")"
q hvm disable; same "$F" "$T/orig" && [ ! -e "$SV" ] && [ ! -e "$M" ] && ok "M1 disable: the start again" || no "M1 disable: $(lines "$F")"

# M2
mk "$K1" "$CC" "$HI"
q pvh enable hvm; r=$?
[ $r = 0 ] && ! grep -qE "$PV" "$F" && outside | grep -qxF "$CC" && [ "$(cat "$M")" = hvm ] && grep -qx 'kernel="kernel.pvh"' "$F" &&
	ok "M2 enable hvm on a PVH qube: HVM mode" || no "M2 rc $r: $(lines "$F") / $(lines "$T/out")"

# M3
mk "$K1" "$CC" "$HI"
q pvh enable; r=$?
[ $r = 0 ] && [ "$(blk)" = "$(printf '%s\n' 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"' 'console="efi"' 'boot_serial="NO"' 'boot_multicons="NO"' 'autoboot_delay="-1"' 'beastie_disable="YES"')" ] &&
	! outside | grep -qxF "$CC" && [ "$(cat "$SV")" = "$(printf '%s\n%s' "$K1" "$CC")" ] && [ "$(cat "$M")" = pvh ] && grep -q 'enabled (pvh)' "$T/out" &&
	ok "M3 PVH + enable: PVH mode (console block, console line moved out, mode pvh)" || no "M3 rc $r: $(lines "$F") / sv $(lines "$SV" 2>/dev/null) / $(lines "$T/out")"
m3f=$(cat "$F"); m3sv=$(cat "$SV" 2>/dev/null)
mk "$K1" "$CC" "$HI"; q pvh enable pvh
[ "$(cat "$F")" = "$m3f" ] && [ "$(cat "$SV")" = "$m3sv" ] && [ "$(cat "$M")" = pvh ] && ok "M3 enable pvh gives the same files" || no "M3b $(lines "$F")"

# M4
mk "$K1" "$CC" "$HI"
q hvm enable pvh; r=$?
[ $r = 0 ] && grep -qx 'console="efi"' "$F" && ! outside | grep -qxF "$CC" && [ "$(cat "$M")" = pvh ] && ok "M4 enable pvh on an HVM qube: PVH mode" || no "M4 rc $r: $(lines "$F")"

# M5
mk "$K1" "$CC" "$HI"
q pvh enable pvh && q pvh enable hvm; r=$?
[ $r = 0 ] && ! grep -qE "$PV" "$F" && [ "$(outside | grep -cxF "$CC")" = 1 ] && [ "$(cat "$SV")" = "$K1" ] && [ "$(cat "$M")" = hvm ] &&
	[ "$(grep -c '^# >>> qubes-vm-kernel-opnsense' "$F")" = 1 ] &&
	ok "M5 pvh -> hvm: console back, PVH keys gone, kernel line still saved, mode hvm" || no "M5 rc $r: $(lines "$F") / sv $(lines "$SV" 2>/dev/null) / $(lines "$T/out")"
q hvm disable; same "$F" "$T/orig" && [ "$(grep -cxF "$CC" "$F")" = 1 ] && [ ! -e "$SV" ] && ok "M5 disable after the switch: the start again" || no "M5 disable: $(lines "$F")"

# M6
mk "$K1" "$CC" "$HI"
q hvm enable hvm && q hvm enable pvh; r=$?
[ $r = 0 ] && grep -qx 'console="efi"' "$F" && ! outside | grep -qxF "$CC" && [ "$(cat "$SV")" = "$(printf '%s\n%s' "$K1" "$CC")" ] && [ "$(cat "$M")" = pvh ] &&
	ok "M6 hvm -> pvh: console moved out once, mode pvh" || no "M6 rc $r: $(lines "$F") / sv $(lines "$SV" 2>/dev/null)"
q hvm disable; same "$F" "$T/orig" && [ ! -e "$SV" ] && ok "M6 disable: the start again" || no "M6 disable: $(lines "$F")"

# M7
mk "$K1" "$CC" "$HI"
q hvm enable hvm; s1=$(cat "$SV"); q hvm enable hvm; r=$?
[ $r = 0 ] && [ "$(cat "$SV")" = "$s1" ] && [ "$(grep -c '^# >>> qubes-vm-kernel-opnsense' "$F")" = 1 ] && [ "$(grep -cxF "$CC" "$F")" = 1 ] &&
	ok "M7 enable hvm twice: one block, saved unchanged" || no "M7 rc $r: $(lines "$F")"

# M8
mk "$K1" "$CC" "$HI"
q hvm enable bogus; r=$?
[ $r = 64 ] && cmp -s "$F" "$T/orig" && [ ! -e "$SV" ] && [ ! -e "$M" ] && ok "M8 unknown mode word: usage, nothing changed" || no "M8 rc $r: $(lines "$F")"

# M9
mk "$K1" "$CC" "$HI"; mkdir -p "$T/var/db/qubes"; echo hvm > "$M"
post pvh; r=$?
[ $r = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && ! grep -qE "$PV" "$F" && outside | grep -qxF "$CC" && [ "$(cat "$M")" = hvm ] &&
	ok "M9 post-install, remembered hvm on a PVH qube: HVM mode kept" || no "M9 rc $r: $(lines "$F") / $(lines "$T/post.out")"

# M10
mk "$K1" "$CC" "$HI"; mkdir -p "$T/var/db/qubes"; echo pvh > "$M"
post hvm; r=$?
[ $r = 0 ] && grep -qx 'console="efi"' "$F" && [ "$(cat "$M")" = pvh ] && ok "M10 post-install, remembered pvh on an HVM qube: PVH mode kept" || no "M10 rc $r: $(lines "$F") / $(lines "$T/post.out")"

# M11
mk "$K1" "$CC" "$HI"; q hvm enable; q hvm status
grep -qx 'enabled: yes (hvm)' "$T/out" && ok "M11 status names the mode" || no "M11 $(lines "$T/out")"

mk "$K1" "$CC" "$HI"; q pvh enable pvh
echo 'console="vidconsole"' >> "$F"
q hvm enable hvm && [ "$(grep '^console=' "$F" | tail -1)" = 'console="vidconsole"' ] &&
	ok "M12 newer console setting wins on switch to hvm" || no M12
for suffix in qrestore qtmp2; do
	mk "$K1" "$CC" "$HI"; q pvh enable pvh
	case $suffix in qrestore) trapfile=$F.qrestore ;; *) trapfile=$SV.qtmp2 ;; esac
	cp "$F" "$T/before"; ln -s "$T/before" "$trapfile"
	! q hvm enable hvm && [ -L "$trapfile" ] && cmp -s "$F" "$T/before" && [ "$(cat "$M")" = pvh ] &&
		ok "M13 staging symlink refused: ${trapfile##*.}" || no M13
done
mk "$K1" "$CC" "$HI"
rm -rf "$T/var/db/qubes"
(umask 022 && env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=hvm QUBES_ROOT="$T" "$T/usr/local/sbin/qubes-opn-kernel" enable) > "$T/out" 2>&1
perm() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
[ "$(perm "$T/var/db/qubes")" = 755 ] && [ "$(perm "$M")" = 644 ] && [ "$(perm "$SV")" = 600 ] &&
	ok "M14 fresh root: /var/db/qubes 755, enabled 644, saved 600" ||
	no "M14 perms dir=$(perm "$T/var/db/qubes" 2>/dev/null) m=$(perm "$M" 2>/dev/null) sv=$(perm "$SV" 2>/dev/null)"
clean_t
echo "TEST-OPN-KERNEL-MODES: $pass pass, $fail fail"; [ $fail = 0 ]
