#!/bin/sh
# Offline host tests. Python 3 is only used to bind real Unix sockets.
set -eu
cd "$(dirname "$0")/../.."
root=$PWD
gui=$root/common/gui-agent-bsd
qrexec=$root/common/qrexec-bsd/series/qubes-core-qrexec
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drop2-2.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cd "$tmp"
git init -q --object-format=sha1
passed=0 failed=0
check() {
	name=$1
	shift
	# Run each case with errexit outside an if/&& list so no assertion is skipped.
	set +e
	(set -e; "$@")
	result=$?
	set -e
	if [ "$result" = 0 ]; then
		echo "ok - $name"
		passed=$((passed + 1))
	else
		echo "FAIL - $name" >&2
		failed=$((failed + 1))
	fi
}

for patch in "$gui"/0002-*.patch "$gui"/0003-*.patch; do
	check "apply ${patch##*/}" git apply --check "$patch"
	[ "$failed" = 0 ] || exit 1
	# Preserve the context spaces inside the nested gntshr-fd.patch.
	git apply --whitespace=nowarn "$patch"
done

metadata() {
	lines=$(awk 'END {print NR}' "$1")
	blob=$(git hash-object "$1")
	awk -v path="$1" -v blob="$blob" -v lines="$lines" '
		/^diff --git / { active = ($4 == "b/" path) }
		active && /^index / { hash = ($2 == "0000000000000000000000000000000000000000.." blob) }
		active && /^@@ / { count = ($0 == "@@ -0,0 +1," lines " @@") }
		END { exit !(hash && count) }
	' "$gui"/0002-*.patch
}
keymap=bsd/gui5/qubes-keymap
desktop=bsd/gui5/rpc/qubes-desktop-run
waiter=bsd/qubes-rpc/qubes.WaitForSession
rc=bsd/rc.d/qubes_gui.openbsd
runxorg=bsd/qubes-run-xorg
xorg=bsd/xorg-qubes.conf.template
selftest=bsd/gui5/qubes-gui-selftest
appmenus=bsd/gui5/rpc/qubes.GetAppmenus
for file in "$keymap" "$desktop" "$waiter" "$rc" "$runxorg" "$xorg" "$selftest" "$appmenus"; do
	check "line count and blob $file" metadata "$file"
done
for file in "$keymap" "$desktop" "$waiter" "$rc" "$runxorg" "$selftest" "$appmenus" bsd/gui5/qubes-gui-svccheck; do
	check "syntax $file" sh -n "$file"
done
check "selftest backgrounds StartApp" grep -Fq '(asuser "$R/qubes.StartApp $id" </dev/null > /dev/null 2>&1 &)' "$selftest"
xkb_options() {
	section=$(sed -n '/^Section "InputDevice"$/,/^EndSection$/p' "$xorg")
	echo "$section" | grep -Eq '^[[:space:]]*Option[[:space:]]+"XkbRules"[[:space:]]+"evdev"$'
	echo "$section" | grep -Eq '^[[:space:]]*Option[[:space:]]+"XkbModel"[[:space:]]+"pc105"$'
	echo "$section" | grep -Eq '^[[:space:]]*Option[[:space:]]+"CorePointer"[[:space:]]+"true"$'
	echo "$section" | grep -Eq '^[[:space:]]*Option[[:space:]]+"CoreKeyboard"[[:space:]]+"true"$'
}
check "Xorg input device uses evdev, pc105 and core roles" xkb_options

# Reconstruct only the original hunk contents, padding the missing C source
# with blank lines. This checks patch structure without an upstream checkout.
qrexec_diff() {
	stats=$(git apply --numstat "$1")
	[ "$stats" = "$(printf '39\t2\tagent/qrexec-agent.c')" ]
	grep -Fxq ' 1 file changed, 39 insertions(+), 2 deletions(-)' "$1"
	grep -Fq 'setsid()' "$1"
	grep -Fxq 'index ae3aa0c..3609036 100644' "$1"
	grep -Fxq '@@ -34,6 +34,9 @@' "$1"
	grep -Fxq '@@ -354,11 +357,45 @@ error:' "$1"
	mkdir agent
	awk '
		/^@@ / {
			split(substr($2, 2), range, ",")
			while (line < range[1] - 1) { print ""; line++ }
			hunk = 1
			next
		}
		/^-- $/ { exit }
		hunk && /^[ -]/ { print substr($0, 2); line++ }
	' "$1" > agent/qrexec-agent.c
	git apply --check "$1"
}
session_boundary() {
	awk '
		/^@@ -354,/ { in_exec = 1; next }
		in_exec && /^ #else$/ { getline; if ($0 == "+    (void)setsid();") session = NR }
		in_exec && /^     if \(prog\) / { rpc = NR }
		in_exec && /^\+    execl\(/ { shell = NR }
		END { exit !(session && session < rpc && rpc < shell) }
	' "$1"
}
check "qrexec diff and hunk counts" qrexec_diff "$qrexec"/0008-*.patch
check "setsid before both non-PAM paths" session_boundary "$qrexec"/0008-*.patch

# Redirect guest paths in copies only. Never call host X, su or rc.d tools.
mkdir bin run x11 log home
export HOME="$tmp/home" PATH="$tmp/bin:/bin:/usr/bin"
export XDG_DATA_HOME="$HOME/.local/share" XDG_DATA_DIRS="$tmp/data"
unset QREXEC_SERVICE_ARGUMENT terminal enabled
mkdir -p "$XDG_DATA_HOME/applications"
for file in "$keymap" "$waiter" "$rc" "$desktop" "$appmenus"; do
	sed -e 's|^PATH=.*|PATH="$PWD/bin:/bin:/usr/bin"|' \
	    -e 's|/tmp/.X11-unix|./x11|g;s|/var/run/qubes-rc-done|./run/qubes-rc-done|g;s|/var/run/qubes|./run|g;s|/var/log/qubes|./log|g' \
	    -e 's|/usr/local/bin/qubesdb-read|qubesdb-read|g' \
	    -e 's|^\. /etc/rc.d/rc.subr$|rc_cmd() { rc_pre; }|' \
	    -e 's|/etc/passwd|/dev/null|g' "$file" > "${file##*/}"
done
bind_socket() {
	python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"
}
bind_socket x11/X0
cat > bin/qubesdb-read <<'EOF'
#!/bin/sh
case "$1" in
/keyboard-layout) [ -f layout ] && cat layout ;;
/qubes-gui-enabled) echo "${enabled:-True}" ;;
/default-user) touch queried-user; echo guest ;;
/name) [ ! -e run/gui-agent.status ] || touch stale-at-read; echo guest ;;
/qubes-vm-persistence) echo full ;;
*) exit 1 ;;
esac
EOF
cat > bin/qubesdb-watch <<'EOF'
#!/bin/sh
[ "$1" = /keyboard-layout ] && [ -f next-layout ] && mv next-layout layout
EOF
cat > bin/pgrep <<'EOF'
#!/bin/sh
case "$*" in
"-U 0 -x qubes-gui") [ "$owner" = root ] ;;
"-x qubes-gui") [ "$owner" != absent ] ;;
*) exit 2 ;;
esac
EOF
# The first sleep ends a pending wait with a distinctive exit code.
echo 'exit 77' > bin/sleep
echo 'echo guest' > bin/id
echo 'exit 1' > bin/su
echo 'test -f property && echo "_QUBES_SESSION_UP = 1"' > bin/xprop
echo 'echo "$*" >> calls' > bin/setxkbmap
echo 'exit 0' > bin/logger
chmod +x bin/*

keyboard() {
	rm -f calls layout next-layout
	if [ "$1" != unset ]; then echo "$1" > layout; fi
	expected="-display :0 -rules evdev -model pc105 -layout $2"
	if [ "$#" = 3 ]; then
		echo "$3" > next-layout
		expected="$expected
-display :0 -rules evdev -model pc105 -layout de,us -variant nodeadkeys, -option"
	fi
	sh qubes-keymap
	[ "$(cat calls)" = "$expected" ]
}
check "US layout" keyboard 'us++' 'us -option'
check "German layout" keyboard 'de+nodeadkeys+' 'de,us -variant nodeadkeys, -option'
check "keyboard options" keyboard 'us++ctrl:nocaps' 'us -option -option ctrl:nocaps'
check "unset keyboard layout" keyboard unset 'us -option'
check "empty keyboard layout" keyboard '' 'us -option'
check "watched layout change" keyboard 'us++' 'us -option' 'de+nodeadkeys+'

readiness() {
	export owner=root enabled=True
	status=run/gui-agent.status
	marker=run/gui-session-up.guest
	rcdone=run/qubes-rc-done
	rm -f "$status" "$rcdone" run/rc-target property queried-user run/qrexec-server.guest.sock
	echo connected > "$status"
	touch "$marker" "$rcdone"
	case "$1" in
	missing) rm "$status" ;;
	starting|started|disconnected) echo "$1" > "$status" ;;
	symlink) mv "$status" run/target; ln -s target "$status" ;;
	nonroot) owner=guest ;;
	absent) owner=absent ;;
	no-marker) rm "$marker" ;;
	no-rc-done) rm "$rcdone" ;;
	rc-done-link) mv "$rcdone" run/rc-target; ln -s rc-target "$rcdone" ;;
	property) rm "$marker"; touch property ;;
	no-X0) mv x11/X0 x11/saved ;;
	fork-socket) rm "$status"; bind_socket run/qrexec-server.guest.sock ;;
	disabled) enabled=False; rm -f "$marker" "$status" "$rcdone" ;;
	esac
	actual=0
	sh qubes.WaitForSession || actual=$?
	if [ "$1" = no-X0 ]; then mv x11/saved x11/X0; fi
	if [ "$1" = disabled ]; then [ ! -e queried-user ]; fi
	[ "$actual" = "$2" ]
}
for state in missing starting started disconnected symlink nonroot absent no-marker no-rc-done rc-done-link no-X0 fork-socket; do
	check "wait for session rejects $state" readiness "$state" 77
done
for state in connected property disabled; do
	check "wait for session accepts $state" readiness "$state" 0
done
stale_status() {
	echo connected > run/gui-agent.status
	sh qubes_gui.openbsd start
	[ ! -e stale-at-read ]
	[ ! -e run/gui-agent.status ]
}
check "rc_pre clears stale status" stale_status

cat > bin/xterm <<'EOF'
#!/bin/sh
[ "$1" = -e ] || exit 1
shift
export terminal=yes
exec "$@"
EOF
cat > bin/probe <<'EOF'
#!/bin/sh
/bin/sleep 0.1
printf '%s\n' "$PATH" "$PWD" "${terminal:-no}" > "$report"
exit "$1"
EOF
chmod +x bin/probe bin/xterm
launch() {
	export report="$tmp/$1.report"
	entry="$XDG_DATA_HOME/applications/$1.desktop"
	wd=$tmp term=no
	case "$1" in
	link) ln -s "$tmp/target" "$entry"; entry=$tmp/target ;;
	terminal) term=yes ;;
	path) wd="$tmp/work dir"; mkdir "$wd" ;;
	esac
	{
		echo '[Desktop Entry]'
		echo "Exec=probe $2"
		if [ "$term" = yes ]; then echo 'Terminal=true'; fi
		if [ "$1" = path ]; then echo "Path=$wd"; fi
	} > "$entry"
	actual=0
	sh qubes-desktop-run "$1" || actual=$?
	[ "$actual" = "$2" ]
	# The delayed probe must already be finished when the launcher returns.
	[ -f "$report" ]
	for dir in /sbin /usr/sbin /usr/X11R6/bin; do
		case ":$(head -n 1 "$report"):" in *:"$dir":*) ;; *) exit 1 ;; esac
	done
	[ "$(sed -n 2p "$report")" = "$wd" ]
	[ "$(sed -n 3p "$report")" = "$term" ]
}
check "foreground launch, PATH and exit 0" launch regular 0
check "foreground exit 42" launch failure 42
check "symlinked desktop entry" launch link 0
check "Terminal=true" launch terminal 0
check "Path with spaces" launch path 0

symlink_guard() {
	mkdir -p "$tmp/data/applications" "$tmp/dummy_dir"
	rm -f "$tmp/bad.report"
	export report="$tmp/bad.report"
	ln -s "$tmp/nonexistent-entry" "$XDG_DATA_HOME/applications/shadowed.desktop"
	ln -s "$tmp/dummy_dir" "$XDG_DATA_HOME/applications/dirshadow.desktop"
	ln -s "$tmp/nonexistent-entry" "$XDG_DATA_HOME/applications/onlydangling.desktop"
	ln -s "$tmp/dummy_dir" "$XDG_DATA_HOME/applications/onlydirlink.desktop"
	cat > "$tmp/data/applications/shadowed.desktop" <<'EOF'
[Desktop Entry]
Exec=probe 0
EOF
	cat > "$tmp/data/applications/dirshadow.desktop" <<'EOF'
[Desktop Entry]
Exec=probe 0
EOF
	sh qubes-desktop-run shadowed
	[ -f "$report" ]
	rm -f "$report"
	sh qubes-desktop-run dirshadow
	[ -f "$report" ]
	ln -s "$tmp/data/applications/shadowed.desktop" "$XDG_DATA_HOME/applications/goodlink.desktop"
	out=$(sh qubes.GetAppmenus)
	echo "$out" | grep -qx 'goodlink.desktop:Exec=qubes-desktop-run goodlink.desktop'
	[ "$(echo "$out" | grep -c '^shadowed\.desktop:Exec=')" = 1 ]
	! echo "$out" | grep -qE '^(onlydangling|onlydirlink)\.desktop:'
}
check "symlinked entries skip dangling and dir symlinks in launcher and appmenus" symlink_guard

rpc_config_root() {
	dir=$root/openbsd/agent/qubes-vm-agent/files/etc/qubes/rpc-config
	ref=$tmp/force-root.ref
	extra=$tmp/force-root.extra
	printf "force-user='root'\n" > "$ref"
	printf "force-user='root'\n\n" > "$extra"
	for svc in qubes.PostInstall qubes.SetDateTime qubes.ResizeDisk qubes.InstallUpdatesGUI qubes.USBAttach qubes.USBDetach; do
		f=$dir/$svc
		[ -f "$f" ]
		[ ! -L "$f" ]
		cmp -s "$ref" "$f"
	done
	! cmp -s "$ref" "$extra"
}
check "root RPC services force user root in rpc-config" rpc_config_root

prepare_supervise() {
	_sd=$1
	_src=$2
	_loop_tail=${3:-"wait; exit 0"}
	mkdir -p "$_sd/sbin" "$_sd/libexec/qubes" "$_sd/log" "$_sd/run"
	sed -e '1s|^#!/bin/ksh|#!/bin/sh|' \
	    -e "s|^S=/usr/local/sbin; X=/usr/local/libexec/qubes|S=$_sd/sbin; X=$_sd/libexec/qubes|" \
	    -e "s|^L=/var/log/qubes|L=$_sd/log|" \
	    -e "s|^R=/var/run/qubes|R=$_sd/run|" \
	    -e 's|chown root:wheel \$R; ||' \
	    -e 's|sleep 2|sleep 0.1|' \
	    -e "s|sleep 5|$_loop_tail|" "$_src" > "$_sd/qubes-supervise"
	chmod +x "$_sd/qubes-supervise"
	cat > "$_sd/sbin/qubesdb-daemon" <<EOF
#!/bin/sh
exec python3 -B -c 'import os, sys; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0), int("QUBES_SUPERVISE_SID" in os.environ))); os.replace(p + ".tmp", p)' "$_sd/db.info"
EOF
	cat > "$_sd/libexec/qubes/qrexec-agent" <<EOF
#!/bin/sh
exec python3 -B -c 'import os, sys; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0), int("QUBES_SUPERVISE_SID" in os.environ))); os.replace(p + ".tmp", p)' "$_sd/qa.info"
EOF
	chmod +x "$_sd/sbin/qubesdb-daemon" "$_sd/libexec/qubes/qrexec-agent"
}

wait_sup_info() {
	_wsd=$1
	_wi=0
	while [ "$_wi" -lt 100 ]; do
		if [ -f "$_wsd/db.info" ] && [ -f "$_wsd/qa.info" ]; then return 0; fi
		/bin/sleep 0.05
		_wi=$((_wi + 1))
	done
	return 1
}

kill_sup_pids() {
	_ksd=$1
	shift
	for _kpid in "$@"; do
		kill -KILL "$_kpid" 2>/dev/null || :
	done
	if [ -f "$_ksd/pids" ]; then
		while read -r _kpid; do
			[ -n "$_kpid" ] || continue
			kill -KILL "$_kpid" 2>/dev/null || :
		done < "$_ksd/pids"
	fi
}

wait_sup_exit() {
	_esd=$1
	_ejob=$2
	_esid=$3
	_ei=0
	while [ "$_ei" -lt 60 ]; do
		if ! kill -0 "$_ejob" 2>/dev/null; then
			set +e
			wait "$_ejob"
			_erc=$?
			set -e
			if [ "$_erc" != 0 ]; then
				kill_sup_pids "$_esd" "$_esid"
				return 1
			fi
			return 0
		fi
		/bin/sleep 0.05
		_ei=$((_ei + 1))
	done
	kill -KILL "$_esid" "$_ejob" 2>/dev/null || :
	kill_sup_pids "$_esd"
	wait "$_ejob" 2>/dev/null || :
	return 1
}

assert_sup_isolated() {
	_asd=$1
	_c_pgid=$2
	_c_sid=$3
	_want_sup_pid=${4:-}
	wait_sup_info "$_asd"
	read -r db_pid db_pgid db_sid db_env < "$_asd/db.info"
	read -r qa_pid qa_pgid qa_sid qa_env < "$_asd/qa.info"
	[ "$db_sid" = "$qa_sid" ]
	[ "$db_sid" != "$_c_sid" ]
	[ "$qa_sid" != "$_c_sid" ]
	if [ -n "$_want_sup_pid" ]; then
		[ "$db_sid" = "$_want_sup_pid" ]
		[ "$qa_sid" = "$_want_sup_pid" ]
	fi
	[ "$db_pgid" != "$_c_pgid" ]
	[ "$qa_pgid" != "$_c_pgid" ]
	[ "$db_pgid" != "$db_sid" ]
	[ "$qa_pgid" != "$qa_sid" ]
	[ "$db_pgid" = "$db_pid" ]
	[ "$qa_pgid" = "$qa_pid" ]
	[ "$db_env" = 0 ]
	[ "$qa_env" = 0 ]
}

supervise_isolation() {
	orig_src=$root/openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-supervise
	sh -n "$orig_src"
	caller_ids=$(python3 -B -c 'import os; print(os.getpgrp(), os.getsid(0))')
	c_pgid=${caller_ids% *} c_sid=${caller_ids#* }

	# 1. Ordinary background launch (as /etc/rc.local): in-place setsid keeps supervisor PID.
	sd=$tmp/sup-bg
	prepare_supervise "$sd" "$orig_src"
	sh -c '"$1" >/dev/null 2>"$2/err" & echo "$!" > "$2/sup.pid"; wait' _ "$sd/qubes-supervise" "$sd"
	sup_pid=$(cat "$sd/sup.pid")
	assert_sup_isolated "$sd" "$c_pgid" "$c_sid" "$sup_pid"
	[ ! -s "$sd/err" ]

	# 2. Already a process-group leader (not session leader): forks cleanly into a new session.
	sd=$tmp/sup-pgrp
	prepare_supervise "$sd" "$orig_src"
	python3 -B -c 'import os, sys; os.setpgid(0, 0); os.execv(sys.argv[1], [sys.argv[1]])' "$sd/qubes-supervise" >/dev/null 2>"$sd/err"
	assert_sup_isolated "$sd" "$c_pgid" "$c_sid"
	[ ! -s "$sd/err" ]

	# 3. Already a session leader: forks cleanly into a fresh session distinct from pre_sid.
	sd=$tmp/sup-sid
	prepare_supervise "$sd" "$orig_src"
	python3 -B -c 'import os, sys; os.setsid(); open(sys.argv[2], "w").write("%s\n" % os.getsid(0)); os.execv(sys.argv[1], [sys.argv[1]])' "$sd/qubes-supervise" "$sd/pre.sid" >/dev/null 2>"$sd/err"
	pre_sid=$(cat "$sd/pre.sid")
	[ -n "$pre_sid" ]
	assert_sup_isolated "$sd" "$c_pgid" "$c_sid"
	[ "$db_sid" != "$pre_sid" ]
	[ "$qa_sid" != "$pre_sid" ]
	[ ! -s "$sd/err" ]

	# 4. Missing perl: logs warning and still isolates child process groups via job control.
	sd=$tmp/sup-noperl
	prepare_supervise "$sd" "$orig_src"
	mkdir -p "$sd/noperl-bin"
	for tool in sh mkdir chmod chown rm pgrep date sleep kill echo cat python3 env; do
		p=$(command -v "$tool" 2>/dev/null || true)
		if [ -n "$p" ]; then ln -s "$p" "$sd/noperl-bin/$tool"; fi
	done
	PATH="$sd/noperl-bin" sh -c '"$1" >/dev/null 2>"$2/err" & wait' _ "$sd/qubes-supervise" "$sd"
	wait_sup_info "$sd"
	read -r db_pid db_pgid db_sid db_env < "$sd/db.info"
	read -r qa_pid qa_pgid qa_sid qa_env < "$sd/qa.info"
	grep -q 'perl unavailable; skipping setsid' "$sd/err"
	[ "$db_pgid" = "$db_pid" ]
	[ "$qa_pgid" = "$qa_pid" ]
	[ "$db_pgid" != "$c_pgid" ]
	[ "$qa_pgid" != "$c_pgid" ]

	# 5a. SIGTERM exits supervisor cleanly (rc 0) while leaving daemons running.
	sd=$tmp/sup-term
	prepare_supervise "$sd" "$orig_src" "sleep 1"
	cat > "$sd/sbin/qubesdb-daemon" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" >> "$sd/pids"
exec python3 -B -c 'import os, sys, time; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0))); os.replace(p + ".tmp", p); time.sleep(5)' "$sd/db.info"
EOF
	cat > "$sd/libexec/qubes/qrexec-agent" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" >> "$sd/pids"
exec python3 -B -c 'import os, sys, time; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0))); os.replace(p + ".tmp", p); time.sleep(5)' "$sd/qa.info"
EOF
	chmod +x "$sd/sbin/qubesdb-daemon" "$sd/libexec/qubes/qrexec-agent"
	sh -c 'PATH=/bin:/usr/bin "$1" >/dev/null 2>"$2/err"; _rc=$?; echo "$_rc" > "$2/rc"; exit "$_rc"' _ "$sd/qubes-supervise" "$sd" &
	sup_job=$!
	wait_sup_info "$sd"
	read -r db_pid db_pgid db_sid < "$sd/db.info"
	read -r qa_pid qa_pgid qa_sid < "$sd/qa.info"
	kill -TERM "$db_sid"
	wait_sup_exit "$sd" "$sup_job" "$db_sid"
	if [ "$(cat "$sd/rc")" != 0 ] || ! kill -0 "$db_pid" 2>/dev/null || ! kill -0 "$qa_pid" 2>/dev/null; then
		kill_sup_pids "$sd" "$db_sid"
		return 1
	fi
	kill_sup_pids "$sd" "$db_sid"

	# 5b. SIGINT exits async-launched supervisor cleanly (rc 0) despite POSIX & SIG_IGN.
	sd=$tmp/sup-int
	prepare_supervise "$sd" "$orig_src" "sleep 1"
	cat > "$sd/sbin/qubesdb-daemon" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" >> "$sd/pids"
exec python3 -B -c 'import os, sys, time; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0))); os.replace(p + ".tmp", p); time.sleep(5)' "$sd/db.info"
EOF
	cat > "$sd/libexec/qubes/qrexec-agent" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" >> "$sd/pids"
exec python3 -B -c 'import os, sys, time; p = sys.argv[1]; open(p + ".tmp", "w").write("%s %s %s\n" % (os.getpid(), os.getpgrp(), os.getsid(0))); os.replace(p + ".tmp", p); time.sleep(5)' "$sd/qa.info"
EOF
	chmod +x "$sd/sbin/qubesdb-daemon" "$sd/libexec/qubes/qrexec-agent"
	(
		PATH=/bin:/usr/bin "$sd/qubes-supervise" >/dev/null 2>"$sd/err"
		_rc=$?
		echo "$_rc" > "$sd/rc"
		exit "$_rc"
	) &
	sup_job=$!
	wait_sup_info "$sd"
	read -r db_pid db_pgid db_sid < "$sd/db.info"
	read -r qa_pid qa_pgid qa_sid < "$sd/qa.info"
	kill -INT "$db_sid"
	wait_sup_exit "$sd" "$sup_job" "$db_sid"
	if [ "$(cat "$sd/rc")" != 0 ] || ! kill -0 "$db_pid" 2>/dev/null || ! kill -0 "$qa_pid" 2>/dev/null; then
		kill_sup_pids "$sd" "$db_sid"
		return 1
	fi
	kill_sup_pids "$sd" "$db_sid"

	# 6. Negative controls: removing job control or the entire isolation block must still spawn daemons and fail assertions.
	sd=$tmp/sup-nojob
	grep -v '^set -o monitor' "$orig_src" > "$tmp/sup-nojob.sh"
	grep -q 'qrexec-agent' "$tmp/sup-nojob.sh"
	prepare_supervise "$sd" "$tmp/sup-nojob.sh"
	sh -c '"$1" >/dev/null 2>&1 & echo "$!" > "$2/sup.pid"; wait' _ "$sd/qubes-supervise" "$sd"
	sup_pid=$(cat "$sd/sup.pid")
	wait_sup_info "$sd"
	set +e
	(set -e; assert_sup_isolated "$sd" "$c_pgid" "$c_sid" "$sup_pid")
	neg_rc=$?
	set -e
	[ "$neg_rc" != 0 ]

	sd=$tmp/sup-none
	sed '/^# v1\.4:/,/^set -o monitor/d' "$orig_src" > "$tmp/sup-none.sh"
	grep -q 'qrexec-agent' "$tmp/sup-none.sh"
	prepare_supervise "$sd" "$tmp/sup-none.sh"
	sh -c '"$1" >/dev/null 2>&1 & echo "$!" > "$2/sup.pid"; wait' _ "$sd/qubes-supervise" "$sd"
	sup_pid=$(cat "$sd/sup.pid")
	wait_sup_info "$sd"
	set +e
	(set -e; assert_sup_isolated "$sd" "$c_pgid" "$c_sid" "$sup_pid")
	neg_rc=$?
	set -e
	[ "$neg_rc" != 0 ]
}
check "qubes-supervise isolates session and child process groups" supervise_isolation

run_xorg_conshim() {
	rd=$tmp/rx
	mkdir -p "$rd/etc" "$rd/share" "$rd/fonts/misc" "$rd/bin"
	cp "$xorg" "$rd/share/xorg-qubes.conf.template"
	touch "$rd/ttyC0" "$rd/gntdev" "$rd/sock"
	cat > "$rd/bin/uname" <<'EOF'
#!/bin/sh
echo OpenBSD
EOF
	cat > "$rd/bin/id" <<'EOF'
#!/bin/sh
echo 0
EOF
	cat > "$rd/bin/Xorg" <<EOF
#!/bin/sh
printf '%s\n%s\n' "\${LD_PRELOAD:-}" "\${QUBES_XENGNT_FD:-}" > "$rd/xorg.env"
exit 0
EOF
	for tool in mkfontdir qubesdb-read su sleep chgrp; do
		printf '#!/bin/sh\nexit 0\n' > "$rd/bin/$tool"
		chmod +x "$rd/bin/$tool"
	done
	chmod +x "$rd/bin/uname" "$rd/bin/id" "$rd/bin/Xorg"
	sed -e "s|^PATH=.*|PATH=\"$rd/bin:/bin:/usr/bin\"|" \
	    -e "s|ETC=/etc/X11; FONTS=/usr/X11R6/lib/X11/fonts|ETC=\"$rd/etc\"; FONTS=\"$rd/fonts\"|" \
	    -e "s|SHARE=/usr/local/share/qubes-gui|SHARE=\"$rd/share\"|" \
	    -e "s|/tmp/.X11-unix/X0|$tmp/x11/X0|g" \
	    -e "s|/var/run/xf86-qubes-socket|$rd/sock|g" \
	    -e "s|/var/run/qubes|$rd/run|g" \
	    -e "s|/var/log/qubes|$rd/log|g" \
	    -e "s|/var/log/Xorg.qubes.log|$rd/Xorg.qubes.log|g" \
	    -e "s|/dev/ttyC0|$rd/ttyC0|g" \
	    -e "s|/dev/xen/gntdev|$rd/gntdev|g" \
	    -e "s|sleep \$((n \* 2))|: > \"$rd/session.done\"; break|g" \
	    "$runxorg" > "$rd/qubes-run-xorg"
	chmod +x "$rd/qubes-run-xorg"
	unset W H MEM DEPTH
	GUI_DOMID=0 "$rd/qubes-run-xorg"
	i=0
	while [ ! -f "$rd/session.done" ] && [ "$i" -lt 100 ]; do /bin/sleep 0.05; i=$((i + 1)); done
	[ -f "$rd/session.done" ]
	[ "$(sed -n 1p "$rd/xorg.env")" = '/usr/local/lib/qubes-gui/conshim.so' ]
	[ "$(sed -n 2p "$rd/xorg.env")" = '9' ]
	grep -Eq '^[[:space:]]*Option[[:space:]]+"CorePointer"[[:space:]]+"true"$' "$rd/etc/xorg-qubes.conf"
	grep -Eq '^[[:space:]]*Option[[:space:]]+"CoreKeyboard"[[:space:]]+"true"$' "$rd/etc/xorg-qubes.conf"
}
check "qubes-run-xorg always preloads conshim.so on OpenBSD even when ttyC0 exists" run_xorg_conshim

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
