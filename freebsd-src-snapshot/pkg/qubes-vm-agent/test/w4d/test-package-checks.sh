#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../package-checks.sh"
[ -n "$(echo 'pkill -F pid' | unscoped)" ]
[ -z "$(echo 'pgrep -U 0 -F pid' | unscoped)" ]
# A supervisor can die without leaving its pid file. Never start over a live child.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
R=$tmp
sed -n '/^qubes_agent_stop()/,/^}/p' "$here/../../rc.d/qubes_agent" > "$tmp/stop"
. "$tmp/stop"
stop_root() { echo "$*" >> "$tmp/stops"; }
qubes_agent_stop
grep -Fxq -- '-x qrexec-agent' "$tmp/stops"
grep -Fxq -- '-x qubesdb-daemon' "$tmp/stops"
echo PASS
