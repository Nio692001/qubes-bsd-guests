#!/bin/sh
# test-build-lib.sh (2026-12-16): lib/build-lib.sh's functions on scratch dirs (FreeBSD or
# Linux, no root required): libxenvchan provenance policy (V1-V13), qvhci.ko source tree,
# and extra repository switch.
# Last line: TEST-BUILD-LIB: n pass, m fail.
set -u
D=$(cd "$(dirname "$0")" && pwd); H=$(cd "$D/../.." && pwd)
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
W=$(mktemp -d "${TMPDIR:-/tmp}/blib.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
unset XENVCHAN XENVCHAN_PIN_MODE FROM_SOURCE ALLOW_UNPINNED_XENVCHAN QVHCI QVHCI_SYSDIR LAB_REPO INCLUDE_LAB_REPO
. "$H/lib/build-lib.sh"

# libxenvchan provenance and override guards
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
