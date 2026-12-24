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
#    the same, previous kernel restored. Last line: TEST-KPKG: n pass, m fail.
set -u
OLD=$(realpath "${1:?OLD}") || exit 1; NEW=$(realpath "${2:?NEW}") || exit 1; NV=$(realpath "${3:?NETVM}") || exit 1; V4=$(realpath "${4:?V4}") || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/kpkgt.XXXXXX") && [ -n "$T" ] && [ -d "$T" ] || exit 1
trap 'if [ -n "${T:-}" ] && [ "$T" != / ]; then rm -rf "$T"; fi' EXIT
export ASSUME_ALWAYS_YES=yes
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
F="$T/boot/loader.conf.local"; H="$T/usr/local/sbin/qubes-opn-kernel"; N="$T/usr/local/sbin/qubes-opn-netvm"; S="$T/etc/xen/scripts/vif-route-qubes"
V4SUM=57ea302d65161c96cb8d556e21cb59458554989581641337f83a9f4978e8ee0d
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
[ "$(sha256 -q "$T/boot/kernel.pvh/kernel")" = "$ks" ] &&
	cmp -s "$T/boot/kernel.pvh/pf.ko" "$T/boot/kernel.pvh.prev/pf.ko" &&
	cmp -s "$T/boot/kernel.pvh/linker.hints" "$T/boot/kernel.pvh.prev/linker.hints" && cmp -s "$S" "$T/orig-script" && ! grep -q 'kernel\.pvh' "$F" && ! grep -q 'hotplug_wait' "$F" && grep -qx 'vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano"' "$F" && ok "delete after enable: previous kernel and modules restored, script and conf back (other keys kept)" || no "after delete: $(sha256 -q "$S" | cut -c1-8) / $(cat "$F" | tr '\n' '|')"
scratch=$T/fixtures; PK=$NEW
# Run the actual manifest hooks with controlled boot identity and time.
hook() {
	pkg info -F "$PK" -R --raw-format ucl | awk -v k="$1" '
	    $0 ~ "^[[:space:]]*" k "[[:space:]]*= *<<EOD" { s=1; next }
	    s && /^EOD/ { exit }
	    s { print }' | sed 's/%25/%/g' > "$scratch/hook"
	[ -s "$scratch/hook" ] && PKG_ROOTDIR="$R" sh "$scratch/hook" > "$scratch/hook.log" 2>&1
}
R=$scratch/root; kd=$R/boot/kernel.pvh; pd=$kd.prev
helper=$R/usr/local/sbin/qubes-opn-kernel
mkdir -p "$kd" "${helper%/*}" "$R/var/db/qubes" "$scratch/bin" "$scratch/other"
touch "$R/.qubes-test-hooks" "$scratch/other/.qubes-test-hooks"
cat > "$scratch/bin/sysctl" <<'SYS'
#!/bin/sh
case "$2" in
kern.bootfile) echo /boot/kernel.pvh/kernel ;;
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
echo pvh > "$R/var/db/qubes/opn-kernel.enabled"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$scratch" > "$scratch/standin"
chmod +x "$scratch/standin"; ln -s "$scratch/standin" "$helper"
! hook pre-install && ! hook post-install && ! hook pre-deinstall && [ ! -e "$scratch/ran" ] &&
	ok "linked helper refused" || no "linked helper"
rm "$helper"
rm -rf "$pd"
echo 'console="old"' > "$R/var/db/qubes/opn-kernel.saved"
printf '%s\n' 'kernel="kernel.pvh"' 'console="new"' > "$R/boot/loader.conf.local"
hook pre-deinstall && ! grep -q kernel.pvh "$R/boot/loader.conf.local" &&
	[ "$(tail -1 "$R/boot/loader.conf.local")" = 'console="new"' ] &&
	ok "fallback disables and preserves newer assignment" || no "fallback order"
echo "TEST-KPKG: $pass pass, $fail fail"; [ $fail = 0 ]
