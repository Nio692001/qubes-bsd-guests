#!/bin/sh
set -eu
guard=$(dirname "$0")/../pkg/fortune-guard.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
D="$t/image root"
mkdir -p "$D/usr/share/skel" "$D/root" "$D/home/test"
printf '%s\n' 'if [ -x /usr/games/fortune ] ; then' 'fi' > "$t/original"
cp "$t/original" "$D/usr/share/skel/dot.profile"
cp "$t/original" "$D/home/test/.profile"
cp "$t/original" "$D/root/.profile"
test "$(DESTDIR="$D" sh "$guard")" = 2
grep -Fq 'if [ -t 1 ] && [' "$D/root/.profile"
cmp "$D/root/.profile.pre-gui10b" "$t/original"
cmp "$D/home/test/.profile" "$t/original"
test "$(DESTDIR="$D" sh "$guard")" = 0
for suffix in '' .g10b .pre-gui10b; do
	rm -f "$D/root"/.profile*
	cp "$t/original" "$t/target"
	if [ -n "$suffix" ]; then cp "$t/original" "$D/root/.profile"; fi
	ln -s "$t/target" "$D/root/.profile$suffix"
	test "$(DESTDIR="$D" sh "$guard")" = 0
	cmp "$t/target" "$t/original"
	test -L "$D/root/.profile$suffix"
done
ln -s "$D" "$t/link"
if DESTDIR="$t/link/." sh "$guard" >/dev/null 2>&1; then exit 1; fi
test -z "$(find "$D" -name '.fortune-*')"
echo 'PASS fortune-guard'
