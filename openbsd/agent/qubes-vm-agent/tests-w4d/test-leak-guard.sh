#!/bin/sh
set -eu
guard=$(dirname "$0")/../../release/leak-guard.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir "$t/src"
export LEAK_GUARD_PATTERNS="$t/patterns"
check() {
    tar czf "$t/a pkg.tgz" -C "$t/src" .
    rc=0
    sh "$guard" "$t/a pkg.tgz" > "$t/log" 2>&1 || rc=$?
    if [ "$1" = ok ]; then [ "$rc" = 0 ] && grep -q 'LEAK-GUARD OK' "$t/log"
    else [ "$rc" != 0 ] && grep -q 'LEAK-GUARD FAIL' "$t/log" && ! grep -q 'LEAK-GUARD OK' "$t/log"; fi
}
echo 'unclosed(' > "$t/patterns"
check fail
echo /build/ > "$t/src/file"
check fail
: > "$t/patterns"
check fail
mv "$t/src/file" "$t/out"
ln -s "$t/out" "$t/src/link"
check ok
echo 'untrusted comment: signify secret key' > "$t/src/fixture"
check fail
: > "$t/src/fixture.sec"
rm "$t/src/fixture"
check fail
echo PASS
