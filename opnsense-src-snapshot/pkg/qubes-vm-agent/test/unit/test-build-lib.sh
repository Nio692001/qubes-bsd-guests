#!/bin/sh
# test-build-lib.sh (2026-12-16): lib/build-lib.sh's functions on scratch dirs (FreeBSD or
# Linux, no root required): the OPNsense guest dir choice, the 50-qubes choice, the net-qube runtime staging, the private xl
# staging, the libxenvchan provenance policy, the qvhci.ko source tree and the extra repository switch.
# Last line: TEST-BUILD-LIB: n pass, m fail.
set -u
D=$(cd "$(dirname "$0")" && pwd); H=$(cd "$D/../.." && pwd)
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
W=$(mktemp -d "${TMPDIR:-/tmp}/blib.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
unset OPNSENSE_GUEST_DIR OPN_START_HOOK OPN_GUEST_PARTIAL OPN_PRIVATE_XL XENVCHAN XENVCHAN_PIN_MODE FROM_SOURCE ALLOW_UNPINNED_XENVCHAN QVHCI QVHCI_SYSDIR LAB_REPO INCLUDE_LAB_REPO
. "$H/lib/build-lib.sh"
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

# guest dir
mkdir -p "$W/repo/freebsd" "$W/repo/opnsense/guest" "$W/og"
[ "$(bl_opn_guest_dir "$W/og" "$W/repo/freebsd")" = "$W/og" ] && ok "G1 the 4th argument wins" || no "G1"
[ "$(OPNSENSE_GUEST_DIR=$W/og2 bl_opn_guest_dir "" "$W/repo/freebsd")" = "$W/og2" ] && ok "G2 OPNSENSE_GUEST_DIR next" || no "G2"
[ "$(bl_opn_guest_dir "" "$W/repo/freebsd")" = "$W/repo/opnsense/guest" ] && ok "G3 default: ../opnsense/guest beside the repo" || no "G3 $(bl_opn_guest_dir "" "$W/repo/freebsd" 2>&1)"
mkdir -p "$W/lone/freebsd"; bl_opn_guest_dir "" "$W/lone/freebsd" > /dev/null 2>&1 && no "G4 no dir must fail" || ok "G4 no guest dir anywhere: refused"

# 50-qubes
cp "$H/opn-guest/50-qubes" "$W/og/50-qubes"
[ "$(bl_opn_start_hook "$W/og" "$H" 2>/dev/null)" = "$W/og/50-qubes" ] && ok "S1 OG's 50-qubes is the pinned v5: shipped from OG" || no "S1"
printf '#!/bin/sh\necho mid-edit\n' > "$W/og/50-qubes"
r=$(bl_opn_start_hook "$W/og" "$H" 2> "$W/err"); [ "$r" = "$H/opn-guest/50-qubes" ] && grep -q 'not the pinned v5' "$W/err" && ok "S2 OG's copy differs: the pinned opn-guest/50-qubes ships, with a note" || no "S2 $r"
[ "$(OPN_START_HOOK=guest bl_opn_start_hook "$W/og" "$H" 2>/dev/null)" = "$W/og/50-qubes" ] && ok "S3 OPN_START_HOOK=guest: OG's copy" || no "S3"
rm -f "$W/og/50-qubes"; [ "$(bl_opn_start_hook "$W/og" "$H" 2>/dev/null)" = "$H/opn-guest/50-qubes" ] && ok "S4 no OG copy: the pinned one" || no "S4"

# net-qube runtime
mkog() { rm -rf "$W/og"; mkdir -p "$W/og"; printf '#!/bin/sh\necho setup\n' > "$W/og/qubes-netvm-setup-opnsense"
	printf '<?php\nfunction qubes_firewall($fw) {}\n' > "$W/og/qubes.inc"; printf '#!/bin/sh\necho newwanip\n' > "$W/og/50-qubes-newwanip"; }
mkog; S=$W/s1; mkdir -p "$S"
if bl_opn_stage_netvm "$S" "$H" "$W/og" > "$W/out" 2>&1; then
	bad=
	for x in 555:/opt/qubes/bin/qubes-netvm-setup-opnsense 444:/usr/local/etc/inc/plugins.inc.d/qubes.inc 555:/usr/local/etc/rc.syshook.d/newwanip/50-qubes-newwanip \
	         555:/opt/qubes/bin/qubes-firewall-pf 444:/opt/qubes/lib/python/qubesdb.py 444:/opt/qubes/lib/python/qubesagent/firewall.py 444:/opt/qubes/lib/python/qubesagent/__init__.py \
	         555:/opt/qubes/bin/qubes-updates-proxy 555:/etc/qubes-rpc/qubes.UpdatesProxy 444:/etc/qubes/rpc-config/qubes.UpdatesProxy 555:/opt/qubes/bin/qubes-sync-time 555:/etc/qubes-rpc/qubes.SetDateTime 444:/etc/qubes/rpc-config/qubes.SetDateTime; do
		[ -f "$S${x#*:}" ] && [ "$(mode "$S${x#*:}")" = "${x%%:*}" ] || bad="$bad ${x#*:}"
	done
	[ -z "$bad" ] && ok "N1 net-qube runtime staged: 3 OG files + 9 pinned shared files + __init__.py, modes as set" || no "N1 missing/mode:$bad"
	cmp -s "$S/opt/qubes/bin/qubes-firewall-pf" "$H/flavor/freebsd/opt/qubes/bin/qubes-firewall-pf" && ok "N2 qubes-firewall-pf is the FreeBSD flavor's bytes" || no "N2"
	[ ! -s "$S/opt/qubes/lib/python/qubesagent/__init__.py" ] && ok "N3 qubesagent/__init__.py empty" || no "N3"
else no "N1 staging failed: $(tr '\n' '|' < "$W/out")"; fi
mkog; rm -f "$W/og/50-qubes-newwanip"; S=$W/s2; mkdir -p "$S"
bl_opn_stage_netvm "$S" "$H" "$W/og" > "$W/out" 2>&1 && no "N4 a missing newwanip hook must fail" || { grep -q '50-qubes-newwanip' "$W/out" && ok "N4 missing newwanip hook: refused, named" || no "N4 $(tr '\n' '|' < "$W/out")"; }
S=$W/s3; mkdir -p "$S"
OPN_GUEST_PARTIAL=1 bl_opn_stage_netvm "$S" "$H" "$W/og" > "$W/out" 2>&1 && grep -q 'INCOMPLETE' "$W/out" && [ -f "$S/opt/qubes/bin/qubes-firewall-pf" ] && [ ! -e "$S/usr/local/etc/rc.syshook.d/newwanip/50-qubes-newwanip" ] &&
	ok "N5 OPN_GUEST_PARTIAL=1: built without it, loudly" || no "N5 $(tr '\n' '|' < "$W/out")"
mkog; mv "$W/og/50-qubes-newwanip" "$W/og/newwanip"; S=$W/s4; mkdir -p "$S"
bl_opn_stage_netvm "$S" "$H" "$W/og" > /dev/null 2>&1 && [ -f "$S/usr/local/etc/rc.syshook.d/newwanip/50-qubes-newwanip" ] && ok "N6 OG's hook named newwanip is taken too" || no "N6"
mkog; printf '#!/bin/sh\nif then\n' > "$W/og/qubes-netvm-setup-opnsense"; S=$W/s5; mkdir -p "$S"
bl_opn_stage_netvm "$S" "$H" "$W/og" > "$W/out" 2>&1 && no "N7 a syntax error must fail" || ok "N7 OG script with a shell syntax error: refused"
mkog; echo 'not php' > "$W/og/qubes.inc"; S=$W/s6; mkdir -p "$S"
bl_opn_stage_netvm "$S" "$H" "$W/og" > "$W/out" 2>&1 && no "N8 a non-plugin qubes.inc must fail" || ok "N8 qubes.inc that is not the plugin: refused"

# private xl
X=$W/xl; mkdir -p "$X/sbin" "$X/bin"; printf 'xl-binary\n' > "$X/sbin/xl"; printf 'xenstore-binary\n' > "$X/bin/xenstore"
for t in read write list rm exists; do ln -s xenstore "$X/bin/xenstore-$t"; done
S=$W/x1; mkdir -p "$S"
bl_opn_stage_xl "$S" "$X" > /dev/null 2>&1 && [ -f "$S/opt/qubes/bin/xl" ] && [ ! -L "$S/opt/qubes/bin/xenstore-read" ] && [ "$(cat "$S/opt/qubes/bin/xenstore-exists")" = xenstore-binary ] && [ "$(mode "$S/opt/qubes/bin/xl")" = 555 ] &&
	ok "X1 xl + 5 xenstore tools copied as files 0555 (links resolved)" || no "X1"
rm -f "$X/bin/xenstore-rm"; S=$W/x2; mkdir -p "$S"
bl_opn_stage_xl "$S" "$X" > "$W/out" 2>&1 && no "X2 a missing tool must fail" || { grep -q 'xenstore-rm' "$W/out" && ok "X2 missing xenstore-rm: refused, named" || no "X2"; }
S=$W/x3; mkdir -p "$S"; OPN_PRIVATE_XL=0 bl_opn_stage_xl "$S" "$X" > /dev/null 2>&1 && [ ! -e "$S/opt/qubes/bin/xl" ] && ok "X3 OPN_PRIVATE_XL=0: no xl" || no "X3"

# libxenvchan
mkdir -p "$W/ar/opt/qubes/lib"; printf 'clean-room vchan\n' > "$W/ar/opt/qubes/lib/libxenvchan.so.4.21"; printf 'other\n' > "$W/xv"
ar_sha=$(bl_sha "$W/ar/opt/qubes/lib/libxenvchan.so.4.21")
printf '%s  opt/qubes/lib/libxenvchan.so.4.21\n' "$ar_sha" > "$W/ar/BUILD-XENVCHAN.sha256"

r=$(bl_xenvchan_pick "$W/ar") && [ "$r" = "$W/ar/opt/qubes/lib/libxenvchan.so.4.21 source:$ar_sha" ] &&
	bl_xenvchan_check "${r% *}" "${r##* }" | grep -q "verified against BUILD-XENVCHAN.sha256" &&
	ok "V1 default source mode: verifies AR build against BUILD-XENVCHAN.sha256" || no "V1 $r"

mkdir -p "$W/bad/opt/qubes/lib"; cp "$W/xv" "$W/bad/opt/qubes/lib/libxenvchan.so.4.21"
cp "$W/ar/BUILD-XENVCHAN.sha256" "$W/bad/BUILD-XENVCHAN.sha256"
r=$(bl_xenvchan_pick "$W/bad") && ! bl_xenvchan_check "${r% *}" "${r##* }" > /dev/null 2>&1 &&
	ok "V2 tampered AR libxenvchan refused against BUILD-XENVCHAN.sha256" || no "V2 $r"

mkdir -p "$W/noprov/opt/qubes/lib"; cp "$W/xv" "$W/noprov/opt/qubes/lib/libxenvchan.so.4.21"
! bl_xenvchan_pick "$W/noprov" > /dev/null 2>&1 &&
	ok "V3 missing BUILD-XENVCHAN.sha256 refused in default source mode" || no "V3"

r=$(XENVCHAN=$W/xv bl_xenvchan_pick "$W/ar") && [ "$r" = "$W/xv pinned" ] &&
	! bl_xenvchan_check "${r% *}" "${r##* }" > /dev/null 2>&1 &&
	ok "V4 external XENVCHAN without ALLOW_UNPINNED_XENVCHAN defaults to pinned and refuses mismatch" || no "V4 $r"

r=$(ALLOW_UNPINNED_XENVCHAN=1 XENVCHAN=$W/xv bl_xenvchan_pick "$W/ar") && [ "$r" = "$W/xv unpinned" ] &&
	ALLOW_UNPINNED_XENVCHAN=1 bl_xenvchan_check "${r% *}" "${r##* }" | grep -q "UNPINNED override" &&
	ok "V5 explicit ALLOW_UNPINNED_XENVCHAN=1 acknowledges unpinned override" || no "V5 $r"

r=$(XENVCHAN_PIN_MODE=pinned FROM_SOURCE=1 XENVCHAN=$W/xv bl_xenvchan_pick "$W/ar") && [ "$r" = "$W/xv pinned" ] &&
	! bl_xenvchan_check "${r% *}" "${r##* }" > /dev/null 2>&1 &&
	r2=$(XENVCHAN_PIN_MODE=lab FROM_SOURCE=1 XENVCHAN=$W/xv bl_xenvchan_pick "$W/ar") && [ "$r2" = "$W/xv pinned" ] &&
	ok "V6 XENVCHAN_PIN_MODE=pinned (and lab alias) overrides FROM_SOURCE and refuses non-pinned" || no "V6 $r"

r=$(FROM_SOURCE=0 bl_xenvchan_pick "$W/ar") && [ "$r" = "$W/ar/opt/qubes/lib/libxenvchan.so.4.21 pinned" ] &&
	! bl_xenvchan_check "${r% *}" "${r##* }" > /dev/null 2>&1 &&
	ok "V7 FROM_SOURCE=0 enforces pinned check" || no "V7 $r"

! XENVCHAN_PIN_MODE=source XENVCHAN=$W/xv bl_xenvchan_pick "$W/ar" > /dev/null 2>&1 &&
	ok "V8 XENVCHAN_PIN_MODE=source refuses external XENVCHAN override" || no "V8"

! XENVCHAN_PIN_MODE=bogus bl_xenvchan_pick "$W/ar" > /dev/null 2>&1 &&
	! bl_xenvchan_check "$W/xv" bogus 2>/dev/null &&
	! bl_xenvchan_check "$W/xv" source:short 2>/dev/null &&
	ok "V9 bogus pick/check modes and malformed source digest refused" || no "V9"

touch "$W/empty"
! ALLOW_UNPINNED_XENVCHAN=1 bl_xenvchan_check "$W/empty" unpinned 2>/dev/null && ok "V10 empty libxenvchan refused" || no "V10"

! XENVCHAN_PIN_MODE=unpinned bl_xenvchan_pick "$W/ar" > /dev/null 2>&1 &&
	! XENVCHAN_PIN_MODE=unpinned bl_xenvchan_check "$W/xv" unpinned > /dev/null 2>&1 &&
	ok "V11 XENVCHAN_PIN_MODE=unpinned without ALLOW_UNPINNED_XENVCHAN=1 refused by pick and check" || no "V11"

mkdir -p "$W/sym/opt/qubes/lib" && cp "$W/xv" "$W/sym/opt/qubes/lib/libxenvchan.so.4.21" &&
	ln -s "$W/ar/BUILD-XENVCHAN.sha256" "$W/sym/BUILD-XENVCHAN.sha256" &&
	! bl_xenvchan_pick "$W/sym" > /dev/null 2>&1 &&
	ok "V12 symlinked BUILD-XENVCHAN.sha256 refused" || no "V12"

bad_prov=1
mkdir -p "$W/mal1/opt/qubes/lib" "$W/mal2/opt/qubes/lib" "$W/mal3/opt/qubes/lib"
for md in "$W/mal1" "$W/mal2" "$W/mal3"; do cp "$W/xv" "$md/opt/qubes/lib/libxenvchan.so.4.21"; done
printf '%s  opt/qubes/lib/wrong.so\n' "$ar_sha" > "$W/mal1/BUILD-XENVCHAN.sha256"
printf '%s  opt/qubes/lib/libxenvchan.so.4.21\nextra\n' "$ar_sha" > "$W/mal2/BUILD-XENVCHAN.sha256"
printf 'DEADBEEF  opt/qubes/lib/libxenvchan.so.4.21\n' > "$W/mal3/BUILD-XENVCHAN.sha256"
for md in "$W/mal1" "$W/mal2" "$W/mal3"; do
	bl_xenvchan_pick "$md" > /dev/null 2>&1 && bad_prov=0
done
[ "$bad_prov" = 1 ] && ok "V13 malformed BUILD-XENVCHAN.sha256 files refused" || no "V13"

# qvhci
mkdir -p "$W/sys/sys"; echo '#define __FreeBSD_version 1501000' > "$W/sys/sys/param.h"
[ "$(QVHCI_SYSDIR=$W/sys bl_qvhci_sysdir)" = "$W/sys" ] && ok "Q1 explicit QVHCI_SYSDIR used" || no "Q1"
bl_qvhci_sysdir > "$W/out" 2>&1 && no "Q2" || { grep -q 'QVHCI=0' "$W/out" && ok "Q2 unset QVHCI_SYSDIR: refused with QVHCI=0 hint" || no "Q2"; }
[ "$(QVHCI=0 bl_qvhci_sysdir)" = none ] && ok "Q3 QVHCI=0: none" || no "Q3"

# extra repo switch
bl_lab_repo_on && no "L1" || ok "L1 extra repository off by default"
LAB_REPO=1 bl_lab_repo_on && ok "L2 LAB_REPO=1 enables extra repository" || no "L2"
LAB_REPO=1 INCLUDE_LAB_REPO=0 bl_lab_repo_on && no "L3" || ok "L3 INCLUDE_LAB_REPO=0: off"
[ "$(bl_lab_repo_files)" = "/usr/local/etc/pkg/keys/qubes-extra-repo.pub /usr/local/etc/pkg/repos/qubes.conf" ] && ok "L4 extra repository file paths" || no "L4"
echo "TEST-BUILD-LIB: $pass pass, $fail fail"; [ $fail = 0 ]
