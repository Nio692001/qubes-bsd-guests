#!/bin/sh
set -eu
U=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export B="$T/build"
mkdir -p "$B/o" "$B/w" "$T/bin"
touch "$B/o/keep" "$B/w/keep"
cd "$T"
cp "$U"/*.in "$U"/*.patch "$U"/gui-fatal-stderr.c "$U"/f3-build.sh .
mkdir qubes-rpc qrexec-lib
tar -cf utils.tar qrexec-lib
tar -czf agent.tar.gz qubes-rpc
sed 's/ = .*/ = fixture/' "$U/SHA256" > SHA256
for tool in id uname patch sha256 cc mv; do
	cat > "bin/$tool" <<'STUB'
#!/bin/sh
case ${0##*/} in
id) echo 0 ;;
uname) echo OpenBSD ;;
patch) cat >/dev/null; [ "$FAIL" != patch ] ;;
sha256) echo fixture ;;
mv)
	if [ "$FAIL" = publish ] && [ "${1##*/}" = o ] && [ "$2" = "$B/o" ]; then exit 1; fi
	exec /bin/mv "$@" ;;
cc)
	[ "$FAIL" != cc ] || exit 1
	[ "$1" != --version ] || exit 0
	while [ "$1" != -o ]; do shift; done
	echo binary > "$2"; chmod +x "$2" ;;
esac
STUB
	chmod +x "bin/$tool"
done
export PATH="$T/bin:$PATH"
FAIL=none sh f3-build.sh --dry-run >log
grep -q 'DRY RUN PASS' log
[ -f "$B/o/keep" ]; [ -f "$B/w/keep" ]
echo "PASS dry run preserves work and output"
for fail in patch cc publish; do
	if FAIL=$fail sh f3-build.sh >log; then exit 1; fi
	[ -f "$B/o/keep" ]; [ -f "$B/w/keep" ]
	echo "PASS $fail failure preserves output"
done
B="$T/build with spaces"
mkdir -p "$B/w" "$B/o"; touch "$B/w/keep" "$B/o/keep"
FAIL=none sh f3-build.sh >log
[ ! -e "$B/o/keep" ]; [ -s "$B/o/r06-f3-openbsd.tar" ]
[ -f "$B/w/keep" ]; [ "$(ls -A "$B" | wc -l)" -eq 2 ]
echo "PASS successful build replaces output and cleans staging"
