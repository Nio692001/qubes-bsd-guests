#!/bin/sh
set -eu
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cp "$(dirname "$0")/qbuild.sh" "$T"
mkdir "$T/tools"
for cmd in cc ar ln; do
	cat > "$T/tools/$cmd" <<'STUB'
#!/bin/sh
case "${0##*/}:$1:$FAIL" in cc:-o:link|ar:*:archive|ln:*:symlink) exit 1 ;; esac
exit 0
STUB
	chmod +x "$T/tools/$cmd"
done
export PATH="$T/tools:$PATH"
for FAIL in link archive symlink none; do
	export FAIL
	if sh "$T/qbuild.sh" >"$T/out" 2>&1; then
		[ "$FAIL" = none ]; grep -qx qbuild-ok "$T/out"
	else
		[ "$FAIL" != none ]; if grep -qx qbuild-ok "$T/out"; then exit 1; fi
	fi
	echo "PASS qbuild $FAIL"
done
