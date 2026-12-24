#!/bin/sh
set -eu
U=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
printf '#!/bin/sh\necho 0\n' > "$T/id"
cp "$T/id" "$T/qubes-fs-tree-check"
cat > "$T/send" <<'SEND'
#!/bin/sh
echo "$@" > "$T/sent"
exit "${SEND_RC:-0}"
SEND
cat > "$T/rm" <<'RM'
#!/bin/sh
[ "${FAIL_REMOVE:-0}" = 0 ] || exit 9
exec /bin/rm "$@"
RM
export T
chmod +x "$T"/*
for script in "$U/qvm-copy.in" "$U/../agent/qubes-vm-agent/overlay-0618/usr/local/bin/qvm-copy"; do
	sed -e 's|^PATH=|PATH=$T:|' -e 's|^LX=.*|LX=$T|' -e 's|^QCV=.*|QCV=$T/send|' "$script" > "$T/qvm-copy"
	cp "$T/qvm-copy" "$T/qvm-move"
	mkdir "$T/src dir"; touch "$T/src dir/file"; ln -s file "$T/src dir/link"
	rm -f "$T/sent"
	if PATH="$T:$PATH" sh "$T/qvm-move" --ignore-symlinks "$T/src dir/" 2>"$T/log"; then exit 1; fi
	[ ! -e "$T/sent" ] && [ -L "$T/src dir/link" ] && [ -f "$T/src dir/file" ] || exit 1
	echo "PASS move refuses ignored symlinks"
	sh "$T/qvm-copy" --ignore-symlinks "$T/src dir"
	grep -q -- --ignore-symlinks "$T/sent"
	echo "PASS copy still accepts ignore"
	if FAIL_REMOVE=1 sh "$T/qvm-move" "$T/src dir" 2>"$T/log"; then exit 1; fi
	grep -qi 'remov' "$T/log"
	[ -L "$T/src dir/link" ]
	echo "PASS failed removal reported"
	if SEND_RC=7 sh "$T/qvm-move" "$T/src dir"; then exit 1; else [ "$?" = 7 ]; fi
	[ -L "$T/src dir/link" ]
	echo "PASS sender failure retains source"
	sh "$T/qvm-move" --ignore-symlinks --no-ignore-symlinks "$T/src dir"
	[ ! -e "$T/src dir" ]
	echo "PASS move after option reset"
done
