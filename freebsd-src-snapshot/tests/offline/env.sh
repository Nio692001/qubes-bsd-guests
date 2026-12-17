#!/bin/sh
# . tests/offline/env.sh  (2026-12-16): puts the offline stand-ins (bin/pkg, bin/bsdtools as sha256, stat,
# sed, file, sysctl, kenv) first in PATH through a scratch directory of links, so the FreeBSD package suites run
# unchanged on a Linux workstation. Sets OFFLINE_BIN; the caller removes it (offline_cleanup).
_od=$(cd "$(dirname "${OFFLINE_ENV_SELF:-$0}")" && pwd)
[ -f "$_od/bin/pkg" ] || _od=$(cd "$(dirname "$0")/offline" 2>/dev/null && pwd)
OFFLINE_HOME=$_od
OFFLINE_BIN=$(mktemp -d "${TMPDIR:-/tmp}/offline-bin.XXXXXX") || exit 1
ln -s "$OFFLINE_HOME/bin/pkg" "$OFFLINE_BIN/pkg"
for _n in sha256 stat sed file sysctl kenv; do ln -s "$OFFLINE_HOME/bin/bsdtools" "$OFFLINE_BIN/$_n"; done
command -v strings >/dev/null 2>&1 || ln -s "$OFFLINE_HOME/bin/bsdtools" "$OFFLINE_BIN/strings"

PATH=$OFFLINE_BIN:$PATH; export PATH OFFLINE_BIN OFFLINE_HOME
offline_cleanup() { [ -n "${OFFLINE_BIN:-}" ] && [ -d "$OFFLINE_BIN" ] && rm -rf "$OFFLINE_BIN"; }

# Also support direct invocation: tests/offline/env.sh command [arguments...]
if [ "${0##*/}" = env.sh ]; then
	trap offline_cleanup EXIT
	[ "$#" -gt 0 ] || { echo "usage: $0 command [args...]" >&2; exit 64; }
	"$@"
	exit $?
fi
