#!/bin/sh
# fortune-guard.sh -- make FreeBSD's login fortune (dot.profile / .login,
# skel and root only) run only on a terminal, so the agent's commands as the user (login
# shells) don't print tip text in front of service output. DESTDIR= for an image root.
# Prints the number of files changed; originals kept once as <file>.pre-gui10b.
D=${DESTDIR:-}
fail() { echo "fortune-guard: $*" >&2; exit 1; }
n=0
umask 077
tmp=
trap '[ -z "$tmp" ] || rm -rf -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
while :; do
	case "$D" in
	*/) D=${D%/} ;;
	*/.) D=${D%/.} ;;
	*) break ;;
	esac
done
[ ! -L "$D" ] || fail "linked image root"
for f in "$D"/usr/share/skel/dot.profile "$D"/usr/share/skel/dot.login "$D"/root/.profile "$D"/root/.login; do
	case $f in
	"$D"/usr/*) [ ! -L "$D/usr" ] && [ ! -L "$D/usr/share" ] || continue ;;
	esac
	dir=${f%/*}
	[ ! -L "$dir" ] && [ ! -L "$f" ] && [ -f "$f" ] || continue
	[ ! -L "$f.g10b" ] && [ ! -L "$f.pre-gui10b" ] || continue
	grep -q '^[^#]*fortune' "$f" || continue
	grep -q 'qubes-gui: fortune only on a terminal' "$f" && continue
	tmp=$(mktemp -d "$dir/.fortune-XXXXXXXX") || fail "mktemp"
	[ ! -L "$tmp" ] && chmod 700 "$tmp" || fail "unsafe directory"
	out=$(mktemp "$tmp/profile-XXXXXXXX") || fail "mktemp"
	[ ! -L "$out" ] && cp -p "$f" "$out" || fail "copy $f"
	awk '
	/^if \[ -x [^ ]*fortune \] ; then/ { print "# qubes-gui: fortune only on a terminal"; sub(/^if \[/, "if [ -t 1 ] \\&\\& [") }
	/^if *\( *-x [^)]*fortune *\)/ { print "# qubes-gui: fortune only on a terminal"; sub(/\)/, " \\&\\& { tty -s } )") }
	{ print }' "$f" > "$out" || fail "edit $f"
	if [ ! -e "$f.pre-gui10b" ]; then
		ln "$f" "$f.pre-gui10b" || fail "backup $f"
	else
		[ -f "$f.pre-gui10b" ] || fail "backup $f"
	fi
	mv -f "$out" "$f" || fail "replace $f"
	rmdir "$tmp" || fail "cleanup"
	tmp=
	n=$((n + 1))
done
echo $n
