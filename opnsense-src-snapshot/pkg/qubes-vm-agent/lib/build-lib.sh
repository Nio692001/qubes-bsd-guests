#!/bin/sh
# build-lib.sh: functions build-pkg.sh sources (2026-12-16). Kept apart so the offline suite
# (test/unit/test-build-lib.sh) can run each one on a scratch stage on FreeBSD or Linux.
# Every function prints its reason and returns non-zero on refusal.
#   bl_sha FILE                       sha256 (FreeBSD sha256 -q, else sha256sum)
#   bl_opn_guest_dir ARG REPO         guest/ dir: ARG, else $OPNSENSE_GUEST_DIR, else REPO/guest
#   bl_opn_start_hook OG H            which 50-qubes to ship: prints the path
#   bl_opn_stage_netvm S H OG         the OPNsense net-qube runtime into stage S
#   bl_opn_stage_xl S XLROOT          private xl + xenstore tools into S/opt/qubes/bin
#   bl_xenvchan_pick AR               libxenvchan path and mode ("PATH MODE")
#   bl_xenvchan_check FILE MODE       verify pinned/source libxenvchan or report unpinned override
#   bl_qvhci_sysdir                   kernel sys tree for qvhci.ko: QVHCI_SYSDIR; QVHCI=0 -> "none"
#   bl_lab_repo_files                 extra repo files omitted when LAB_REPO=0
XENVCHAN_PIN=75418f834bbc7a949e75036b9aa4f84caa0f08673560a6850a147cfd8a1616bf
OPN_HOOK50_PIN=de97554302412a67be4174684f63d53f51afd53681f03c603d7ca989c516a736

bl_sha() (
	if command -v sha256 >/dev/null; then sha256 -q "$1"
	else sum=$(sha256sum < "$1") || return 1; echo "${sum%% *}"; fi
)

bl_opn_guest_dir() {
	if [ -n "${1:-}" ]; then echo "$1"; return 0; fi
	if [ -n "${OPNSENSE_GUEST_DIR:-}" ]; then echo "$OPNSENSE_GUEST_DIR"; return 0; fi
	if [ -f "$2/guest/30-qubes" ]; then (cd "$2/guest" && pwd); return 0; fi
	echo "no OPNsense guest dir: give build-pkg.sh's 4th argument or OPNSENSE_GUEST_DIR (guest/)" >&2
	return 1
}

# 50-qubes: pinned v5 is shipped when OG's copy matches OPN_HOOK50_PIN (else opn-guest/50-qubes unless OPN_START_HOOK=guest).
bl_opn_start_hook() {
	og=$1; h=$2
	if [ -f "$og/50-qubes" ] && [ "$(bl_sha "$og/50-qubes")" = $OPN_HOOK50_PIN ]; then echo "$og/50-qubes"; return 0; fi
	if [ "${OPN_START_HOOK:-pinned}" = guest ]; then
		[ -f "$og/50-qubes" ] || { echo "OPN_START_HOOK=guest but no $og/50-qubes" >&2; return 1; }
		sh -n "$og/50-qubes" || { echo "$og/50-qubes: shell syntax error" >&2; return 1; }
		echo "50-qubes from $og (OPN_START_HOOK=guest, unpinned: $(bl_sha "$og/50-qubes" | cut -c1-8))" >&2
		echo "$og/50-qubes"; return 0
	fi
	[ -f "$og/50-qubes" ] && echo "note: $og/50-qubes ($(bl_sha "$og/50-qubes" | cut -c1-8)) is not the pinned v5; shipping opn-guest/50-qubes (OPN_START_HOOK=guest ships the guest copy)" >&2
	[ "$(bl_sha "$h/opn-guest/50-qubes")" = $OPN_HOOK50_PIN ] || { echo "opn-guest/50-qubes pin mismatch" >&2; return 1; }
	echo "$h/opn-guest/50-qubes"
}

# shared files from the FreeBSD flavor (hash, mode, path)
BL_NETVM_SHARED='17aaeffde14a7f07644d887ff9df734c7882a40cff9365ac3d4f14824c794723 555 /opt/qubes/bin/qubes-firewall-pf
a9140134302b0ef08b965dcb2831d71f25721ee6da7d2cfc8c3ff62c1f16fea9 444 /opt/qubes/lib/python/qubesdb.py
873ba8018d5ec6bc39d5468094b65c59c05d353716711e779ab7a2eff0e32cf2 444 /opt/qubes/lib/python/qubesagent/firewall.py
6010df77ffa2ed8da83fe5e14406eb975649128a2616b58fe2dee17b57482ca6 555 /opt/qubes/bin/qubes-updates-proxy
5f31ef4b670752d8546883408cb78879059d61e1873200f425915c5d2164ac88 555 /etc/qubes-rpc/qubes.UpdatesProxy
a7c87604a3f99e9b18cedfb4c7aa96f6b69d32f97e76f72b231ef2714833d57a 444 /etc/qubes/rpc-config/qubes.UpdatesProxy
f52b39b243454d0e6713496072d3623cf38c5a92f100ac1ed1a8e1cdea585b68 555 /opt/qubes/bin/qubes-sync-time
934616b6e57ac87e4cfe13a0278ffad271aa1fa45e9026bd189e2a8e3e1a7694 555 /etc/qubes-rpc/qubes.SetDateTime
83a52a33fa1024898ae85d27b565b7dd2a14b41bfc18a59dfdc2f82a41d317d7 444 /etc/qubes/rpc-config/qubes.SetDateTime'

# OPNsense net-qube runtime
bl_opn_stage_netvm() {
	s=$1; h=$2; og=$3; miss=
	for spec in 'qubes-netvm-setup-opnsense:555:/opt/qubes/bin/qubes-netvm-setup-opnsense:sh' \
	            'qubes.inc:444:/usr/local/etc/inc/plugins.inc.d/qubes.inc:php' \
	            '50-qubes-newwanip|newwanip:555:/usr/local/etc/rc.syshook.d/newwanip/50-qubes-newwanip:sh'; do
		names=${spec%%:*}; r=${spec#*:}; m=${r%%:*}; r=${r#*:}; dst=${r%%:*}; kind=${r#*:}
		src=
		for n in $(echo "$names" | tr '|' ' '); do [ -f "$og/$n" ] && { src=$og/$n; break; }; done
		if [ -z "$src" ]; then miss="$miss ${names%%|*}"; continue; fi
		if [ "$kind" = sh ]; then sh -n "$src" || { echo "$src: shell syntax error" >&2; return 1; }; fi
		if [ "$kind" = php ]; then grep -q '^<?php' "$src" && grep -q 'function qubes_firewall' "$src" || { echo "$src: not the qubes.inc plugin (no <?php / qubes_firewall)" >&2; return 1; }; fi
		mkdir -p "$s$(dirname "$dst")" && install -m "$m" "$src" "$s$dst" || { echo "install $src" >&2; return 1; }
		echo "net-qube: $dst <- $src ($(bl_sha "$src" | cut -c1-8))"
	done
	if [ -n "$miss" ]; then
		if [ "${OPN_GUEST_PARTIAL:-0}" = 1 ]; then echo "WARNING: OPN_GUEST_PARTIAL=1: the net-qube runtime is INCOMPLETE, missing from $og:$miss" >&2
		else echo "the net-qube runtime needs$miss in $og (OPN_GUEST_PARTIAL=1 builds without it)" >&2; return 1; fi
	fi
	echo "$BL_NETVM_SHARED" | while read -r hh m f; do
		src=$h/flavor/freebsd$f
		[ -f "$src" ] && [ "$(bl_sha "$src")" = "$hh" ] || { echo "shared net-qube file $f is not $(echo "$hh" | cut -c1-8)" >&2; exit 1; }
		mkdir -p "$s$(dirname "$f")" && install -m "$m" "$src" "$s$f" || { echo "install $f" >&2; exit 1; }
	done || return 1
	: > "$s/opt/qubes/lib/python/qubesagent/__init__.py" && chmod 444 "$s/opt/qubes/lib/python/qubesagent/__init__.py" || return 1
	echo "net-qube: shared files from flavor/freebsd: $(echo "$BL_NETVM_SHARED" | wc -l | tr -d ' ') + qubesagent/__init__.py"
}

# private xl and xenstore tools (qubes-netvm-setup-opnsense runs /opt/qubes/bin/xl devd)
bl_opn_stage_xl() {
	s=$1; x=${2:-/usr/local}
	[ "${OPN_PRIVATE_XL:-1}" = 0 ] && { echo "private xl: left out (OPN_PRIVATE_XL=0)"; return 0; }
	mkdir -p "$s/opt/qubes/bin" || return 1
	for t in sbin/xl bin/xenstore-read bin/xenstore-write bin/xenstore-list bin/xenstore-rm bin/xenstore-exists; do
		src=$x/$t
		[ -s "$src" ] && [ -f "$src" ] || { echo "no $x/$t (XL_TOOLS_ROOT=$x: the xen-tools 4.21 install; OPN_PRIVATE_XL=0 leaves xl out)" >&2; return 1; }
		install -m 555 "$src" "$s/opt/qubes/bin/${t#*/}" || { echo "install $src" >&2; return 1; }
	done
	echo "private xl: xl + 5 xenstore tools from $x ($(bl_sha "$s/opt/qubes/bin/xl" | cut -c1-8))"
}

# Provenance-bound libxenvchan selection:
# - Default (FROM_SOURCE=1 with no external XENVCHAN): verifies against $AR/BUILD-XENVCHAN.sha256.
# - Explicit external XENVCHAN override: requires XENVCHAN_PIN match unless ALLOW_UNPINNED_XENVCHAN=1.
# - Explicit XENVCHAN_PIN_MODE=pinned (alias: lab) enforces XENVCHAN_PIN explicitly.
bl_xenvchan_pick() {
	ar=$1; mode=${XENVCHAN_PIN_MODE:-}; def=$ar/opt/qubes/lib/libxenvchan.so.4.21
	if [ -z "$mode" ]; then
		if [ "${ALLOW_UNPINNED_XENVCHAN:-0}" = 1 ]; then
			mode=unpinned
		elif [ -n "${XENVCHAN:-}" ]; then
			mode=pinned
		elif [ "${FROM_SOURCE:-1}" = 1 ]; then
			mode=source
		else
			mode=pinned
		fi
	fi
	case $mode in
	pinned|lab)
		mode=pinned
		f=${XENVCHAN:-$def}
		;;
	unpinned)
		[ "${ALLOW_UNPINNED_XENVCHAN:-0}" = 1 ] || { echo "XENVCHAN_PIN_MODE=unpinned requires ALLOW_UNPINNED_XENVCHAN=1" >&2; return 1; }
		f=${XENVCHAN:-$def}
		;;
	source)
		if [ -n "${XENVCHAN:-}" ] && [ "$XENVCHAN" != "$def" ]; then
			echo "XENVCHAN_PIN_MODE=source refuses external XENVCHAN=$XENVCHAN (unset XENVCHAN, or use ALLOW_UNPINNED_XENVCHAN=1)" >&2
			return 1
		fi
		f=$def
		prov=$ar/BUILD-XENVCHAN.sha256
		[ -f "$prov" ] && [ ! -L "$prov" ] || {
			echo "missing $prov (build with build/build-agents-from-source.sh, or set XENVCHAN_PIN_MODE=pinned, or explicitly acknowledge an external override with ALLOW_UNPINNED_XENVCHAN=1)" >&2
			return 1
		}
		want=$(LC_ALL=C awk '
			NR == 1 && $0 ~ /^[0-9a-f]+  opt\/qubes\/lib\/libxenvchan\.so\.4\.21$/ && length($1) == 64 { want = $1 }
			NR != 1 { bad = 1 }
			END { if (bad || want == "") exit 1; print want }
		' "$prov") || { echo "invalid provenance file $prov" >&2; return 1; }
		mode="source:$want"
		;;
	*)
		echo "XENVCHAN_PIN_MODE $mode (source, pinned, or unpinned)" >&2
		return 1
		;;
	esac
	[ -f "$f" ] && [ ! -L "$f" ] || { echo "XENVCHAN $f missing or symlink (build libxenvchan via build-agents-from-source.sh or xenvchan/build-xenvchan.sh)" >&2; return 1; }
	echo "$f $mode"
}
bl_xenvchan_check() {
	[ -f "$1" ] && [ ! -L "$1" ] && [ -s "$1" ] && h=$(bl_sha "$1") && [ "${#h}" = 64 ] || { echo "cannot hash XENVCHAN" >&2; return 1; }
	case "$2" in
	pinned|lab)
		[ "$h" = $XENVCHAN_PIN ] || { echo "XENVCHAN hash $(echo "$h" | cut -c1-8) (expected pinned hash $(echo "$XENVCHAN_PIN" | cut -c1-8); use BUILD-XENVCHAN.sha256 from build-agents-from-source.sh or ALLOW_UNPINNED_XENVCHAN=1)" >&2; return 1; }
		echo "libxenvchan: 75418f83 (pinned)"
		;;
	source:*)
		want=${2#source:}
		case "$want" in ''|*[!0-9a-f]*) echo "invalid source XENVCHAN digest" >&2; return 1 ;; esac
		[ "${#want}" = 64 ] || { echo "invalid source XENVCHAN digest length" >&2; return 1; }
		[ "$h" = "$want" ] || { echo "XENVCHAN hash $(echo "$h" | cut -c1-8) differs from BUILD-XENVCHAN.sha256 ($(echo "$want" | cut -c1-8))" >&2; return 1; }
		echo "libxenvchan: $(echo "$h" | cut -c1-8) (verified against BUILD-XENVCHAN.sha256)"
		;;
	unpinned)
		[ "${ALLOW_UNPINNED_XENVCHAN:-0}" = 1 ] || { echo "unpinned XENVCHAN check requires ALLOW_UNPINNED_XENVCHAN=1" >&2; return 1; }
		echo "libxenvchan: $(echo "$h" | cut -c1-8) (UNPINNED override; provenance not verified)"
		;;
	*)
		echo "invalid XENVCHAN mode" >&2
		return 1
		;;
	esac
}

bl_qvhci_sysdir() {
	[ "${QVHCI:-1}" = 0 ] && { echo none; return 0; }
	q=${QVHCI_SYSDIR:-}
	[ -n "$q" ] && [ -f "$q/sys/param.h" ] || { echo "QVHCI_SYSDIR (${q:-unset}) has no sys/param.h (set QVHCI_SYSDIR=<opnsense-src>/sys or QVHCI=0 to omit USB attach)" >&2; return 1; }
	echo "$q"
}

bl_lab_repo_files() { echo /usr/local/etc/pkg/keys/qubes-extra-repo.pub /usr/local/etc/pkg/repos/qubes.conf; }
bl_lab_repo_on() { [ "${LAB_REPO:-0}" != 0 ] && [ "${INCLUDE_LAB_REPO:-1}" != 0 ]; }

# Check regular payload files only. Never print the matching contents.
bl_release_guard() (
	find "$1" -type f -exec sh -c '
		for file do
			case "$file" in *.sec) exit 1 ;; esac
			grep -aE "/build/|-----BEGIN [A-Z ]*PRIVATE KEY-----|signify secret key" "$file" >/dev/null
			[ "$?" = 1 ] || exit 1
		done
	' sh {} +
)
