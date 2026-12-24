#!/bin/sh
set -eu
base=$(cd "$(dirname "$0")/../../../../.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
opn=$base/opnsense-src-snapshot/pkg/qubes-vm-agent
. "$opn/lib/build-lib.sh"
unset OPNSENSE_GUEST_DIR
mkdir "$t/payload"
echo clean > "$t/payload/file"
bl_release_guard "$t/payload"
echo /build/ > "$t/payload/file"
if bl_release_guard "$t/payload"; then exit 1; fi
mkdir -p "$t/opnsense/guest" "$t/repo"
if bl_opn_guest_dir "" "$t/repo" >/dev/null 2>&1; then exit 1; fi
if sh "$opn/build-pkg.sh" freebsd none "$t/out" >/dev/null 2>&1; then exit 1; fi
[ ! -e "$t/out" ]
for os in freebsd opnsense; do
    . "$base/$os-src-snapshot/pkg/source-lib.sh"
    digest() { echo fixture; }
    git() { echo "$*" > "$t/applied"; }
    die() { exit 1; }
    printf 'fixture name.patch' > "$t/series"
    apply_series "$t/repo" "$t" "$t/series"
    grep -Fq name.patch "$t/applied"
    rm "$t/applied"
done
for runner in "$base"/openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-run \
    "$base"/*-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-update-run; do
    sed -n '/^run() {/,/^}/p' "$runner" > "$t/run"
    . "$t/run"
    LOGDIR=$t LOG=$t/log show=1 quiet=0
    log() { :; }
    for code in "" invalid; do
        cat() { echo "$code"; }
        rc=0; run true || rc=$?
        [ "$rc" = 1 ]
        unset -f cat
    done
done
echo PASS
