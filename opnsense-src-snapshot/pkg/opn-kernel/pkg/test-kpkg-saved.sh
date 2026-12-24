#!/bin/sh
# test-kpkg-saved.sh OLD NEW (2026-12-13; 26.7.11_2): qubes-opn-kernel keeps the lines enable moves out and disable puts them
# back (when a prior kernel="kernel.2611r" was moved out by enable and disable restores it instead of leaving
# an unpatched /boot/kernel active). Empty roots (pkg -r add -M; the agent dependency is not needed: 'netvm' only
# warns). QUBES_VIRT_MODE=pvh through the test hook (T/.qubes-test-hooks) so the HVM guard does not refuse. OLD and NEW both carry the
# new script (OLD is the fixture labelled below NEW). Cases:
#  A  kernel="kernel.2611r" + module_path in loader.conf.local: enable -> saved file root 0600 with exactly those two lines;
#     disable -> they are back (same lines as before, no kernel.pvh), saved file gone, status says what boots
#  B  nothing set: enable -> saved file empty; disable -> loader.conf.local byte-identical to the start
#  C  enable / enable / enable pvh / disable: the second enable keeps the saved originals (never its own block lines); enable pvh adds
#     only the console line it moved out for the first time; disable puts back the originals + console; then enable / disable again
#  D  a stray kernel.pvh line outside the block is never saved (and stays out after disable)
#  E  deinstall after enable puts the 2611r lines back (pre-deinstall), kernel gone
#  F  upgrade OLD -> NEW while enabled: still enabled, saved originals kept through the upgrade (old pre-deinstall puts them back,
#     new post-install moves them out and saves them again); disable after the upgrade -> 2611r back
# Last line: TEST-KPKG-SAVED: n pass, m fail.
# 26.7.11_4 (2026-12-16): plain 'enable' now picks the mode the qube runs (here pvh through the hook). The cases that need
# the HVM-mode block (C: kernel/module_path only, then 'enable pvh' adds the console line; G10b: a remembered hvm choice; G18c2: the
# marker rolled back to hvm) say 'enable hvm', which is what plain 'enable' did on a PVH qube before.
set -u
OLD=$(realpath "${1:?OLD}") || exit 1; NEW=$(realpath "${2:?NEW}") || exit 1; export ASSUME_ALWAYS_YES=yes
REAL_GREP=$(command -v grep) || exit 1
REAL_AWK=$(command -v awk) || exit 1
REAL_MV=$(command -v mv) || exit 1
REAL_RM=$(command -v rm) || exit 1
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
K1='kernel="kernel.2611r"'; M1='module_path="/boot/kernel.2611r;/boot/modules"'; HI='hint.foo.0.at="bar"'; MR='vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano"'
clean_t() { [ -n "${T:-}" ] && [ "$T" != / ] && rm -rf "$T"; }
script_sh() { pkg info -F "$NEW" -R --raw-format ucl | awk -v k="$1" '$0 ~ "^[[:space:]]*" k "[[:space:]]*= *<<EOD"{s=1;next} s&&/^EOD/{s=0} s' | sed 's/%25/%/g'; }
mk() { T=$(mktemp -d "${TMPDIR:-/tmp}/ks.XXXXXX") && [ -n "$T" ] && [ -d "$T" ] || { echo "FAIL mktemp" >&2; exit 1; }
	F="$T/boot/loader.conf.local"; H="$T/usr/local/sbin/qubes-opn-kernel"; SV="$T/var/db/qubes/opn-kernel.saved"
	mkdir -p "$T/boot" "$T/var/db" && touch "$T/.qubes-test-hooks" && printf '%s\n' "$@" > "$F" && cp -p "$F" "$T/orig" || { echo "FAIL setup $T" >&2; clean_t; exit 1; }
	pkg -r "$T" add -M "${PK:-$NEW}" > "$T/pkg.err" 2>&1 && [ -x "$H" ] || { no "install into $T ($(tr '\n' '|' < "$T/pkg.err"))"; return 1; }; }
q() { env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" "$@" > "$T/out" 2>&1; }
same() { [ "$(grep -v '^#' "$1" | grep . | sort)" = "$(grep -v '^#' "$2" | grep . | sort)" ]; }
same_order() { [ "$(grep -v '^#' "$1" | grep .)" = "$(grep -v '^#' "$2" | grep .)" ]; }
lines() { tr '\n' '|' < "$1"; }

# A
mk "$K1" "$M1" "$HI"
cmp -s "$F" "$T/orig" && ok "A install: loader.conf.local unchanged" || no "A install changed: $(lines "$F")"
q enable; r=$?
[ $r = 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && ! grep -qxF "$K1" "$F" && ! grep -qxF "$M1" "$F" && grep -qxF "$HI" "$F" && ok "A enable: block in, 2611r lines moved out, other keys kept" || no "A enable rc $r: $(lines "$F")"
[ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s' "$K1" "$M1")" ] && [ "$(stat -f '%Lp %Su' "$SV")" = "600 root" ] && ok "A saved file: exactly the 2 moved lines, root 0600" || no "A saved: $(lines "$SV" 2>/dev/null) $(stat -f '%Lp %Su' "$SV" 2>/dev/null)"
q status; grep -qF "$K1" "$T/out" && ok "A status shows the saved lines" || no "A status: $(lines "$T/out")"
q disable; r=$?
[ $r = 0 ] && same "$F" "$T/orig" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && grep -q 'kernel set before enable boots.*kernel.2611r' "$T/out" && ok "A disable: 2611r lines back (same lines as before), no kernel.pvh, saved file gone" || no "A disable rc $r: $(lines "$F") / $(lines "$T/out")"
clean_t

# B
mk "$HI" "$MR"
q enable; [ -f "$SV" ] && [ ! -s "$SV" ] && ok "B enable with nothing set: saved file empty" || no "B saved: $(lines "$SV" 2>/dev/null)"
q disable; cmp -s "$F" "$T/orig" && [ ! -e "$SV" ] && grep -q "image's /boot/kernel boots" "$T/out" && ok "B disable: loader.conf.local byte-identical to the start" || no "B disable: $(lines "$F") / $(lines "$T/out")"
clean_t

# C
mk "$K1" "$M1" 'console="comconsole,vidconsole"' "$HI"
q enable hvm; s1=$(cat "$SV")
q enable hvm; [ "$(cat "$SV")" = "$s1" ] && [ "$(grep -c '^# >>> qubes-vm-kernel-opnsense' "$F")" = 1 ] && ! grep -q 'kernel\.pvh' "$SV" && ok "C enable twice: saved originals unchanged, one block" || no "C enable twice: $(lines "$SV")"
q enable pvh; [ "$(cat "$SV")" = "$(printf '%s\n%s\n%s' "$K1" "$M1" 'console="comconsole,vidconsole"')" ] && grep -qx 'console="efi"' "$F" && ok "C enable pvh while enabled: originals kept, console line added once" || no "C enable pvh: $(lines "$SV")"
q disable; same "$F" "$T/orig" && ! grep -q 'kernel\.pvh\|console="efi"' "$F" && [ ! -e "$SV" ] && ok "C disable: originals + console back" || no "C disable: $(lines "$F")"
q enable hvm; q disable; same "$F" "$T/orig" && [ ! -e "$SV" ] && [ "$(grep -cxF "$K1" "$F")" = 1 ] && ok "C enable/disable again: same lines, no duplicates" || no "C second round: $(lines "$F")"
clean_t

# D
mk "$K1" 'module_path="/boot/kernel.pvh;/boot/modules"' "$HI"
q enable; [ "$(cat "$SV")" = "$K1" ] && ok "D stray kernel.pvh module_path not saved" || no "D saved: $(lines "$SV")"
q disable; grep -qxF "$K1" "$F" && ! grep -q 'kernel\.pvh' "$F" && ok "D disable: 2611r back, no kernel.pvh line" || no "D disable: $(lines "$F")"
clean_t

# E
mk "$K1" "$M1" "$HI"
q enable; pkg -r "$T" delete -y qubes-vm-kernel-opnsense > "$T/out" 2>&1
[ ! -e "$T/boot/kernel.pvh/kernel" ] && same "$F" "$T/orig" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && ok "E deinstall after enable: 2611r lines back, kernel gone" || no "E deinstall: $(lines "$F") / $(tail -3 "$T/out" | tr '\n' '|')"
clean_t

# F
PK="$OLD" mk "$K1" "$M1" "$HI"
q enable; v0=$(pkg -r "$T" query %v qubes-vm-kernel-opnsense)
env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh pkg -r "$T" add -M "$NEW" > "$T/out" 2>&1
[ "$(pkg -r "$T" query %v qubes-vm-kernel-opnsense)" = "$(pkg query -F "$NEW" %v)" ] && grep -qx 'kernel="kernel.pvh"' "$F" && ok "F upgrade $v0 -> $(pkg query -F "$NEW" %v) while enabled: still enabled" || no "F upgrade: $(lines "$F") / $(tail -3 "$T/out" | tr '\n' '|')"
[ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s' "$K1" "$M1")" ] && ok "F saved originals kept through the upgrade" || no "F saved after upgrade: $(lines "$SV" 2>/dev/null)"
q disable; same "$F" "$T/orig" && [ ! -e "$SV" ] && ok "F disable after the upgrade: 2611r back" || no "F disable: $(lines "$F")"
clean_t

# G failure paths (real pkg delete recovery + syntax variants + enable/disable/post-install checks)
# G1a: enabled + non-executable helper -> real pkg delete deletes kernel AND inline fallback restores loader.conf.local
mk "$K1" "$M1" "$HI"; q enable
chmod 000 "$H"
pkg -r "$T" delete -y qubes-vm-kernel-opnsense > "$T/g1a.out" 2>&1; g1arc=$?
[ ! -e "$T/boot/kernel.pvh/kernel" ] && same "$F" "$T/orig" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && grep -qF "restored loader.conf.local via inline fallback" "$T/g1a.out" && ok "G1a real pkg delete with non-executable helper restores loader via inline fallback" || no "G1a rc=$g1arc $(lines "$F") / $(lines "$T/g1a.out")"
chmod 755 "$H" 2>/dev/null || true; clean_t

# G1b: enabled + backup dir blocked by file -> real pkg delete warns and still restores loader.conf.local (--keep-mark)
mk "$K1" "$M1" "$HI"; q enable
rm -rf "$T/var/backups" && touch "$T/var/backups"
pkg -r "$T" delete -y qubes-vm-kernel-opnsense > "$T/g1b.out" 2>&1; g1brc=$?
[ ! -e "$T/boot/kernel.pvh/kernel" ] && same "$F" "$T/orig" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && grep -qF "WARNING: could not back up" "$T/g1b.out" && ok "G1b real pkg delete with blocked backup dir warns and restores loader" || no "G1b rc=$g1brc $(lines "$F") / $(lines "$T/g1b.out")"
clean_t

# G1c: enabled + helper non-executable + unwritable staging path -> extracted pre-deinstall fails critically
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"
chmod 000 "$H"; mkdir -p "$F.qtmp"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g1c.out" 2>&1; g1crc=$?
[ $g1crc -ne 0 ] && cmp -s "$F" "$T/after_en" && [ -e "$SV" ] && grep -qF "CRITICAL: FAILED to restore loader.conf.local" "$T/g1c.out" && ok "G1c hard staging failure fails pre-deinstall critically" || no "G1c rc=$g1crc $(lines "$T/g1c.out")"
rmdir "$F.qtmp" 2>/dev/null || true; chmod 755 "$H" 2>/dev/null || true; clean_t

# G2: manual disable (without --keep-mark) + backup dir blocked by file -> disable fails, loader.conf.local and saved intact
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"
rm -rf "$T/var/backups" && touch "$T/var/backups"
q disable; g2rc=$?
[ $g2rc -ne 0 ] && grep -q 'kernel="kernel\.pvh"' "$F" && [ -e "$SV" ] && cmp -s "$F" "$T/after_en" && ok "G2 manual disable backup failure fails and leaves loader/saved intact" || no "G2 rc=$g2rc $(lines "$F")"
clean_t

# G3: enabled + stub awk failing on .qtmp (filter_non_pvh) -> disable fails, cleans temp files, leaves loader/saved intact
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *.qtmp) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$REAL_AWK" > "$T/stub/awk"
chmod 755 "$T/stub/awk"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable > "$T/g3.out" 2>&1; g3rc=$?
[ $g3rc -ne 0 ] && cmp -s "$F" "$T/after_en" && [ -e "$SV" ] && [ ! -e "$F.qtmp" ] && [ ! -e "$F.qtmp2" ] && [ ! -e "$F.qmoved" ] && ok "G3 awk filter rc=2 fails disable and cleans temp files" || no "G3 rc=$g3rc $(ls -a "$T/boot")"
clean_t

# G4: enabled + stub mv exiting 1 -> disable fails, cleans temp files, leaves loader/saved intact
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"
mkdir -p "$T/stub"; printf '#!/bin/sh\nexit 1\n' > "$T/stub/mv"; chmod 755 "$T/stub/mv"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable > "$T/g4.out" 2>&1; g4rc=$?
[ $g4rc -ne 0 ] && cmp -s "$F" "$T/after_en" && [ -e "$SV" ] && [ ! -e "$F.qtmp" ] && [ ! -e "$F.qtmp2" ] && [ ! -e "$F.qmoved" ] && ok "G4 mv rc=1 fails disable and cleans temp files" || no "G4 rc=$g4rc $(ls -a "$T/boot")"
clean_t

# G5: not enabled + helper removed -> extracted pre-deinstall exits 0
mk "$HI" "$MR"; rm -f "$H"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g5.out" 2>&1; g5rc=$?
[ $g5rc -eq 0 ] && cmp -s "$F" "$T/orig" && ok "G5 missing helper when not enabled passes pre-deinstall" || no "G5 rc=$g5rc $(lines "$T/g5.out")"
clean_t

# G6: OPNsense config.lua escapes/quotes/# handling: kernel="kernel\.pvh", module_path="/boot/local#1;/boot/kernel.pvh", comments & .prev preserved
KC='kernel = "kernel.2611r" # formerly kernel.pvh'
MP='module_path = "/boot/kernel.pvh.prev;/boot/modules"'
CM='# kernel="kernel.pvh"'
TR='module_path="/boot/kernel" # kernel.pvh'
g6arc=1
if mk 'kernel = "kernel.pvh"' 'kernel=kernel.pvh' 'kernel="kernel\.pvh"' 'module_path="/boot/local#1;/boot/kernel.pvh"' 'module_path = /boot/kernel.pvh;/boot/modules' "$CM" "$KC" "$MP" "$TR" "$HI"; then
	rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
	( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g6a.out" 2>&1; g6arc=$?
fi
g6aok=0
[ $g6arc -eq 0 ] && ! grep -q 'local#1' "$F" && ! grep -q 'kernel\\\.pvh' "$F" && ! grep -q '/boot/kernel\.pvh;' "$F" && \
	! grep -q 'kernel = "kernel\.pvh"' "$F" && ! grep -qx 'kernel=kernel.pvh' "$F" && \
	grep -qxF "$CM" "$F" && grep -qxF "$KC" "$F" && grep -qxF "$MP" "$F" && grep -qxF "$TR" "$F" && grep -qxF "$HI" "$F" && g6aok=1
clean_t
g6brc=1; g6bok=0
if mk "$KC" "$MP" "$CM" "$HI" 'kernel="kernel\.pvh"'; then
	q enable && grep -qxF "$KC" "$SV" && grep -qxF "$MP" "$SV" && ! grep -q 'kernel\\\.pvh' "$SV" && q disable; g6brc=$?
	[ $g6brc -eq 0 ] && grep -qxF "$KC" "$F" && grep -qxF "$MP" "$F" && grep -qxF "$CM" "$F" && ! grep -q 'kernel\\\.pvh' "$F" && g6bok=1
fi
clean_t
[ $g6aok = 1 ] && [ $g6bok = 1 ] && ok "G6 OPNsense syntax escapes/quotes stripped while comments and .prev originals preserved" || no "G6 a=$g6aok(rc=$g6arc) b=$g6bok(rc=$g6brc)"

# G7: enable failure paths: awk filter fail (G7a), dedup grep fail (G7b), and unchecked block lookup fail (G7c)
mk "$K1" "$M1" "$HI"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *.qmoved) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$REAL_AWK" > "$T/stub/awk"
chmod 755 "$T/stub/awk"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable > "$T/g7a.out" 2>&1; g7arc=$?
[ $g7arc -ne 0 ] && cmp -s "$F" "$T/orig" && [ ! -e "$SV" ] && [ ! -e "$F.qtmp" ] && [ ! -e "$F.qmoved" ] && [ ! -e "$F.qmoved2" ] && [ ! -e "$SV.qtmp" ] && ok "G7a enable awk filter failure leaves loader and saved absent with clean temp state" || no "G7a rc=$g7arc $(ls -a "$T/boot")"
clean_t
mk "$K1" "$M1" "$HI"; q enable; cp -p "$SV" "$T/sv_orig"
printf '%s\n' "$K1" >> "$F" && cp -p "$F" "$T/after_en2"
mkdir -p "$T/stub"
printf '#!/bin/sh\ncase "$*" in *".saved.qtmp"*) exit 2 ;; esac\nexec "%s" "$@"\n' "$REAL_GREP" > "$T/stub/grep"
chmod 755 "$T/stub/grep"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable > "$T/g7b.out" 2>&1; g7brc=$?
[ $g7brc -ne 0 ] && cmp -s "$F" "$T/after_en2" && cmp -s "$SV" "$T/sv_orig" && [ ! -e "$F.qtmp" ] && [ ! -e "$F.qmoved" ] && [ ! -e "$F.qmoved2" ] && [ ! -e "$SV.qtmp" ] && [ ! -e "$SV.qbak" ] && ok "G7b enable dedup grep failure leaves loader and saved intact with clean temp state" || no "G7b rc=$g7brc $(ls -a "$T/boot" "$T/var/db/qubes")"
clean_t
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
mkdir -p "$T/stub"
printf '#!/bin/sh\ncase "$*" in *"/boot/loader.conf.local"*) exit 2 ;; esac\nexec "%s" "$@"\n' "$REAL_AWK" > "$T/stub/awk"
chmod 755 "$T/stub/awk"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable > "$T/g7c.out" 2>&1; g7crc=$?
[ $g7crc -ne 0 ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && grep -qF "FAILED to inspect" "$T/g7c.out" && ok "G7c enable block-marker awk failure aborts before touching saved originals" || no "G7c rc=$g7crc $(lines "$T/g7c.out")"
clean_t

# G8: disable with stub chmod exiting 1 -> fails before replacing loader.conf.local, keeps saved intact
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
mkdir -p "$T/stub"; printf '#!/bin/sh\nexit 1\n' > "$T/stub/chmod"; chmod 755 "$T/stub/chmod"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable > "$T/g8.out" 2>&1; g8rc=$?
[ $g8rc -ne 0 ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && [ ! -e "$F.qtmp" ] && [ ! -e "$F.qtmp2" ] && [ ! -e "$F.qmoved" ] && ok "G8 disable chmod failure fails before replacing loader and keeps saved intact" || no "G8 rc=$g8rc $(ls -a "$T/boot")"
clean_t

# G9: rollback failure keeps the journal intact and reports its location
mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
journal=$T/var/db/qubes/opn-kernel.pending
echo 'kernel="added"' >> "$F"; cp -p "$F" "$T/after_en"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */loader.conf.local|*/restore) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_MV" > "$T/stub/mv"
chmod 755 "$T/stub/mv"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable > "$T/g9.out" 2>&1; g9rc=$?
[ $g9rc -ne 0 ] && cmp -s "$F" "$T/after_en" && cmp -s "$journal/opn-kernel.saved" "$T/sv_orig" &&
	grep -qF "recovery copy kept at $journal" "$T/g9.out" && q disable && [ ! -e "$journal" ] &&
	[ "$(grep -c '^kernel="added"$' "$F")" = 1 ] && ok "G9 failed rollback preserves a recoverable journal" || no "G9 rc=$g9rc $(lines "$T/g9.out")"
clean_t

# G10: post-install failure propagation on remembered pvh mode and non-refusal hvm error
mk "$K1" "$M1" "$HI"; q enable pvh
env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable --keep-mark > /dev/null 2>&1
rm -rf "$T/var/backups" && touch "$T/var/backups"
script_sh post-install > "$T/post.sh"
( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" ) > "$T/g10a.out" 2>&1; g10arc=$?
g10aok=0; [ $g10arc -ne 0 ] && grep -qF "FAILED to re-enable (pvh)" "$T/g10a.out" && g10aok=1
clean_t
mk "$K1" "$M1" "$HI"; q enable hvm
env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable --keep-mark > /dev/null 2>&1
rm -rf "$T/var/backups" && touch "$T/var/backups"
script_sh post-install > "$T/post.sh"
( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" ) > "$T/g10b.out" 2>&1; g10brc=$?
[ $g10aok = 1 ] && [ $g10brc -ne 0 ] && grep -qF "FAILED to re-enable (hvm) rc=1" "$T/g10b.out" && ok "G10 post-install propagates pvh and hvm re-enable failures" || no "G10 a=$g10aok($g10arc) b=$g10brc $([ -f "$T/g10b.out" ] && lines "$T/g10b.out")"
clean_t

# G11: CRLF loader endings -> both filters strip kernel=kernel.pvh\r\n, CRLF active block keeps originals across re-enable
mk "$K1" "$M1" "$HI"; q enable
printf '%s\r\n' 'kernel=kernel.pvh' "$HI" > "$F"; rm -f "$T/var/db/qubes/opn-kernel.enabled" "$SV"
q disable; g11arc=$?
g11aok=0; [ $g11arc -eq 0 ] && ! grep -q 'kernel\.pvh' "$F" && grep -qF "$HI" "$F" && g11aok=1
clean_t
mk "$HI"; rm -f "$H"; printf '%s\r\n' 'kernel=kernel.pvh' "$HI" > "$F"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g11b.out" 2>&1; g11brc=$?
g11bok=0; [ $g11brc -eq 0 ] && ! grep -q 'kernel\.pvh' "$F" && grep -qF "$HI" "$F" && g11bok=1
clean_t
mk "$K1" "$M1" "$HI"; q enable
awk '{ printf "%s\r\n", $0 }' "$F" > "$F.crlf" && mv "$F.crlf" "$F"
q enable pvh && q disable; g11crc=$?
g11cok=0; [ $g11crc -eq 0 ] && grep -qxF "$K1" "$F" && grep -qxF "$M1" "$F" && ! grep -q 'kernel\.pvh' "$F" && g11cok=1
clean_t
[ $g11aok = 1 ] && [ $g11bok = 1 ] && [ $g11cok = 1 ] && ok "G11 CRLF loader lines stripped cleanly and CRLF active block preserves originals" || no "G11 a=$g11aok b=$g11bok c=$g11cok"

# G12: marker prefix comment (# >>> qubes-vm-kernel-opnsense maintenance notes), CRLF block, and unmatched exact opener never lose settings
MN='# >>> qubes-vm-kernel-opnsense maintenance notes'
mk "$MN" "$K1" "$MR"; rm -f "$H"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g12a.out" 2>&1; g12arc=$?
g12aok=0; [ $g12arc -eq 0 ] && cmp -s "$F" "$T/orig" && g12aok=1
clean_t
mk "$K1" "$HI"; q enable; printf '%s\n' "$MR" >> "$F"
awk '{ printf "%s\r\n", $0 }' "$F" > "$F.crlf" && mv "$F.crlf" "$F"
rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g12b.out" 2>&1; g12brc=$?
g12bok=0; [ $g12brc -eq 0 ] && ! grep -q 'kernel\.pvh' "$F" && grep -qF "$K1" "$F" && grep -qF "$MR" "$F" && grep -qF "$HI" "$F" && g12bok=1
clean_t
OB='# >>> qubes-vm-kernel-opnsense (qubes-opn-kernel enable; remove with qubes-opn-kernel disable)'
mk "$OB" "$K1" 'kernel="kernel.pvh"' "$MR"; rm -f "$H"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g12c.out" 2>&1; g12crc=$?
g12cok=0; [ $g12crc -eq 0 ] && grep -qxF "$OB" "$F" && grep -qxF "$K1" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && g12cok=1
clean_t
[ $g12aok = 1 ] && [ $g12bok = 1 ] && [ $g12cok = 1 ] && ok "G12 marker prefix comments, CRLF blocks, and unmatched opener preserve unrelated settings" || no "G12 a=$g12aok b=$g12bok c=$g12cok"

# G13: legacy poisoned saved file containing kernel="kernel\.pvh" filtered by both disable and inline fallback
mk "$K1" "$HI"; q enable
printf '%s\n%s\n' 'kernel="kernel\.pvh"' "$K1" > "$SV"
q disable; g13arc=$?
g13aok=0; [ $g13arc -eq 0 ] && grep -qxF "$K1" "$F" && ! grep -q 'kernel\\\.pvh' "$F" && ! grep -q 'kernel\.pvh' "$F" && g13aok=1
clean_t
mk "$K1" "$HI"; q enable
printf '%s\n%s\n' 'kernel="kernel\.pvh"' "$K1" > "$SV"
rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g13b.out" 2>&1; g13brc=$?
g13bok=0; [ $g13brc -eq 0 ] && grep -qxF "$K1" "$F" && ! grep -q 'kernel\\\.pvh' "$F" && ! grep -q 'kernel\.pvh' "$F" && g13bok=1
clean_t
[ $g13aok = 1 ] && [ $g13bok = 1 ] && ok "G13 legacy poisoned kernel.pvh entry in saved state filtered on restore" || no "G13 a=$g13aok b=$g13bok"

# G14: stale .qtmp present when loader.conf.local is absent -> inline fallback ignores stale .qtmp and restores only saved console
mk 'console="comconsole"'
q enable pvh
cp -p "$F" "$F.qtmp"
rm -f "$F" "$H"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g14.out" 2>&1; g14rc=$?
[ $g14rc -eq 0 ] && ! grep -q 'kernel\.pvh' "$F" && grep -qx 'console="comconsole"' "$F" && [ ! -e "$F.qtmp" ] && ok "G14 stale .qtmp discarded when loader absent and console line restored cleanly" || no "G14 rc=$g14rc $([ -f "$F" ] && lines "$F")"
clean_t

# G15: initial enable preserves exact ordering and multiplicity so effective kernel winner stays unchanged
mk "$HI" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"'
q enable
g15sv=0; [ "$(cat "$SV")" = "$(printf '%s\n%s\n%s' 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"')" ] && g15sv=1
q disable; g15rc=$?
[ $g15sv = 1 ] && [ $g15rc -eq 0 ] && same_order "$F" "$T/orig" && [ "$(grep -c '^kernel=' "$F")" -eq 3 ] && [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ] && ok "G15 exact ordering and multiplicity of repeated kernel keys preserved" || no "G15 sv=$g15sv rc=$g15rc restored=$(lines "$F")"
clean_t

# G16: unmatched exact opener preserves intervening settings, status=no, and exact repeated-key winner across disable and inline fallback
OB='# >>> qubes-vm-kernel-opnsense (qubes-opn-kernel enable; remove with qubes-opn-kernel disable)'
mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR"
g16aok=0
q status; g16st=$?
if [ $g16st -eq 0 ] && grep -qx 'enabled: no' "$T/out" && q enable; then
	if [ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s\n%s' 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"')" ] && q disable; then
		if grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ "$(grep '^kernel=' "$F")" = "$(grep '^kernel=' "$T/orig")" ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ] && [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ]; then
			g16aok=1
		fi
	fi
fi
clean_t
mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR"
g16bok=0
if q enable; then
	rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
	( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g16b.out" 2>&1; g16brc=$?
	if [ $g16brc -eq 0 ] && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && [ "$(grep '^kernel=' "$F")" = "$(grep '^kernel=' "$T/orig")" ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ] && [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ]; then
		g16bok=1
	fi
fi
clean_t
[ $g16aok = 1 ] && [ $g16bok = 1 ] && ok "G16 unmatched opener preserves intervening settings and effective kernel winner" || no "G16 a=$g16aok b=$g16bok"

# G17: normalized path equivalence (//, /./, /../) stripped while /boot/kernel.pvh/../kernel and .prev preserved
B1='kernel="/boot//kernel.pvh"'
B2='module_path="/boot/./kernel.pvh;/boot/modules"'
B3='kernel="/boot/other/../kernel.pvh"'
B4='module_path="./kernel.pvh/kernel;/boot/modules"'
LK='kernel="/boot/kernel.pvh/../kernel"'
LM='module_path="/boot/kernel.pvh.prev;/boot/modules"'
mk "$B1" "$B2" "$B3" "$B4" "$LK" "$LM" "$K1" "$HI"
g17aok=0
if q enable; then
	if ! grep -qF "$B1" "$SV" && ! grep -qF "$B2" "$SV" && ! grep -qF "$B3" "$SV" && ! grep -qF "$B4" "$SV" && grep -qxF "$LK" "$SV" && grep -qxF "$LM" "$SV" && grep -qxF "$K1" "$SV"; then
		if q disable && ! grep -qF "$B1" "$F" && ! grep -qF "$B2" "$F" && ! grep -qF "$B3" "$F" && ! grep -qF "$B4" "$F" && ! grep -qx 'kernel="kernel\.pvh"' "$F" && grep -qxF "$LK" "$F" && grep -qxF "$LM" "$F" && grep -qxF "$K1" "$F" && grep -qxF "$HI" "$F"; then
			g17aok=1
		fi
	fi
fi
clean_t
mk "$B1" "$B2" "$B3" "$B4" "$LK" "$LM" "$HI"
g17bok=0
if q enable; then
	printf '%s\n%s\n%s\n%s\n' "$B1" "$B2" "$B3" "$B4" >> "$F"
	printf '%s\n%s\n%s\n%s\n' "$B1" "$LK" "$LM" "$K1" > "$SV"
	rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
	( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g17b.out" 2>&1; g17brc=$?
	if [ $g17brc -eq 0 ] && [ ! -e "$SV" ] && ! grep -qx 'kernel="kernel\.pvh"' "$F" && ! grep -qF "$B1" "$F" && ! grep -qF "$B2" "$F" && ! grep -qF "$B3" "$F" && ! grep -qF "$B4" "$F" && grep -qxF "$LK" "$F" && grep -qxF "$LM" "$F" && grep -qxF "$K1" "$F" && grep -qxF "$HI" "$F"; then
		g17bok=1
	fi
fi
clean_t
[ $g17aok = 1 ] && [ $g17bok = 1 ] && ok "G17 normalized kernel.pvh path variants stripped while non-matching paths preserved" || no "G17 a=$g17aok b=$g17bok"

# G18: directory destinations fail closed, atomic $M rollback succeeds, and early disable clears stale .qsv
mk "$K1" "$HI"; mkdir -p "$SV"
q enable; g18arc=$?
g18aok=0; [ $g18arc -ne 0 ] && cmp -s "$F" "$T/orig" && [ -d "$SV" ] && [ ! -e "$SV/opn-kernel.saved.qtmp" ] && [ ! -e "$T/var/db/qubes/opn-kernel.enabled" ] && g18aok=1
clean_t

mk "$K1" "$M1" "$HI"; q enable; cp -p "$SV" "$T/sv_orig"; rm -f "$F" && mkdir -p "$F"
q disable; g18b1rc=$?
g18b1ok=0; [ $g18b1rc -ne 0 ] && cmp -s "$SV" "$T/sv_orig" && [ -d "$F" ] && [ ! -e "$F/loader.conf.local.qtmp" ] && g18b1ok=1
clean_t
mk "$K1" "$M1" "$HI"; q enable; cp -p "$SV" "$T/sv_orig"; rm -f "$F" "$H" && mkdir -p "$F"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g18b2.out" 2>&1; g18b2rc=$?
g18b2ok=0; [ $g18b2rc -ne 0 ] && cmp -s "$SV" "$T/sv_orig" && [ -d "$F" ] && [ ! -e "$F/loader.conf.local.qtmp" ] && g18b2ok=1
clean_t

mk "$K1" "$HI"; mkdir -p "$T/var/db/qubes/opn-kernel.enabled"
q enable pvh; g18c1rc=$?
g18c1ok=0; [ $g18c1rc -ne 0 ] && cmp -s "$F" "$T/orig" && [ ! -e "$SV" ] && [ -d "$T/var/db/qubes/opn-kernel.enabled" ] && g18c1ok=1
clean_t
mk "$K1" "$HI"; q enable hvm; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */loader.conf.local) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_MV" > "$T/stub/mv"
chmod 755 "$T/stub/mv"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable pvh > "$T/g18c2.out" 2>&1; g18c2rc=$?
g18c2ok=0; [ $g18c2rc -ne 0 ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && [ "$(cat "$T/var/db/qubes/opn-kernel.enabled" 2>/dev/null)" = "hvm" ] && [ ! -e "$SV.qbak" ] && [ ! -e "$T/var/db/qubes/opn-kernel.enabled.qbak" ] && [ ! -e "$T/var/db/qubes/opn-kernel.enabled.qtmp" ] && [ ! -e "$F.qtmp" ] && g18c2ok=1
clean_t

mk "$K1" "$M1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
echo stale > "$F.qsv"; mkdir -p "$F.qtmp"
q disable; g18drc=$?
g18dok=0; [ $g18drc -ne 0 ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && [ ! -e "$F.qsv" ] && [ -d "$F.qtmp" ] && g18dok=1
clean_t
[ $g18aok = 1 ] && [ $g18b1ok = 1 ] && [ $g18b2ok = 1 ] && [ $g18c1ok = 1 ] && [ $g18c2ok = 1 ] && [ $g18dok = 1 ] && ok "G18 directory destinations fail closed, atomic marker rollback works, and stale .qsv cleared" || no "G18 a=$g18aok b1=$g18b1ok b2=$g18b2ok c1=$g18c1ok c2=$g18c2ok d=$g18dok"

# G19: repeated opener + complete block preserves winner even with pre-existing $SV; unclosed opener with recovery state refuses re-enable
OB='# >>> qubes-vm-kernel-opnsense (qubes-opn-kernel enable; remove with qubes-opn-kernel disable)'
CB='# <<< qubes-vm-kernel-opnsense'
mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR" "$OB" 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"' "$CB"
g19a1ok=0
if q enable && q disable; then
	if grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ]; then
		g19a1ok=1
	fi
fi
clean_t
mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR" "$OB" 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"' "$CB"
mkdir -p "$T/var/db/qubes" && printf '%s\n' 'kernel="kernel.2611r"' > "$SV" && chmod 600 "$SV"
g19a2ok=0
if q enable; then
	rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
	( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g19a2.out" 2>&1; g19a2rc=$?
	if [ $g19a2rc -eq 0 ] && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ]; then
		g19a2ok=1
	fi
fi
clean_t
mk "$K1" 'console="comconsole,vidconsole"' "$HI"; q enable pvh
grep -vxF "$CB" "$F" > "$F.nocb" && mv "$F.nocb" "$F"
printf '%s\n' "$MR" >> "$F"
cp -p "$F" "$T/f_no_cb"; cp -p "$SV" "$T/sv_orig"; cp -p "$T/var/db/qubes/opn-kernel.enabled" "$T/m_orig"
q enable pvh; g19brc=$?
g19bok=0
if [ $g19brc -ne 0 ] && cmp -s "$F" "$T/f_no_cb" && cmp -s "$SV" "$T/sv_orig" && cmp -s "$T/var/db/qubes/opn-kernel.enabled" "$T/m_orig"; then
	if q disable && grep -qxF "$K1" "$F" && grep -qxF 'console="comconsole,vidconsole"' "$F" && grep -qxF "$HI" "$F" && grep -qxF "$MR" "$F" && \
	   ! grep -qE '^# >>> qubes-vm-kernel-opnsense|kernel\.pvh|console="efi"|boot_serial="NO"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"' "$F" && [ ! -e "$SV" ]; then
		if q enable pvh && [ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s' "$K1" 'console="comconsole,vidconsole"')" ]; then
			g19bok=1
		fi
	fi
fi
clean_t
mk "$K1" 'console="comconsole,vidconsole"' "$HI"; q enable pvh
grep -vxF "$CB" "$F" > "$F.nocb" && mv "$F.nocb" "$F"
printf '%s\n%s\n' 'boot_serial="NO"' "$MR" >> "$F"
rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g19c.out" 2>&1; g19crc=$?
g19c1ok=0
if [ $g19crc -eq 0 ] && [ ! -e "$SV" ] && grep -qxF "$K1" "$F" && grep -qxF 'console="comconsole,vidconsole"' "$F" && grep -qxF "$HI" "$F" && grep -qxF "$MR" "$F" && \
   [ "$(grep -cx 'boot_serial="NO"' "$F")" -eq 1 ] && \
   ! grep -qE '^# >>> qubes-vm-kernel-opnsense|kernel\.pvh|console="efi"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"' "$F"; then
	g19c1ok=1
fi
clean_t
mk "$K1" 'console="comconsole,vidconsole"' "$HI"; q enable pvh
grep -vxF "$CB" "$F" > "$F.nocb" && mv "$F.nocb" "$F"
printf '%s\n%s\n' 'boot_serial="NO"' "$MR" >> "$F"
g19c2ok=0
if q disable && [ ! -e "$SV" ] && grep -qxF "$K1" "$F" && grep -qxF 'console="comconsole,vidconsole"' "$F" && grep -qxF "$HI" "$F" && grep -qxF "$MR" "$F" && \
   [ "$(grep -cx 'boot_serial="NO"' "$F")" -eq 1 ] && \
   ! grep -qE '^# >>> qubes-vm-kernel-opnsense|kernel\.pvh|console="efi"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"' "$F"; then
	g19c2ok=1
fi
clean_t
mk "$K1" 'console="comconsole,vidconsole"' "$HI"; q enable pvh
sed 's/^kernel="kernel\.pvh"$/kernel="kernel.pvh" /' "$F" | grep -vxF "$CB" > "$F.nocb" && mv "$F.nocb" "$F"
printf '%s\n%s\n%s\n%s\n%s\n' "$MR" "$OB" 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"' "$CB" >> "$F"
cp -p "$F" "$T/f_dmg_comp"; cp -p "$SV" "$T/sv_orig"; cp -p "$T/var/db/qubes/opn-kernel.enabled" "$T/m_orig"
q enable pvh; g19drc=$?
g19d1ok=0
if [ $g19drc -eq 1 ] && grep -qxF 'kernel="kernel.pvh" ' "$F" && cmp -s "$F" "$T/f_dmg_comp" && cmp -s "$SV" "$T/sv_orig" && cmp -s "$T/var/db/qubes/opn-kernel.enabled" "$T/m_orig" && grep -qF "unclosed managed block" "$T/out"; then
	if q disable && grep -qxF "$K1" "$F" && grep -qxF 'console="comconsole,vidconsole"' "$F" && grep -qxF "$HI" "$F" && grep -qxF "$MR" "$F" && \
	   ! grep -qE '^# >>> qubes-vm-kernel-opnsense|kernel\.pvh|console="efi"|boot_serial="NO"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"' "$F" && [ ! -e "$SV" ] && [ ! -e "$T/var/db/qubes/opn-kernel.enabled" ]; then
		g19d1ok=1
	fi
fi
clean_t
mk "$K1" 'console="comconsole,vidconsole"' "$HI"; q enable pvh
sed 's/^kernel="kernel\.pvh"$/kernel="kernel.pvh" /' "$F" | grep -vxF "$CB" > "$F.nocb" && mv "$F.nocb" "$F"
printf '%s\n%s\n%s\n%s\n%s\n' "$MR" "$OB" 'kernel="kernel.pvh"' 'module_path="/boot/kernel.pvh;/boot/kernel;/boot/modules"' "$CB" >> "$F"
rm -f "$H"; script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g19d2.out" 2>&1; g19d2rc=$?
g19d2ok=0
if [ $g19d2rc -eq 0 ] && grep -qxF "$K1" "$F" && grep -qxF 'console="comconsole,vidconsole"' "$F" && grep -qxF "$HI" "$F" && grep -qxF "$MR" "$F" && \
   ! grep -qE '^# >>> qubes-vm-kernel-opnsense|kernel\.pvh|console="efi"|boot_serial="NO"|boot_multicons="NO"|autoboot_delay="-1"|beastie_disable="YES"' "$F" && [ ! -e "$SV" ]; then
	g19d2ok=1
fi
clean_t
[ $g19a1ok = 1 ] && [ $g19a2ok = 1 ] && [ $g19bok = 1 ] && [ $g19c1ok = 1 ] && [ $g19c2ok = 1 ] && [ $g19d1ok = 1 ] && [ $g19d2ok = 1 ] && ok "G19 repeated-opener re-enable preserves winner and unclosed block refuses/recovers cleanly" || no "G19 a1=$g19a1ok a2=$g19a2ok b=$g19bok c1=$g19c1ok c2=$g19c2ok d1=$g19d1ok d2=$g19d2ok"

# G20: FIFO or symlink at opn-kernel.enabled fails closed immediately without hanging in status or post-install
mk "$K1" "$HI"; q enable pvh; rm -f "$T/var/db/qubes/opn-kernel.enabled" && mkfifo "$T/var/db/qubes/opn-kernel.enabled"
script_sh post-install > "$T/post.sh"
if command -v timeout >/dev/null 2>&1; then
	timeout 5 env PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" > "$T/g20a1.out" 2>&1; g20a1rc=$?
	timeout 5 env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" status > "$T/g20a2.out" 2>&1; g20a2rc=$?
else
	( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" ) > "$T/g20a1.out" 2>&1; g20a1rc=$?
	q status; g20a2rc=$?; cp -p "$T/out" "$T/g20a2.out"
fi
g20aok=0; [ $g20a1rc -ne 0 ] && [ $g20a1rc -ne 124 ] && [ $g20a2rc -eq 0 ] && grep -q 'invalid(non-regular)' "$T/g20a2.out" && g20aok=1
clean_t
mk "$K1" "$HI"; mkdir -p "$T/var/db/qubes" && ln -s "$T/orig" "$T/var/db/qubes/opn-kernel.enabled"
script_sh post-install > "$T/post.sh"
( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" ) > "$T/g20b.out" 2>&1; g20brc=$?
g20bok=0; [ $g20brc -ne 0 ] && grep -qF "not a regular file" "$T/g20b.out" && g20bok=1
clean_t
[ $g20aok = 1 ] && [ $g20bok = 1 ] && ok "G20 non-regular or symlink enabled marker fails closed without hanging" || no "G20 a=$g20aok($g20a1rc/$g20a2rc) b=$g20bok($g20brc)"

# G21: failed state removal surfaces error/CRITICAL, and staging symlinks fail closed without unlinking
mk "$K1" "$HI"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */loader.conf.local) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_MV" > "$T/stub/mv"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */opn-kernel.saved|*/opn-kernel.enabled) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_RM" > "$T/stub/rm"
chmod 755 "$T/stub/mv" "$T/stub/rm"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" enable pvh > "$T/g21a1.out" 2>&1; g21a1rc=$?
g21a1ok=0; [ $g21a1rc -ne 0 ] && [ -e "$SV" ] && [ -e "$T/var/db/qubes/opn-kernel.enabled" ] && grep -qF "CRITICAL:" "$T/g21a1.out" && grep -qF "FAILED to remove new" "$T/g21a1.out" && g21a1ok=1
clean_t

mk "$K1" "$M1" "$HI"; q enable
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */opn-kernel.saved|*/opn-kernel.enabled) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_RM" > "$T/stub/rm"
chmod 755 "$T/stub/rm"
env PATH="$T/stub:$PATH" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh QUBES_ROOT="$T" "$H" disable > "$T/g21a2.out" 2>&1; g21a2rc=$?
g21a2ok=0; [ $g21a2rc -ne 0 ] && grep -qF "FAILED to remove" "$T/g21a2.out" && g21a2ok=1
clean_t

mk "$K1" "$M1" "$HI"; q enable; rm -f "$H"
mkdir -p "$T/stub"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */opn-kernel.saved|*/opn-kernel.enabled) exit 1 ;; esac; done\nexec "%s" "$@"\n' "$REAL_RM" > "$T/stub/rm"
chmod 755 "$T/stub/rm"
script_sh pre-deinstall > "$T/pre.sh"
env PATH="$T/stub:$PATH" PKG_ROOTDIR="$T" sh "$T/pre.sh" > "$T/g21a3.out" 2>&1; g21a3rc=$?
g21a3ok=0; [ $g21a3rc -ne 0 ] && [ -e "$SV" ] && grep -qF "CRITICAL:" "$T/g21a3.out" && g21a3ok=1
clean_t

mk "$K1" "$HI"; printf 'keep\n' > "$T/sym_tgt"; ln -s "$T/sym_tgt" "$F.qtmp"
q enable; g21b1rc=$?
g21b1ok=0; [ $g21b1rc -ne 0 ] && [ -L "$F.qtmp" ] && [ "$(cat "$T/sym_tgt")" = "keep" ] && cmp -s "$F" "$T/orig" && [ ! -e "$SV" ] && g21b1ok=1
clean_t

mk "$K1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"
printf 'keep\n' > "$T/sym_tgt"; ln -s "$T/sym_tgt" "$F.qtmp"
q disable; g21b2rc=$?
g21b2ok=0; [ $g21b2rc -ne 0 ] && [ -L "$F.qtmp" ] && [ "$(cat "$T/sym_tgt")" = "keep" ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && g21b2ok=1
clean_t

mk "$K1" "$HI"; q enable; cp -p "$F" "$T/after_en"; cp -p "$SV" "$T/sv_orig"; rm -f "$H"
printf 'keep\n' > "$T/sym_tgt"; ln -s "$T/sym_tgt" "$F.qtmp"
script_sh pre-deinstall > "$T/pre.sh"
( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g21b3.out" 2>&1; g21b3rc=$?
g21b3ok=0; [ $g21b3rc -ne 0 ] && [ -L "$F.qtmp" ] && [ "$(cat "$T/sym_tgt")" = "keep" ] && cmp -s "$F" "$T/after_en" && cmp -s "$SV" "$T/sv_orig" && g21b3ok=1
clean_t
[ $g21a1ok = 1 ] && [ $g21a2ok = 1 ] && [ $g21a3ok = 1 ] && [ $g21b1ok = 1 ] && [ $g21b2ok = 1 ] && [ $g21b3ok = 1 ] && ok "G21 rm failures surface errors and staging symlinks fail closed intact" || no "G21 a=($g21a1ok,$g21a2ok,$g21a3ok) b=($g21b1ok,$g21b2ok,$g21b3ok)"

# G22: upgrade preserves unmatched-opener lifecycle, while trailing unclosed blocks and 0-byte saved state still refuse re-enable
mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR"
g22aok=0
if q enable pvh; then
	env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh pkg -r "$T" delete -y qubes-vm-kernel-opnsense > "$T/g22a.del" 2>&1; g22drc=$?
	if [ $g22drc -eq 0 ] && [ ! -e "$SV" ] && [ -f "$T/var/db/qubes/opn-kernel.enabled" ] && \
	   grep -qF 'qubes-opn-kernel: put back: kernel="kernel.2611r"' "$T/g22a.del" && \
	   grep -qF 'qubes-opn-kernel: disabled:' "$T/g22a.del" && \
	   grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F"; then
		env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh pkg -r "$T" add -M "$NEW" > "$T/g22a.add1" 2>&1; g22a1rc=$?
		if [ $g22a1rc -eq 0 ] && [ ! -e "$T/boot/kernel.pvh.prev/kernel" ] && \
		   grep -qF 'qubes-opn-kernel: moved out: kernel="kernel.2611r"' "$T/g22a.add1" && \
		   grep -qF 'qubes-opn-kernel: enabled (pvh):' "$T/g22a.add1" && \
		   grep -qx 'kernel="kernel.pvh"' "$F" && grep -qx 'console="efi"' "$F" && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && \
		   [ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s\n%s' 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"')" ]; then
			env QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh pkg -r "$T" add -f -M "$NEW" > "$T/g22a.add2" 2>&1; g22a2rc=$?
			if [ $g22a2rc -eq 0 ] && [ ! -e "$T/boot/kernel.pvh.prev/kernel" ] && \
			   grep -qF 'qubes-opn-kernel: enabled (pvh):' "$T/g22a.add2" && \
			   grep -qx 'kernel="kernel.pvh"' "$F" && grep -qx 'console="efi"' "$F" && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && \
			   [ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s\n%s' 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"')" ]; then
				if q disable && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && \
				   [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ]; then
					g22aok=1
				fi
			fi
		fi
	fi
fi
clean_t

mk "$OB" 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"' "$MR"
g22bok=0
if q enable pvh; then
	cp -p "$H" "$T/h.save" && rm -f "$H"
	script_sh pre-deinstall > "$T/pre.sh"
	( PKG_ROOTDIR="$T" sh "$T/pre.sh" ) > "$T/g22b1.out" 2>&1; g22b1rc=$?
	if [ $g22b1rc -eq 0 ] && [ ! -e "$SV" ] && [ -f "$T/var/db/qubes/opn-kernel.enabled" ]; then
		cp -p "$T/h.save" "$H" && chmod 555 "$H"
		script_sh post-install > "$T/post.sh"
		( PKG_ROOTDIR="$T" QUBES_TEST_ROOT="$T" QUBES_VIRT_MODE=pvh sh "$T/post.sh" ) > "$T/g22b2.out" 2>&1; g22b2rc=$?
		if [ $g22b2rc -eq 0 ] && grep -qx 'kernel="kernel.pvh"' "$F" && \
		   [ "$(cat "$SV" 2>/dev/null)" = "$(printf '%s\n%s\n%s' 'kernel="kernel.2611r"' 'kernel="kernel.old"' 'kernel="kernel.2611r"')" ]; then
			if q disable && grep -qxF "$OB" "$F" && grep -qxF "$MR" "$F" && ! grep -q 'kernel\.pvh' "$F" && [ ! -e "$SV" ] && \
			   [ "$(sed -n 's/^kernel=//p' "$F" | tail -1)" = '"kernel.2611r"' ] && [ "$(grep -c '^kernel=' "$F")" -eq 3 ]; then
				g22bok=1
			fi
		fi
	fi
fi
clean_t

mk "$K1" "$HI"; q enable
printf '%s\n%s\n' "$OB" 'kernel="kernel.old"' >> "$F"
cp -p "$F" "$T/f_trail"; cp -p "$SV" "$T/sv_orig"
q enable; g22c1rc=$?
g22c1ok=0
if [ $g22c1rc -ne 0 ] && cmp -s "$F" "$T/f_trail" && cmp -s "$SV" "$T/sv_orig" && grep -qF "unclosed managed block" "$T/out"; then
	if q disable && grep -qxF "$K1" "$F" && ! grep -q 'kernel\.pvh' "$F"; then
		g22c1ok=1
	fi
fi
clean_t

mk "$OB" 'kernel="kernel.old"' "$HI"
mkdir -p "$T/var/db/qubes" && : > "$SV" && chmod 600 "$SV"
q enable pvh; g22c2rc=$?
g22c2ok=0
if [ $g22c2rc -ne 0 ] && [ -f "$SV" ] && [ ! -s "$SV" ] && cmp -s "$F" "$T/orig" && [ ! -e "$T/var/db/qubes/opn-kernel.enabled" ] && grep -qF "unclosed managed block" "$T/out"; then
	g22c2ok=1
fi
clean_t
[ $g22aok = 1 ] && [ $g22bok = 1 ] && [ $g22c1ok = 1 ] && [ $g22c2ok = 1 ] && ok "G22 upgrade preserves unmatched-opener lifecycle while trailing/empty-saved unclosed blocks refuse re-enable" || no "G22 a=$g22aok b=$g22bok c1=$g22c1ok c2=$g22c2ok"

echo "TEST-KPKG-SAVED: $pass pass, $fail fail"; [ $fail = 0 ]
