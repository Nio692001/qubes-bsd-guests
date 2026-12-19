#!/bin/sh
# fortune-guard.sh -- make FreeBSD's login fortune (dot.profile / .login,
# skel and existing homes) run only on a terminal, so the agent's commands as the user (login
# shells) don't print tip text in front of service output. DESTDIR= for an image root.
# Prints the number of files changed; originals kept once as <file>.pre-gui10b.
D=${DESTDIR:-}
fail() { echo "fortune-guard: $*" >&2; exit 1; }
n=0
for f in $D/usr/share/skel/dot.profile $D/usr/share/skel/dot.login $D/home/*/.profile $D/home/*/.login $D/root/.profile $D/root/.login; do
	[ -f "$f" ] || continue
	grep -q '^[^#]*fortune' "$f" || continue
	grep -q 'qubes-gui: fortune only on a terminal' "$f" && continue
	[ -f "$f.pre-gui10b" ] || cp -p "$f" "$f.pre-gui10b"
	awk '
	/^if \[ -x [^ ]*fortune \] ; then/ { print "# qubes-gui: fortune only on a terminal"; sub(/^if \[/, "if [ -t 1 ] \\&\\& [") }
	/^if *\( *-x [^)]*fortune *\)/ { print "# qubes-gui: fortune only on a terminal"; sub(/\)/, " \\&\\& { tty -s } )") }
	{ print }' "$f" > "$f.g10b" || fail "edit $f"
	cat "$f.g10b" > "$f" && rm -f "$f.g10b"; n=$((n + 1))
done
echo $n
