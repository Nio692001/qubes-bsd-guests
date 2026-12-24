#!/bin/sh
set -eu
base=$(cd "$(dirname "$0")/../../../.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
for file in "$base/openbsd/template/mkimg-tmplx-openbsd-rel.sh" "$base/freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh"; do
    sed -n '/^clean_instance() {/,/^}/p' "$file" > "$t/check"
    [ -s "$t/check" ]
    . "$t/check"
    # Case 1: /var/db/entropy as a regular file and /boot as a regular bootloader file (OpenBSD).
    M=$t/obsd
    mkdir -p "$M/etc/ssh" "$M/var/db" "$M/home/a" "$M/root"
    printf 'bootloader\n' > "$M/boot"
    touch "$M/etc/hostid" "$M/etc/soii.key" "$M/var/db/entropy" "$M/home/a/.history" "$M/etc/ssh/ssh_host_test_key"
    ln -s "$t/out" "$M/root/.sh_history"
    clean_instance
    [ -f "$M/boot" ] && [ "$(cat "$M/boot")" = bootloader ]
    [ "$(find "$M" ! -type d -print)" = "$M/boot" ]
    # Case 2: /boot and /var/db/entropy as directories containing entropy files (FreeBSD).
    M=$t/fbsd
    mkdir -p "$M/etc/ssh" "$M/boot" "$M/var/db/entropy" "$M/home/a" "$M/root"
    touch "$M/etc/hostid" "$M/etc/soii.key" "$M/boot/entropy" "$M/var/db/entropy/seed1" "$M/home/a/.history" "$M/etc/ssh/ssh_host_test_key"
    ln -s "$t/out" "$M/root/.sh_history"
    clean_instance
    [ -z "$(find "$M" ! -type d -print)" ]
    rm -rf "$t/obsd" "$t/fbsd"
done
echo PASS
