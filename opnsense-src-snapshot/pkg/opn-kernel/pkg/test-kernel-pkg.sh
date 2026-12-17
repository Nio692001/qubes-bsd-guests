#!/bin/sh
# test-kernel-pkg.sh OLD NEW NETVM V4 (2026-12-12; 26.7_4): qubes-vm-kernel-opnsense in an empty root T (pkg -r,
# scripts with PKG_ROOTDIR; the agent dependency stood in by the agent's qubes-opn-netvm NETVM and v4 V4 placed in T,
# pkg add -M). T starts with an image-like /etc/xen/scripts/vif-route-qubes (not v4) and a loader.conf.local.
#  - install OLD: the live script and loader.conf.local byte-identical (nothing activated);
#  - qubes-opn-kernel enable pvh: kernel.pvh + console block, earlier kernel/console lines moved out (backup kept),
#    other keys kept; the net-qube pair by qubes-opn-netvm: script = the shipped vif-route-qubes (v5 1e481a21 since agent
#    0.1.3.17; V4 names the file the agent ships), hw.xnb.hotplug_wait="1" block;
#  - enable twice: one block each; upgrade to NEW: kernel.pvh.prev kept, still enabled, still v4;
#  - qubes-opn-netvm refuses, changing nothing, when the kernel booted next has no hotplug_wait;
#  - disable: the original script back (byte compare), no hotplug block, no kernel.pvh line; delete after enable:
#    the same, kernel gone. Last line: TEST-KPKG: n pass, m fail.
set -u
OLD=$(realpath "${1:?OLD}") || exit 1; NEW=$(realpath "${2:?NEW}") || exit 1; NV=$(realpath "${3:?NETVM}") || exit 1; V4=$(realpath "${4:?V4}") || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/kpkgt.XXXXXX") && [ -n "$T" ] && [ -d "$T" ] || exit 1
trap 'if [ -n "${T:-}" ] && [ "$T" != / ]; then rm -rf "$T"; fi' EXIT
export ASSUME_ALWAYS_YES=yes
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
F="$T/boot/loader.conf.local"; H="$T/usr/local/sbin/qubes-opn-kernel"; N="$T/usr/local/sbin/qubes-opn-netvm"; S="$T/etc/xen/scripts/vif-route-qubes"
V4SUM=38fd906cd9181fc8cb7056bc2d7035d17f9782b8189411d2a00eb6a8602097d8
mkdir -p "$T/boot" "$T/var/db" "$T/etc/xen/scripts" "$T/usr/local/sbin" "$T/usr/local/share/qubes/netvm"
install -m 555 "$NV" "$N"; install -m 555 "$V4" "$T/usr/local/share/qubes/netvm/vif-route-qubes"
printf '#!/bin/sh\n# the image s vif-route-qubes (v2)\nexit 0\n' > "$S"; chmod 555 "$S"; cp -p "$S" "$T/orig-script"
printf '%s\n' 'kernel="kernel"' 'console="comconsole,vidconsole"' 'vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano"' 'hint.foo.0.at="bar"' > "$F"; cp -p "$F" "$T/orig-conf"
o=$(pkg -r "$T" add -M "$OLD" 2>&1); echo "$o" | tail -2
[ -f "$T/boot/kernel.pvh/kernel" ] && [ "$(stat -f %Lp "$H")" = 555 ] && ok "installed: kernel and helper" || no "files"
cmp -s "$S" "$T/orig-script" && cmp -s "$F" "$T/orig-conf" && ok "install: live script and loader.conf.local byte-identical" || no "install changed the live files"
QUBES_ROOT="$T" "$H" enable pvh > "$T/out" 2>"$T/err"; cat "$T/out" "$T/err"
grep -qx 'kernel="kernel.pvh"' "$F" && grep -qx 'console="efi"' "$F" && ! grep -qx 'kernel="kernel"' "$F" && ! grep -q comconsole "$F" && ok "enable pvh: kernel/console block, earlier lines moved out" || no "enable: $(cat "$F")"
grep -qx 'vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano"' "$F" && grep -qx 'hint.foo.0.at="bar"' "$F" && ok "other keys kept" || no "other keys lost"
[ "$(sha256 -q "$S")" = "$V4SUM" ] && grep -qx 'hw.xnb.hotplug_wait="1"' "$F" && grep -qx '# >>> qubes-opn-netvm (Qubes net qube: vif-route-qubes v4 + hotplug wait; remove with qubes-opn-netvm disable)' "$F" && ok "enable: v4 in place and hw.xnb.hotplug_wait=1 (qubes-opn-netvm)" || no "pair: $(sha256 -q "$S" | cut -c1-8) $(grep hotplug "$F")"
cmp -s "$T/var/backups/qubes-opn-netvm/vif-route-qubes.orig" "$T/orig-script" && ok "the image's script kept as the backup" || no "no script backup"
QUBES_ROOT="$T" "$H" enable pvh >/dev/null 2>&1; [ "$(grep -c '^# >>> qubes-vm-kernel-opnsense' "$F")" = 1 ] && [ "$(grep -c '^# >>> qubes-opn-netvm' "$F")" = 1 ] && [ "$(grep -c '^hw.xnb.hotplug_wait=' "$F")" = 1 ] && cmp -s "$T/var/backups/qubes-opn-netvm/vif-route-qubes.orig" "$T/orig-script" && ok "enable twice: one block each, the backup still the original" || no "enable twice: $(cat "$F")"
ks=$(sha256 -q "$T/boot/kernel.pvh/kernel")
o=$(pkg -r "$T" add -M "$NEW" 2>&1); echo "$o" | tail -3
[ "$(pkg -r "$T" query %v qubes-vm-kernel-opnsense)" = "$(pkg query -F "$NEW" %v)" ] && [ -f "$T/boot/kernel.pvh.prev/kernel" ] && ok "upgraded to $(pkg query -F "$NEW" %v), kernel.pvh.prev kept" || no "upgrade"
grep -qx 'kernel="kernel.pvh"' "$F" && [ "$(sha256 -q "$S")" = "$V4SUM" ] && grep -qx 'hw.xnb.hotplug_wait="1"' "$F" && ok "still enabled with the pair after the upgrade" || no "after upgrade: $(cat "$F")"
# refusal: a kernel without hotplug_wait booted next -> netvm enable refuses and changes nothing
QUBES_ROOT="$T" "$H" disable >/dev/null 2>&1; cp -p "$S" "$T/s0"; cp -p "$F" "$T/c0"
printf 'not a kernel\n' > "$T/nokernel"; touch "$T/.qubes-test-hooks"; QUBES_TEST_ROOT="$T" QUBES_NETVM_KERNEL="$T/nokernel" QUBES_ROOT="$T" "$N" enable > "$T/out" 2>&1; r=$?
[ "$r" = 2 ] && grep -q REFUSED "$T/out" && cmp -s "$S" "$T/s0" && cmp -s "$F" "$T/c0" && ok "qubes-opn-netvm refuses on a kernel without hotplug_wait, nothing changed" || no "refusal rc=$r: $(cat "$T/out")"
cmp -s "$S" "$T/orig-script" && ! grep -q 'hotplug_wait' "$F" && ! grep -q 'kernel\.pvh' "$F" && ok "disable: the original script back, no hotplug block, no kernel.pvh line" || no "after disable: $(sha256 -q "$S" | cut -c1-8) / $(cat "$F")"
QUBES_ROOT="$T" "$H" enable >/dev/null 2>&1; pkg -r "$T" delete -y qubes-vm-kernel-opnsense 2>&1 | tail -2
[ ! -e "$T/boot/kernel.pvh/kernel" ] && cmp -s "$S" "$T/orig-script" && ! grep -q 'kernel\.pvh' "$F" && ! grep -q 'hotplug_wait' "$F" && grep -qx 'vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano"' "$F" && ok "delete after enable: kernel gone, script and conf back (other keys kept)" || no "after delete: $(sha256 -q "$S" | cut -c1-8) / $(cat "$F" | tr '\n' '|')"
if [ -n "$T" ] && [ "$T" != / ]; then rm -rf "$T"; fi
echo "TEST-KPKG: $pass pass, $fail fail"; [ $fail = 0 ]
