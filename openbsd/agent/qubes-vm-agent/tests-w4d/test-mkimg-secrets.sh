#!/bin/sh
set -eu
base=$(cd "$(dirname "$0")/../../../.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
M=$t/image
for file in "$base/openbsd/template/mkimg-tmplx-openbsd-rel.sh" "$base/freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh"; do
    sed -n '/^clean_instance() {/,/^}/p' "$file" > "$t/check"
    [ -s "$t/check" ]
    . "$t/check"
    mkdir -p "$M/etc/ssh" "$M/var/db" "$M/home/a" "$M/root"
    touch "$M/etc/hostid" "$M/etc/soii.key" "$M/var/db/entropy" "$M/home/a/.history" "$M/etc/ssh/ssh_host_test_key"
    ln -s "$t/out" "$M/root/.sh_history"
    clean_instance
    [ -z "$(find "$M" ! -type d -print)" ]
done
echo PASS
