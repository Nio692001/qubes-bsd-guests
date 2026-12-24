#!/bin/sh
set -eu
file=$(cd "$(dirname "$0")/../../../.." && pwd)/build/image/mkimg-tmplx-freebsd-rel.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed -n '/^verify_sha256_entry() {/,/^}/p' "$file" > "$t/functions"
[ -s "$t/functions" ]
if ! command -v sha256 >/dev/null 2>&1; then
	sha256() {
		[ "$1" = -q ] || return 2
		s=$(sha256sum < "$2") || return 1
		echo "${s%% *}"
	}
fi
. "$t/functions"
mkdir -p "$t/usr/local/libexec/qubes"
printf 'pkg-data\n' > "$t/a.pkg"
printf 'tray-data\n' > "$t/usr/local/libexec/qubes/qubes-network-tray"
ln -s "$t/a.pkg" "$t/link.pkg"
ha=$(sha256 -q "$t/a.pkg")
ht=$(sha256 -q "$t/usr/local/libexec/qubes/qubes-network-tray")
badh=$(printf '0%.0s' $(seq 1 64))

printf 'SHA256 (a.pkg) = %s\n' "$ha" > "$t/bsd.cat"
printf 'SHA256 (usr/local/libexec/qubes/qubes-network-tray) = %s\n' "$ht" >> "$t/bsd.cat"
verify_sha256_entry "$t" "$t/bsd.cat" "a.pkg"
verify_sha256_entry "$t" "$t/bsd.cat" "usr/local/libexec/qubes/qubes-network-tray"

printf '%s a.pkg\n' "$ha" > "$t/rev.cat"
verify_sha256_entry "$t" "$t/rev.cat" "a.pkg"

printf '%s  a.pkg\n' "$ha" > "$t/gnu.cat"
verify_sha256_entry "$t" "$t/gnu.cat" "a.pkg"

printf 'SHA256 (a.pkg) = %s\n' "$badh" > "$t/wrong.cat"
printf 'SHA256 (a.pkg) = %s\nSHA256 (a.pkg) = %s\n' "$ha" "$ha" > "$t/dup.cat"
printf 'SHA256 (a.pkg) = nothex\n' > "$t/badhex.cat"
printf 'SHA256 (link.pkg) = %s\n' "$ha" > "$t/link.cat"
ln -s "$t/bsd.cat" "$t/catlink"

for spec in \
    "$t/wrong.cat:a.pkg" \
    "$t/bsd.cat:missing.pkg" \
    "$t/dup.cat:a.pkg" \
    "$t/badhex.cat:a.pkg" \
    "$t/link.cat:link.pkg" \
    "$t/catlink:a.pkg"; do
	c=${spec%%:*}; rel=${spec#*:}
	if verify_sha256_entry "$t" "$c" "$rel"; then
		echo "FAIL accepted $spec" >&2
		exit 1
	fi
done
echo PASS
