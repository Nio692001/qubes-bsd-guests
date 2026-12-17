#!/bin/sh
# test-agent-rpc.sh [RPC_SCRIPT] (2026-12-16): offline checks for post-install.d/10-qubes-agent-rpc.sh, including
# dangling /dev/tcp/* and /dev/tcp6/* socket-RPC symlinks (qubes.ConnectTCP) while excluding arbitrary dangling links
# and backup suffixes (*.pkgsave, etc.).
# Last line: TEST-AGENT-RPC: n pass, m fail.
set -u
D=$(cd "$(dirname "$0")" && pwd)
RS=$(realpath "${1:-$D/../../files/etc/qubes/post-install.d/10-qubes-agent-rpc.sh}") || exit 1
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
W=$(mktemp -d "${TMPDIR:-/tmp}/arpc.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

R=$W/root
mkdir -p "$R/opt/qubes/bin" "$R/etc/qubes-rpc" "$R/stub"
printf '#!/bin/sh\necho full\n' > "$R/opt/qubes/bin/qubesdb-read"
printf '#!/bin/sh\nfor a in "$@"; do echo "$a"; done > "%s/req"\n' "$R" > "$R/opt/qubes/bin/qvm-features-request"
printf '#!/bin/sh\nexit 1\n' > "$R/stub/kldstat"
cp "$R/stub/kldstat" "$R/stub/kldload"
printf '#!/bin/sh\nexit 0\n' > "$R/etc/qubes-rpc/qubes.UpdatesProxy"
ln -s /dev/tcp/127.0.0.1 "$R/etc/qubes-rpc/qubes.ConnectTCP"
ln -s /dev/tcp6/::1 "$R/etc/qubes-rpc/qubes.ConnectTCP6"
ln -s /dev/tcp/127.0.0.1 "$R/etc/qubes-rpc/qubes.ConnectTCP.pkgsave"
ln -s /nonexistent/rpc-target "$R/etc/qubes-rpc/qubes.BrokenLink"
chmod 755 "$R/opt/qubes/bin/qubesdb-read" "$R/opt/qubes/bin/qvm-features-request" \
	"$R/stub/kldstat" "$R/stub/kldload" "$R/etc/qubes-rpc/qubes.UpdatesProxy"

sed -e "s|/opt/qubes|$R/opt/qubes|g" -e "s|/etc/qubes-rpc|$R/etc/qubes-rpc|g" \
	-e "s|/usr/local/etc/qubes-rpc|$R/usr/local/etc/qubes-rpc|g" "$RS" > "$W/rpc.sh"

env PATH="$R/stub:$PATH" sh "$W/rpc.sh" > "$W/out" 2>&1
rc=$?
[ $rc = 0 ] && ok "R1 script exits 0" || no "R1 rc=$rc"
grep -qx 'supported-rpc.qubes.ConnectTCP=1' "$R/req" && ok "R2 dangling /dev/tcp/127.0.0.1 symlink advertised" || no "R2 $(tr '\n' ' ' < "$R/req")"
grep -qx 'supported-rpc.qubes.ConnectTCP6=1' "$R/req" && ok "R3 dangling /dev/tcp6/::1 symlink advertised" || no "R3 $(tr '\n' ' ' < "$R/req")"
grep -qx 'supported-rpc.qubes.UpdatesProxy=1' "$R/req" && ok "R4 executable service advertised" || no "R4 $(tr '\n' ' ' < "$R/req")"
! grep -q 'pkgsave' "$R/req" && ok "R5 .pkgsave symlink excluded" || no "R5 $(tr '\n' ' ' < "$R/req")"
! grep -q 'BrokenLink' "$R/req" && ok "R6 arbitrary dangling symlink excluded" || no "R6 $(tr '\n' ' ' < "$R/req")"
echo "TEST-AGENT-RPC: $pass pass, $fail fail"; [ $fail = 0 ]
