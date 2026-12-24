#!/bin/sh
# No boot or live loader changes. Exercise package scripts against scratch roots.
set -u
H=$(cd "$(dirname "$0")" && pwd)
if [ "$(uname -s)" = Linux ] && [ -z "${OFFLINE_BIN:-}" ]; then
	exec "$H/../../tests/offline/env.sh" sh "$0"
fi
T=$(mktemp -d "${TMPDIR:-/tmp}/fbsd-modes.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { echo "PASS $*"; pass=$((pass+1)); }
no() { echo "FAIL $*"; fail=$((fail+1)); }
R=$T/r; F=$R/boot/loader.conf.local; D=$R/var/db/qubes
M=$D/fbsd-kernel.enabled; SV=$D/fbsd-kernel.saved
K=$R/boot/kernel.qubes; HLP=$R/usr/local/sbin/qubes-fbsd-kernel
B='# >>> qubes-vm-kernel-xen (qubes-fbsd-kernel enable; remove with qubes-fbsd-kernel disable)'
E='# <<< qubes-vm-kernel-xen'
k='kernel="kernel.qubes"'; mp='module_path="/boot/kernel.qubes;/boot/kernel;/boot/modules"'
q() { QUBES_ROOT="$R" "$HLP" "$@" > "$T/log" 2>&1; }
mkdir -p "$K" "$D" "${HLP%/*}" "$T/bin" || exit 1
cp "$H/files/usr/local/sbin/qubes-fbsd-kernel" "$HLP" || exit 1
echo kernel > "$K/kernel"
printf '%s\n' 'kernel="custom"' 'module_path="/boot/custom"' > "$T/base"
printf '%s\n' 'console="comconsole"' 'boot_serial="YES"' 'boot_multicons="YES"' 'autoboot_delay="7"' 'beastie_disable="NO"' > "$T/console"
cat "$T/base" "$T/console" > "$T/orig"
cp "$T/orig" "$F"
q enable hvm && grep -Fxq "$k" "$F" && grep -Fxq "$mp" "$F" && cmp -s "$SV" "$T/base" &&
	[ "$(stat -f %Lp "$SV")" = 600 ] && head -5 "$F" | cmp -s - "$T/console" && ok hvm || no hvm
q status && grep -q 'enabled: yes (hvm)' "$T/log" && ok status || no status
q enable pvh && cmp -s "$SV" "$T/orig" && grep -Fxq 'console="efi"' "$F" &&
	grep -Fxq 'boot_serial="NO"' "$F" && grep -Fxq 'boot_multicons="NO"' "$F" &&
	grep -Fxq 'autoboot_delay="-1"' "$F" && grep -Fxq 'beastie_disable="YES"' "$F" && ok pvh || no pvh
cp "$F" "$T/pvh"
q enable pvh && cmp -s "$F" "$T/pvh" && cmp -s "$SV" "$T/orig" && ok idempotent || no idempotent
q enable hvm && head -5 "$F" | cmp -s - "$T/console" && cmp -s "$SV" "$T/base" && ok switch || no switch
q disable && [ ! -e "$M" ] && [ ! -e "$SV" ] && sort "$F" > "$T/got" && sort "$T/orig" | cmp -s - "$T/got" && ok restore || no restore
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sysctl"; chmod +x "$T/bin/sysctl"
PATH=$T/bin:$PATH; export PATH
QUBES_VIRT_MODE=pvh; QUBES_TEST_ROOT=$T; export QUBES_VIRT_MODE QUBES_TEST_ROOT
touch "$T/.qubes-test-hooks"
q enable && grep -qx hvm "$M" && ok "other root ignored" || no "other root"
QUBES_TEST_ROOT=$R; ln -s "$T/.qubes-test-hooks" "$R/.qubes-test-hooks"
q enable && grep -qx hvm "$M" && ok "linked hook ignored" || no "linked hook"
rm "$R/.qubes-test-hooks"; touch "$R/.qubes-test-hooks"
q enable && grep -qx pvh "$M" && ok "explicit test root" || no "test root"
printf '%s  \r\n' "$B" "$k" "$mp" 'console="efi"' 'boot_serial="NO"' > "$F"
printf '%s\n' 'hint.keep="1"' "$B" "$k" "$mp" "$E" >> "$F"
cp "$F" "$T/damaged"
! q enable hvm && cmp -s "$F" "$T/damaged" && ok "repeated opener fails closed" || no repeated
q disable && grep -Fxq 'hint.keep="1"' "$F" && ! grep -q 'kernel.qubes\|console="efi"\|>>>' "$F" &&
	grep -Fxq 'kernel="custom"' "$F" && ok "bounded CRLF prefix" || no prefix
printf '%s\n' "$B" 'hint.keep="2"' "kernel='/boot/other/../kernel.qubes'" "$B" "$k" "$E" > "$F"
! q enable pvh && q disable && ! grep -q 'kernel.qubes' "$F" && grep -Fxq 'hint.keep="2"' "$F" && ok "path before repeated opener" || no tp
printf '%s\n' 'kernel="kernel.qubes.old"' 'kernel=boot//kernel.qubes/' 'module_path="/boot/./kernel.qubes;/boot/modules"' > "$F"
q disable && [ "$(cat "$F")" = 'kernel="kernel.qubes.old"' ] && ok "normalized paths" || no paths
for p in "$M" "$F" "$SV"; do
	rm -f "$p"; ln -s "$T/orig" "$p"
	! q enable pvh && ! q disable && ok "symlink ${p##*/}" || no "symlink ${p##*/}"
	rm "$p"; mkfifo "$p"
	! q enable hvm && ! q disable && ok "fifo ${p##*/}" || no "fifo ${p##*/}"
	rm "$p"
done
# A failed final rename must put the marker and saved lines back too.
cp "$T/orig" "$F"
q enable hvm || exit 1
cp "$F" "$T/before"; cp "$SV" "$T/before.saved"
real_mv=$(command -v mv)
cat > "$T/bin/mv" <<'MV'
#!/bin/sh
for dest; do :; done
[ "$dest" != "$FAIL_MV" ] || exit 1
exec "$REAL_MV" "$@"
MV
chmod +x "$T/bin/mv"
export REAL_MV=$real_mv FAIL_MV=$F
! q enable pvh && cmp -s "$T/before" "$F" && cmp -s "$SV" "$T/before.saved" &&
	grep -qx hvm "$M" && set -- "$F".* && [ ! -e "$1" ] &&
	ok "rollback after loader rename failure" || no rollback
rm "$T/bin/mv"
q disable || exit 1
rm -f "$F"
mkdir "$SV"
! q enable hvm && ! q disable && [ ! -e "$F" ] && ok "directory refused" || no directory
rmdir "$SV"
# Exercise exactly the scripts embedded in the generated package manifest.
mkdir -p "$T/in/root/boot/kernel.qubes"
for f in kernel SERIES BUILD.txt; do echo fixture > "$T/in/$f"; done
for f in pf.ko linker.hints; do echo module > "$T/in/root/boot/kernel.qubes/$f"; done
! sh "$H/build-kern-pkg.sh" "$T/in" "$T/out-bad" > "$T/build-bad" 2>&1 &&
	grep -q 'module tree kernel missing' "$T/build-bad" && ok "missing module kernel refused" || no "missing module kernel"
cp "$T/in/kernel" "$T/in/root/boot/kernel.qubes/kernel"
ln -s if_em.ko "$T/in/root/boot/kernel.qubes/if_igb.ko"
echo em-mod > "$T/in/root/boot/kernel.qubes/if_em.ko"
sh "$H/build-kern-pkg.sh" "$T/in" "$T/out" > "$T/build" || exit 1
P=$T/out/qubes-vm-kernel-xen-15.1.0.5
pkg query -F "$P.pkg" '%Fp' > "$T/list" && grep -Fxq /boot/kernel.qubes/pf.ko "$T/list" &&
	grep -Fxq /boot/kernel.qubes/if_igb.ko "$T/list" &&
	grep -Fxq /boot/kernel.qubes/linker.hints "$T/list" && grep -Fxq /usr/local/sbin/qubes-fbsd-kernel "$T/list" && ok modules || no modules
rm -rf "$T/sym-ok" && mkdir "$T/sym-ok" && tar xf "$P.pkg" -C "$T/sym-ok" 2>/dev/null || true
[ "$(readlink "$T/sym-ok/boot/kernel.qubes/if_igb.ko" 2>/dev/null)" = "if_em.ko" ] && ok "valid ko symlink preserved" || no "valid ko symlink"
for bad_name_tgt in "bad1.ko:../evil.ko" "bad2.ko:/boot/kernel/if_em.ko" "bad3.ko:README" "bad4.ko:if_igb.ko"; do
	bn=${bad_name_tgt%%:*}; bt=${bad_name_tgt#*:}
	ln -s "$bt" "$T/in/root/boot/kernel.qubes/$bn"
	! sh "$H/build-kern-pkg.sh" "$T/in" "$T/out-bad" > "$T/build-bad" 2>&1 && ok "reject $bn -> $bt" || no "reject $bn -> $bt"
	rm -f "$T/in/root/boot/kernel.qubes/$bn"
done
hook() {
	awk -v h="$1:" '$1==h && $2=="<<EOS" {body=1; next} body && /^EOS$/ {exit} body' "$P.MANIFEST" > "$T/hook"
	[ -s "$T/hook" ] && PKG_ROOTDIR="$R" sh "$T/hook" > "$T/log" 2>&1
}
hook post-install && [ ! -e "$F" ] && ok "no opt-in" || no "no opt-in"
ln -s "$T/orig" "$M"
! hook post-install && ! hook pre-deinstall && [ ! -e "$F" ] && ok "linked marker refused" || no "linked marker"
rm "$M"
echo broken > "$M"
! hook post-install && [ ! -e "$F" ] && ok "bad marker" || no "bad marker"
echo hvm > "$M"; cp "$T/orig" "$F"
hook post-install && grep -Fxq "$k" "$F" && grep -Fxq 'console="comconsole"' "$F" && ok "remember hvm" || no remember
echo module > "$K/pf.ko"; echo hints > "$K/linker.hints"
hook pre-install || exit 1
hook pre-deinstall && grep -Fxq "$k" "$F" && ok "keep with prev" || no prev
# Valid relative same-directory .ko alias symlink survives save/check/restore; escaping symlink fails pre-install.
echo em-mod > "$K/if_em.ko"; ln -s if_em.ko "$K/if_igb.ko"; echo other-kernel > "$K/kernel"
hook pre-install && [ "$(readlink "$K.prev/if_igb.ko" 2>/dev/null)" = "if_em.ko" ] && ok "save preserves ko symlink" || no "save ko symlink"
hook pre-deinstall && grep -Fxq "$k" "$F" && ok "check accepts ko symlink" || no "check ko symlink"
rm -rf "$K" && mkdir "$K"
hook post-deinstall && [ "$(readlink "$K/if_igb.ko" 2>/dev/null)" = "if_em.ko" ] && ok "restore preserves ko symlink" || no "restore ko symlink"
ln -s ../evil.ko "$K/bad.ko"
! hook pre-install && ok "pre-install rejects escaping ko symlink" || no "pre-install escaping ko symlink"
rm -f "$K/bad.ko" "$K/if_igb.ko" "$K/if_em.ko" "$K.prev/if_igb.ko" "$K.prev/if_em.ko"
echo module > "$K/pf.ko"; echo hints > "$K/linker.hints"; echo fixture > "$K/kernel"; hook pre-install || exit 1
echo mismatched > "$K.prev/pf.ko"
hook pre-deinstall && ! grep -q kernel.qubes "$F" && ok "disable for mismatched module set" || no mismatch
hook post-install || exit 1
# 1c: post-deinstall rejects zero-byte prev
: > "$K.prev/kernel"; rm -f "$K/kernel"
! hook post-deinstall && [ ! -e "$K/kernel" ] && ok "post-deinstall rejects 0-byte prev" || no "post-deinstall 0-byte prev"
echo kernel > "$K/kernel"; rm "$K.prev/kernel"
# 1a: pre-deinstall with missing marker still strips loader.conf.local when prev absent
rm "$M"
hook pre-deinstall && ! grep -q kernel.qubes "$F" && grep -Fxq 'kernel="custom"' "$F" && [ ! -e "$M" ] &&
	ok "pre-deinstall without marker strips loader" || no "pre-deinstall no marker"
# Restore marker and re-test normal HVM/PVH/fallback paths
echo hvm > "$M"; cp "$T/orig" "$F"; hook post-install || exit 1
hook pre-deinstall && ! grep -q kernel.qubes "$F" && grep -qx hvm "$M" && ok "remove without prev" || no remove
echo pvh > "$M"; hook post-install && grep -Fxq 'console="efi"' "$F" && ok "remember pvh" || no "remember pvh"
rm "$HLP"
# M1: symlinked executable helper in place of qubes-fbsd-kernel must fail closed without executing
printf '#!/bin/sh\necho EXEC > "%s/pwned"\n' "$T" > "$T/evil-helper"
chmod +x "$T/evil-helper"
ln -s "$T/evil-helper" "$HLP"
! hook pre-deinstall && [ ! -e "$T/pwned" ] && grep -Fxq 'console="efi"' "$F" &&
	ok "pre-deinstall rejects symlinked executable helper" || no "pre-deinstall symlink helper"
rm -f "$HLP" "$T/evil-helper"
# 1b: disable --keep-mark warns and proceeds even if /var/backups cannot be written
mv "$R/var/backups" "$R/var/backups.saved" && : > "$R/var/backups"
hook pre-deinstall && ! grep -q kernel.qubes "$F" && grep -Fxq 'kernel="custom"' "$F" && grep -qx pvh "$M" &&
	grep -q 'WARNING: could not back up' "$T/log" && ok fallback-readonly-backup || no fallback
rm -f "$R/var/backups" && mv "$R/var/backups.saved" "$R/var/backups"
ln -s "$T/orig" "$SV"
cp "$F" "$T/clean"
! hook pre-deinstall && cmp -s "$T/clean" "$F" && ok "unsafe fallback refused" || no "unsafe fallback"
rm -f "$SV"
# 2b/2c/2d regressions on direct helper
cp "$H/files/usr/local/sbin/qubes-fbsd-kernel" "$HLP" || exit 1
rm -rf "$D" "$F"
( umask 077 && q enable hvm ) && [ "$(stat -f %Lp "$D")" = "755" ] && [ "$(stat -f %Lp "$M")" = "644" ] &&
	[ "$(stat -f %Lp "$SV")" = "600" ] && ok "umask 077 keeps /var/db/qubes 0755" || no umask
mv "$K/kernel" "$K/kernel.real" && ln -s "$T/orig" "$K/kernel"
q disable && ! grep -q kernel.qubes "$F" && ok "disable ignores symlink kernel" || no disable-symlink-k
rm -f "$K/kernel" && mv "$K/kernel.real" "$K/kernel"
rm -f "$F" "$SV" "$M"
q disable && [ ! -e "$F" ] && ok "disable without loader.conf.local leaves it absent" || no disable-no-loader
run_mode() { q "$@"; }
# Exercise the real switch under a signal after each published file.
echo 'console="old"' > "$F"
run_mode enable pvh && echo 'console="new"' >> "$F" && run_mode disable &&
	[ "$(grep '^console=' "$F" | tail -1)" = 'console="new"' ] && ok "newer console wins on disable" || no precedence
mv "$R/boot" "$R/actual"; ln -s actual "$R/boot"
if run_mode enable hvm; then no "symlink boot"; else ok "symlink boot refused"; fi
rm "$R/boot"; mv "$R/actual" "$R/boot"
mkdir -p "$R/stubs"
cat > "$R/stubs/mv" <<'MV'
#!/bin/sh
for dest; do :; done
"$REAL_MV" "$@" || exit 1
if [ "$dest" = "$INTERRUPT" ] && mkdir "$QUBES_ROOT/fired" 2>/dev/null; then
	kill -"$SIGNAL" "$PPID"
fi
MV
chmod +x "$R/stubs/mv"
REAL_MV=$(command -v mv); export REAL_MV
run_mode enable hvm || exit 1
cp "$F" "$R/before"; cp "$SV" "$R/saved"
for INTERRUPT in "$M" "$SV" "$F"; do
	for SIGNAL in TERM KILL; do
		export INTERRUPT SIGNAL
		rm -rf "$R/fired"
		if PATH="$R/stubs:$PATH" run_mode enable pvh || [ ! -d "$R/fired" ]; then
			no "fault injection $SIGNAL $INTERRUPT"
			continue
		fi
		if [ "$SIGNAL" = KILL ]; then
			# A fresh invocation recovers the journal before rendering.
			run_mode enable hvm || exit 1
		fi
		cmp -s "$F" "$R/before" && cmp -s "$SV" "$R/saved" && grep -qx hvm "$M" &&
			ok "$SIGNAL at ${INTERRUPT##*/}" || no "$SIGNAL at ${INTERRUPT##*/}"
	done
done
INTERRUPT=$F; SIGNAL=TERM
rm -rf "$R/fired"
! PATH="$R/stubs:$PATH" run_mode disable && [ -d "$R/fired" ] &&
	cmp -s "$F" "$R/before" && cmp -s "$SV" "$R/saved" && grep -qx hvm "$M" &&
	ok "interrupted disable restores enabled state" || no "interrupted disable"
run_mode disable && [ "$(grep '^console=' "$F" | tail -1)" = 'console="new"' ] &&
	ok "console survives interrupted switches" || no "lost console"
# Verify that the second writer cannot enter the rename sequence early.
cat > "$R/stubs/mv" <<'MV'
#!/bin/sh
for dest; do :; done
if [ "$dest" = "$MARKER" ]; then
	if mkdir "$QUBES_ROOT/first" 2>/dev/null; then
		sleep 1
		touch "$QUBES_ROOT/released"
	elif [ ! -f "$QUBES_ROOT/released" ]; then
		touch "$QUBES_ROOT/overlap"
	fi
fi
exec "$REAL_MV" "$@"
MV
export MARKER=$M
PATH="$R/stubs:$PATH" run_mode enable hvm & one=$!
PATH="$R/stubs:$PATH" run_mode enable pvh & two=$!
wait "$one" && wait "$two" && [ -f "$R/released" ] && [ ! -e "$R/overlap" ] &&
	ok "mode changes serialized" || no "overlapping mode changes"
echo "TEST-FBSD-KERNEL-MODES: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
