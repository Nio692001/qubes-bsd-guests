#!/bin/sh
# build-lib.sh: functions build-pkg.sh sources (2026-12-16). Kept apart so the offline suite
# (test/unit/test-build-lib.sh) can run each one on a scratch stage on FreeBSD or Linux.
# Every function prints its reason and returns non-zero on refusal.
#   bl_sha FILE                       sha256 (FreeBSD sha256 -q, else sha256sum)
#   bl_xenvchan_pick AR               libxenvchan path and mode ("PATH MODE")
#   bl_xenvchan_check FILE MODE       verify pinned/source libxenvchan or report unpinned override
#   bl_qvhci_sysdir                   kernel sys tree for qvhci.ko: QVHCI_SYSDIR; QVHCI=0 -> "none"
#   bl_lab_repo_files                 extra repo files omitted when LAB_REPO=0
#   bl_lab_repo_on                    returns 0 when extra repo files should stay staged
XENVCHAN_PIN=75418f834bbc7a949e75036b9aa4f84caa0f08673560a6850a147cfd8a1616bf

bl_sha() (
	if command -v sha256 >/dev/null; then sha256 -q "$1"
	else sum=$(sha256sum < "$1") || return 1; echo "${sum%% *}"; fi
)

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
	[ -n "$q" ] && [ -f "$q/sys/param.h" ] || { echo "QVHCI_SYSDIR (${q:-unset}) has no sys/param.h (set QVHCI_SYSDIR=<freebsd-src>/sys or QVHCI=0 to omit USB attach)" >&2; return 1; }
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
