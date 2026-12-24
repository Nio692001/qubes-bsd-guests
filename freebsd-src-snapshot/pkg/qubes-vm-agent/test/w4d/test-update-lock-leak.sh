#!/bin/sh
set -eu
base=$(cd "$(dirname "$0")/../../files/opt/qubes/libexec" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/db"
touch "$t/.qubes-test-hooks"
export QUBES_TEST_ROOT=$t
sed -n '/^qubes_unlock() {/, $p' "$base/qubes-update-env" | sed "s|/var/db/qubes|$t/db|g" > "$t/env"
echo 'qubes_ours() { echo qubes-vm-agent; }' >> "$t/env"
sed "s|/opt/qubes/libexec/qubes-update-env|$t/env|" "$base/upgrades-installed-check" > "$t/check"
cat > "$t/pkg" <<'EOF'
#!/bin/sh
case $1 in
info) [ "$2" = -e ] && [ "$3" = qubes-vm-agent ] ;;
query) if [ -f "$T/locked" ]; then echo 1; else echo 0; fi ;;
lock) touch "$T/locked" ;;
unlock) rm "$T/locked"; echo unlocked >> "$T/log" ;;
upgrade) echo 'Your packages are up to date'; exit 9 ;;
esac
EOF
chmod +x "$t/pkg"
echo qubes-vm-agent > "$t/db/update-locked"; touch "$t/locked"
rc=0
T=$t PATH="$t:$PATH" QUBES_UPDATE_LOCK=1 sh "$t/check" skip-refresh > "$t/out" 2>/dev/null || rc=$?
[ "$rc" = 9 ] && [ ! -s "$t/out" ] && [ ! -f "$t/locked" ] && [ ! -e "$t/db/update-locked" ] || exit 1
[ "$(wc -l < "$t/log")" -eq 2 ]
# Termination runs the cleanup trap. An uncatchable kill leaves a journal for the next run.
export PATH="$t:$PATH" T=$t
for sig in TERM KILL; do
    rc=0
    sh -c '. "$T/env"; qubes_recover_locks && qubes_lock_ours qubes-vm-agent || exit 2; kill -"$1" "$$"' sh "$sig" 2>/dev/null || rc=$?
    [ "$rc" != 0 ]
    if [ "$sig" = KILL ]; then
        [ -f "$t/locked" ] && [ -s "$t/db/update-locked" ] || exit 1
        sh -c '. "$T/env"; qubes_recover_locks'
    fi
    [ ! -f "$t/locked" ] && [ ! -f "$t/db/update-locked" ] || exit 1
done
# A deleted package recorded in the lock journal must not block recovery of remaining packages.
printf 'qubes-vm-removed\nqubes-vm-agent\n' > "$t/db/update-locked"
touch "$t/locked"
sh -c '. "$T/env"; qubes_recover_locks'
[ ! -f "$t/locked" ] && [ ! -e "$t/db/update-locked" ] || exit 1
echo PASS
