#!/bin/sh
set -eu
file=$(dirname "$0")/../../../template/mkimg-tmplx-openbsd-rel.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed -n '/^select_package() {/,/^}/p' "$file" > "$t/functions"
. "$t/functions"
REPO=$t
touch "$t/qubes-vm-agent-0.1.9.tgz" "$t/qubes-vm-agent-0.1.10.tgz"
[ "$(select_package qubes-vm-agent)" = "$t/qubes-vm-agent-0.1.10.tgz" ]
if select_package missing; then exit 1; fi
echo PASS
