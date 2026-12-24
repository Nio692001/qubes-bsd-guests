#!/bin/sh
set -eu
file=$(dirname "$0")/../../../template/mkimg-tmplx-openbsd-rel.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed -n '/^validate_repo_key() {/,/^}/p' "$file" > "$t/functions"
[ -s "$t/functions" ]
. "$t/functions"
touch "$t/qubes-lab-80-pkg.pub"
touch "$t/openbsd-80-pkg.pub"
touch "$t/qubes-lab-80.pub"
touch "$t/-pkg.pub"
touch "$t/bad name-pkg.pub"
touch "$t/bad;name-pkg.pub"
ln -s "$t/qubes-lab-80-pkg.pub" "$t/link-pkg.pub"
validate_repo_key "$t/qubes-lab-80-pkg.pub"
for bad in \
    "$t/openbsd-80-pkg.pub" \
    "$t/link-pkg.pub" \
    "$t/qubes-lab-80.pub" \
    "$t/-pkg.pub" \
    "$t/missing-pkg.pub" \
    "$t/bad name-pkg.pub" \
    "$t/bad;name-pkg.pub"; do
	if validate_repo_key "$bad"; then
		echo "FAIL accepted $bad" >&2
		exit 1
	fi
done
echo PASS
