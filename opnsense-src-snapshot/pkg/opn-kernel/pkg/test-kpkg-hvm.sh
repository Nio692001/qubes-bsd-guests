#!/bin/sh
# test-kpkg-hvm.sh PKG (2026-12-16; 26.7.11_4): qubes-opn-kernel's HVM / PVH modes in an empty root T (pkg -r add -M).
# QUBES_VIRT_MODE stands in for the detection (test hook, only with T/.qubes-test-hooks); the live detection (sysctl dev.xenpci)
# is also run on this host. 26.7.11_4 (HVM and PVH mode support): the
# 26.7.11_1 refusal (exit 3) is gone, intentionally. Cases: HVM + enable -> HVM mode (exit 0, kernel/module_path block, no PVH
# console keys, the qube's console line kept); HVM + enable pvh -> PVH mode; PVH + enable -> PVH mode (console="efi" block);
# the legacy opn-kernel-allow-hvm override file changes nothing; post-install re-enable from a remembered hvm choice on an HVM qube: install ok and
# enabled in HVM mode. Last line: TEST-KPKG-HVM: n pass, m fail.
set -u
P=$(realpath "${1:?}") || exit 1; T=$(mktemp -d "${TMPDIR:-/tmp}/kh.XXXXXX") && [ -n "$T" ] && [ -d "$T" ] || exit 1
trap 'if [ -n "${T:-}" ] && [ "$T" != / ]; then rm -rf "$T"; fi' EXIT
export ASSUME_ALWAYS_YES=yes
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
PV='console="efi"|boot_serial="NO"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"'
F="$T/boot/loader.conf.local"; H="$T/usr/local/sbin/qubes-opn-kernel"; M="$T/var/db/qubes/opn-kernel.enabled"; mkdir -p "$T/boot" "$T/var/db"
printf '%s\n' 'hint.foo.0.at="bar"' 'console="comconsole,vidconsole"' > "$F"
pkg -r "$T" add -M "$P" >/dev/null 2>&1 && [ -x "$H" ] && ok "installed $(pkg -r "$T" query %v qubes-vm-kernel-opnsense)" || no "install"
touch "$T/.qubes-test-hooks"; e() { env QUBES_TEST_ROOT="$T" QUBES_ROOT="$T" QUBES_VIRT_MODE="$1" "$H" "$2" ${3:+"$3"} > "$T/out" 2>&1; echo $?; }
r=$(e hvm enable); [ "$r" = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && ! grep -qE "$PV" "$F" && grep -qx 'console="comconsole,vidconsole"' "$F" && [ "$(cat "$M")" = hvm ] && ! grep -q REFUSED "$T/out" &&
	ok "HVM + enable: HVM mode (exit 0), no PVH console keys, the qube's console kept" || no "HVM enable rc $r: $(cat "$T/out") / $(tr '\n' '|' < "$F")"
QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1
r=$(e hvm enable pvh); [ "$r" = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && grep -qx 'console="efi"' "$F" && [ "$(cat "$M")" = pvh ] && ok "HVM + enable pvh: PVH mode (prepares the switch to PVH)" || no "HVM enable pvh rc $r"
QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1; r=$(e pvh enable); [ "$r" = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && grep -qx 'console="efi"' "$F" && [ "$(cat "$M")" = pvh ] && ok "PVH + enable: PVH mode" || no "PVH enable rc $r"
QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1; mkdir -p "$T/usr/local/etc/qubes" && touch "$T/usr/local/etc/qubes/opn-kernel-allow-hvm"; r=$(e hvm enable); [ "$r" = 0 ] && ! grep -qE "$PV" "$F" && ok "HVM + legacy opn-kernel-allow-hvm override file: the same HVM mode (file not needed, ignored)" || no "override rc $r"
rm -f "$T/usr/local/etc/qubes/opn-kernel-allow-hvm"; QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1
v=$(sysctl -N dev.xenpci >/dev/null 2>&1 && echo hvm || echo pvh); rm -f "$T/.qubes-test-hooks"; QUBES_ROOT="$T" "$H" enable > "$T/out" 2>&1; r=$?
[ "$r" = 0 ] && [ "$(cat "$M")" = "$v" ] && ok "live detection on this host: $v, enable in $v mode" || no "live detection $v rc $r mode $(cat "$M" 2>/dev/null)"
# post-install with a remembered hvm choice on an HVM qube: the install must not fail and the qube stays enabled in HVM mode
QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1; mkdir -p "$T/var/db/qubes" && echo hvm > "$M"; touch "$T/.qubes-test-hooks"
env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=hvm pkg -r "$T" add -f -M "$P" > "$T/out" 2>&1; r=$?
[ "$r" = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && ! grep -qE "$PV" "$F" && [ "$(cat "$M")" = hvm ] && ok "reinstall with a remembered hvm choice on HVM: install ok (rc 0), enabled in HVM mode" || no "post-install rc $r: $(tail -3 "$T/out")"
if [ -n "$T" ] && [ "$T" != / ]; then rm -rf "$T"; fi
echo "TEST-KPKG-HVM: $pass pass, $fail fail"; [ $fail = 0 ]
