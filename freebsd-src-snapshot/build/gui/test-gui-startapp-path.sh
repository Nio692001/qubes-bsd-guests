#!/bin/sh
set -u
H=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/startapp.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { echo "PASS $*"; pass=$((pass+1)); }
no() { echo "FAIL $*"; fail=$((fail+1)); }
mkdir -p "$T/bin" "$T/custom" "$T/data/applications" "$T/vmshell.d"
sed "s|/opt/qubes/libexec/qubes-vmshell-hook|$T/hook|g" "$H/qubes.StartApp" > "$T/start" || exit 1
cp "$H/qubes-desktop-run" "$T/bin/" || exit 1
export T XDG_DATA_HOME=$T/data XDG_DATA_DIRS=$T/data
unset QREXEC_SERVICE_ARGUMENT
echo '. "$T/vmshell.d/drop.sh"' > "$T/hook"
cat > "$T/vmshell.d/drop.sh" <<'DROP'
echo "$PATH" > "$T/before"
PATH=$T/bin:$PATH:$T/custom
DROP
cat > "$T/custom/probe" <<'PROBE'
#!/bin/sh
printf '%s\n' "$PATH" "$QUBES_VMSHELL_USER" "$(pwd)" "$HOME" "$*" > "$T/result.tmp"
mv "$T/result.tmp" "$T/result"
PROBE
cat > "$T/bin/xterm" <<'XTERM'
#!/bin/sh
echo "$*" > "$T/terminal"
[ "$1" = -e ] && shift && exec "$@"
XTERM
chmod +x "$T/custom/probe" "$T/bin/xterm"
app=$T/data/applications/example.desktop
mkdir -p "$T/data/applications/sub" "$T/workdir"
printf '%s\n' '[Desktop Entry]' 'Exec=probe "two words" %U %%' 'Terminal=false' '[Desktop Action other]' 'Exec=false' > "$app"
printf '%s\n' '[Desktop Entry]' 'Exec = probe subdir %%f' "Path = $T/workdir" 'Terminal=false' > "$T/data/applications/sub/app.desktop"
run() {
	rm -f "$T/result"
	PATH=$1 /bin/sh "$T/start" "$2" || return 1
	i=0
	while [ ! -f "$T/result" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
	[ -s "$T/result" ]
}
required=/opt/qubes/bin:/opt/qubes/libexec:/usr/local/bin:/usr/local/libexec/qubes:/usr/X11R6/bin:/sbin:/usr/sbin:/bin:/usr/bin
run ':/sbin::/usr/sbin:/extra:/extra:' example && [ "$(head -1 "$T/result")" = "$T/bin:/sbin:/usr/sbin:/extra:/opt/qubes/bin:/opt/qubes/libexec:/usr/local/bin:/usr/local/libexec/qubes:/usr/X11R6/bin:/bin:/usr/bin:$T/custom" ] &&
	[ "$(sed -n '2p' "$T/result")" = "$(/usr/bin/id -un)" ] && ok "inherited and drop-in PATH, user" || no inherited
run '' example.desktop && [ "$(cat "$T/before")" = "$required" ] &&
	[ "$(head -1 "$T/result")" = "$T/bin:$required:$T/custom" ] && ok "empty PATH" || no empty
[ "$(tail -1 "$T/result")" = 'two words %' ] && ok "Exec fields" || no Exec
run /usr/bin sub-app && [ "$(sed -n '3p' "$T/result")" = "$T/workdir" ] &&
	[ "$(tail -1 "$T/result")" = 'subdir %f' ] && ok "subdir lookup, Path=, %%f kept" || no subdir
pwhome=$(getent passwd "$(/usr/bin/id -un)" | awk -F: 'NR==1 {print $6}')
HOME=/nonexistent/qubes-test XDG_DATA_HOME="$T/data" run /usr/bin example &&
	[ "$(sed -n '4p' "$T/result")" = "$pwhome" ] && ok "nonexistent HOME falls back to passwd" || no nonexistent-home
/bin/sh "$T/start" >/dev/null 2>&1; [ $? = 1 ] && ok "missing argument" || no argument
/bin/sh "$T/start" missing >/dev/null 2>&1; [ $? = 1 ] && ok "missing entry" || no missing
/bin/sh "$T/start" ../example >/dev/null 2>&1; [ $? = 1 ] && ok "no traversal" || no traversal
printf '%s\n' '[Desktop Entry]' 'Exec=probe term' 'Terminal=true' > "$app"
run /usr/bin example && [ "$(cat "$T/terminal")" = '-e probe term' ] && ok "Terminal=true" || no terminal
printf '%s\n' '[Desktop Entry]' 'Exec=probe sym' 'Terminal=false' > "$T/symtarget.desktop"
ln -s "$T/symtarget.desktop" "$T/data/applications/symlinked.desktop"
run /usr/bin symlinked && [ "$(tail -1 "$T/result")" = 'sym' ] && ok "symlinked .desktop entry" || no symlink-desktop
awk '/^Section "InputDevice"/,/^EndSection/' "$H/xorg-qubes.conf.template" > "$T/indev"
grep -Eq '^[[:space:]]*Option[[:space:]]+"XkbRules"[[:space:]]+"evdev"$' "$T/indev" &&
	grep -Eq '^[[:space:]]*Option[[:space:]]+"XkbModel"[[:space:]]+"pc105"$' "$T/indev" &&
	grep -Eq '^[[:space:]]*Option[[:space:]]+"CorePointer"[[:space:]]+"true"$' "$T/indev" &&
	grep -Eq '^[[:space:]]*Option[[:space:]]+"CoreKeyboard"[[:space:]]+"true"$' "$T/indev" &&
	ok "xorg-qubes.conf.template XkbRules=evdev XkbModel=pc105 CorePointer/CoreKeyboard" || no xorg-template
if grep -q 'exec sleep 2147483647' "$H/qubes-run-xorg" && ! grep -Eq '^[[:space:]]*exec xterm' "$H/qubes-run-xorg"; then
	ok "qubes-run-xorg uses windowless placeholder"
else
	no run-xorg-placeholder
fi
vg_path=$(QUBES_VMSHELL_USER=root PATH=/custom/bin:/sbin:/bin /bin/sh -c '. "$1" && printf "%s" "$PATH"' sh "$H/20-qubes-gui.sh")
vg_ok=1
case "$vg_path" in /custom/bin:*) ;; *) vg_ok=0 ;; esac
for d in /custom/bin /usr/X11R6/bin /usr/local/bin /sbin /usr/sbin; do
	case ":$vg_path:" in *:"$d":*) ;; *) vg_ok=0 ;; esac
done
[ "$(printf '%s\n' "$vg_path" | tr : '\n' | grep -cx /sbin)" = 1 ] || vg_ok=0
[ "$vg_ok" = 1 ] && ok "20-qubes-gui.sh PATH preserved without duplicates" || no "20-qubes-gui PATH=$vg_path"
mkdir -p "$T/kbin" "$T/x11"
python3 -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$T/x11/X0"
sed -e "s|^PATH=.*|PATH=$T/kbin:/bin:/usr/bin|" -e "s|/tmp/.X11-unix|$T/x11|g" "$H/qubes-keymap" > "$T/krun"
cat > "$T/kbin/logger" <<'LOG'
#!/bin/sh
:
LOG
cat > "$T/kbin/setxkbmap" <<'XKB'
#!/bin/sh
printf '%s\n' "$*" >> "$T/xkb.calls"
XKB
cat > "$T/kbin/qubesdb-read" <<'QR'
#!/bin/sh
read -r line < "$T/qdb.seq" || exit 1
[ "$line" != EMPTY ] && printf '%s\n' "$line" || true
QR
cat > "$T/kbin/qubesdb-watch" <<'QW'
#!/bin/sh
n=$(wc -l < "$T/qdb.seq" | tr -d ' ')
[ "$n" -gt 1 ] || exit 1
sed '1d' "$T/qdb.seq" > "$T/qdb.seq.next" && mv "$T/qdb.seq.next" "$T/qdb.seq"
QW
chmod +x "$T/kbin/logger" "$T/kbin/setxkbmap" "$T/kbin/qubesdb-read" "$T/kbin/qubesdb-watch"
: > "$T/xkb.calls"
printf '%s\n' EMPTY > "$T/qdb.seq"
/bin/sh "$T/krun" &&
	[ "$(cat "$T/xkb.calls")" = '-display :0 -rules evdev -model pc105 -layout us -option' ] &&
	ok "qubes-keymap empty layout defaults to evdev pc105 us" || no "keymap-empty: $(cat "$T/xkb.calls")"
: > "$T/xkb.calls"
printf '%s\n' 'us++' 'de+nodeadkeys+' 'us++ctrl:nocaps' > "$T/qdb.seq"
/bin/sh "$T/krun" && [ "$(wc -l < "$T/xkb.calls" | tr -d ' ')" = 3 ] &&
	[ "$(sed -n '1p' "$T/xkb.calls")" = '-display :0 -rules evdev -model pc105 -layout us -option' ] &&
	[ "$(sed -n '2p' "$T/xkb.calls")" = '-display :0 -rules evdev -model pc105 -layout de,us -variant nodeadkeys, -option' ] &&
	[ "$(sed -n '3p' "$T/xkb.calls")" = '-display :0 -rules evdev -model pc105 -layout us -option -option ctrl:nocaps' ] &&
	ok "qubes-keymap evdev rules for us++, de+nodeadkeys+, us++ctrl:nocaps" || no "keymap-seq: $(tr '\n' '|' < "$T/xkb.calls")"
printf '%s\n' 'de++' EMPTY > "$T/qdb.seq"
/bin/sh "$T/krun" && tail -1 "$T/xkb.calls" | grep -q ' -layout us -option$' && ok "cleared keymap" || no reset
printf '%s\n' '[Desktop Entry]' 'Exec=probe "$(printf literal)" ";" "*" %%f' 'Terminal=trueX' > "$app"
rm -f "$T/terminal"
run /usr/bin example && [ "$(tail -1 "$T/result")" = '$(printf literal) ; * %f' ] &&
	[ ! -e "$T/terminal" ] && ok "literal Exec arguments" || no literal
printf '%s\n' '#!/bin/sh' 'exit 37' > "$T/bin/status"
chmod +x "$T/bin/status"
printf '%s\n' '[Desktop Entry]' 'Exec=status' 'Terminal=true' > "$app"
/bin/sh "$T/start" example
[ $? = 37 ] && ok "foreground terminal status" || no status
/bin/sh "$T/start" "$app" >/dev/null 2>&1
[ $? = 1 ] && ok "absolute entry refused" || no absolute
printf '%s\n' "Path=$T/missing" >> "$app"
/bin/sh "$T/start" example
[ $? = 1 ] && ok "invalid working directory refused" || no workdir
stage=$T/stage
if "$H/install-gui-overlays.sh" "$stage"; then
	while read -r want path; do
		file=$stage$path
		mode=$(stat -c %a "$file" 2>/dev/null || stat -f %Lp "$file")
		[ -f "$file" ] && [ ! -L "$file" ] && cmp -s "$H/${path##*/}" "$file" &&
			[ "$mode" = "$want" ] &&
			ok "overlay $path ($mode)" || no "overlay $path ($mode, want $want)"
	done <<'MAP'
555 /etc/qubes-rpc/qubes.StartApp
555 /opt/qubes/libexec/qubes-desktop-run
555 /opt/qubes/libexec/qubes-keymap
555 /opt/qubes/libexec/qubes-run-xorg
444 /etc/qubes/vmshell.d/20-qubes-gui.sh
444 /etc/X11/xorg-qubes.conf.template
444 /usr/local/share/qubes-gui/xorg-qubes.conf.template
MAP
else
	no "install GUI overlays"
fi
mkdir -p "$T/stage-slash" "$T/stage-dot"
if "$H/install-gui-overlays.sh" "$T/stage-slash/" &&
	[ -f "$T/stage-slash/usr/local/share/qubes-gui/xorg-qubes.conf.template" ] &&
	"$H/install-gui-overlays.sh" "$T/stage-dot/." &&
	[ -f "$T/stage-dot/usr/local/share/qubes-gui/xorg-qubes.conf.template" ]; then
	ok "install-gui-overlays.sh accepts real stagedir with trailing slash or dot"
else
	no "install-gui-overlays.sh trailing slash or dot on real stagedir"
fi
mkdir -p "$T/escape-out" "$T/symstage/etc"
ln -s "$T/escape-out" "$T/symstage/etc/X11"
if "$H/install-gui-overlays.sh" "$T/symstage" >/dev/null 2>&1; then
	no "symlinked dir inside stage must fail"
elif [ ! -e "$T/escape-out/xorg-qubes.conf.template" ] && [ -z "$(find "$T/symstage" -type f)" ]; then
	ok "install-gui-overlays.sh rejects symlinked stage dirs without partial writes"
else
	no "install-gui-overlays.sh wrote through symlink or left partial files"
fi
mkdir -p "$T/escape-root"
ln -s "$T/escape-root" "$T/symroot"
for bad_stage in "$T/symroot" "$T/symroot/" "$T/symroot/." "$T/symroot/./"; do
	if "$H/install-gui-overlays.sh" "$bad_stage" >/dev/null 2>&1; then
		no "symlinked stagedir $bad_stage must fail"
	elif [ -z "$(find "$T/escape-root" -type f)" ]; then
		ok "install-gui-overlays.sh rejects symlinked stagedir $bad_stage"
	else
		no "install-gui-overlays.sh wrote through $bad_stage"
	fi
done
mkdir -p "$T/symfile/usr/local/share/qubes-gui"
printf 'keep\n' > "$T/escape-file"
ln -s "$T/escape-file" "$T/symfile/usr/local/share/qubes-gui/xorg-qubes.conf.template"
if "$H/install-gui-overlays.sh" "$T/symfile" >/dev/null 2>&1; then
	no "symlinked destination file must fail"
elif [ "$(cat "$T/escape-file")" = keep ] && [ -z "$(find "$T/symfile" -type f)" ]; then
	ok "install-gui-overlays.sh rejects symlinked destination file without partial writes"
else
	no "install-gui-overlays.sh wrote partial files or followed destination symlink"
fi
if "$H/install-gui-overlays.sh" "" >/dev/null 2>&1; then
	no "empty stagedir must fail"
else
	ok "install-gui-overlays.sh rejects empty stagedir"
fi
echo "TEST-GUI-STARTAPP: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
