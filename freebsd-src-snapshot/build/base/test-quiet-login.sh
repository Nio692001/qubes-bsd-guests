#!/bin/sh
# Offline image fixtures for quiet-login.sh.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/quiet.XXXXXX")
trap 'rm -rf "$W"' EXIT
pass=0
ok() { echo "PASS $*"; pass=$((pass+1)); }
run() { sh "$H/quiet-login.sh" "$R"; }
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
R=$W/root
S=$R/usr/share/skel
Q=$R/usr/local/share/qubes/skel
mkdir -p "$S" "$R/etc"
printf '%s\n' '# fortune already off' 'echo ready # fortune' > "$W/keep"
for name in profile login; do
	cp "$W/keep" "$W/$name"
	case $name in
	profile) echo 'if [ -x /usr/bin/fortune ] ; then /usr/bin/fortune freebsd-tips ; fi' ;;
	login) echo '  if ( -x /usr/bin/fortune ) /usr/bin/fortune freebsd-tips' ;;
	esac >> "$W/$name"
	cp "$W/$name" "$S/dot.$name"
	chmod 444 "$S/dot.$name"
	for home in home/a rw/home/b usr/home/c root; do
		mkdir -p "$R/$home"
		cp "$W/$name" "$R/$home/.$name"
		chmod 600 "$R/$home/.$name"
	done
done
echo 'set editor=vi' > "$S/dot.cshrc"
chmod 640 "$S/dot.cshrc"
echo backup > "$S/dot.cshrc.pre-old"
quiet() {
	[ -f "$1" ]
	[ "$(mode "$1")" = "$2" ]
	if grep -q '^[^#]*fortune' "$1"; then
		echo "FAIL active fortune in $1" >&2
		return 1
	fi
	head -n 2 "$1" | cmp -s "$W/keep" -
}
run
for name in profile login; do
	cmp "$W/$name" "$S/dot.$name"
	[ "$(mode "$S/dot.$name")" = 444 ]
	ok "stock dot.$name unchanged"
	quiet "$Q/dot.$name" 444
	ok "quiet local dot.$name with stock mode"
	for home in home/a rw/home/b usr/home/c root; do
		quiet "$R/$home/.$name" 600
		ok "quiet $home/.$name with original mode"
	done
done
cmp "$S/dot.cshrc" "$Q/dot.cshrc"
[ "$(mode "$Q/dot.cshrc")" = 640 ]
[ ! -e "$Q/dot.cshrc.pre-old" ]
ok "other skeleton files copied with modes, backups skipped"
pw='skeleton = "/usr/local/share/qubes/skel"'
add='udotdir=/usr/local/share/qubes/skel'
check_config() {
	printf '%s\n' "$pw" > "$W/pw"
	printf '%s\n' "$add" > "$W/add"
	cmp "$W/pw" "$R/etc/pw.conf"
	cmp "$W/add" "$R/etc/adduser.conf"
}
check_config
ok "both account defaults created"
# A second run must not replace already correct files, even with identical bytes.
snapshot() { find "$R" -type f -exec ls -di {} + | sort; }
snapshot > "$W/before"
[ "$(run)" = 'QUIET-LOGIN OK 0' ]
snapshot > "$W/after"
cmp "$W/before" "$W/after"
ok "second run replaces no files"
for name in profile login; do
	mv "$S/dot.$name" "$S/dot.$name.pre-gui10b"
	echo '# guarded' > "$S/dot.$name"
done
printf '%s\n' 'shell = "/bin/sh"' '  skeleton=old' '# skeleton = example' > "$R/etc/pw.conf"
printf '%s\n' '# udotdir=example' 'udotdir=/old' 'homeprefix=/home' > "$R/etc/adduser.conf"
run
for name in profile login; do
	cmp "$W/$name" "$S/dot.$name"
	[ ! -e "$S/dot.$name.pre-gui10b" ]
	quiet "$Q/dot.$name" 444
	ok "stock dot.$name restored and backup consumed"
done
printf '%s\n' 'shell = "/bin/sh"' "$pw" '# skeleton = example' | cmp - "$R/etc/pw.conf"
printf '%s\n' '# udotdir=example' "$add" 'homeprefix=/home' | cmp - "$R/etc/adduser.conf"
ok "defaults updated without changing unrelated lines"
printf 'shell = "/bin/sh"' > "$R/etc/pw.conf"
printf 'homeprefix=/home' > "$R/etc/adduser.conf"
run
printf '%s\n' 'shell = "/bin/sh"' "$pw" | cmp - "$R/etc/pw.conf"
printf '%s\n' 'homeprefix=/home' "$add" | cmp - "$R/etc/adduser.conf"
[ "$(run)" = 'QUIET-LOGIN OK 0' ]
ok "missing defaults appended on separate lines exactly once"

# Preserve shell syntax for supported guards and leave harmless non-invocations alone.
cat > "$R/root/.profile" <<'PROFILE'
echo misfortune
echo fortune
if [ -x /usr/bin/fortune ]; then # tips
    /usr/bin/fortune freebsd-tips
fi
if test -x /usr/bin/fortune; then
    /usr/bin/fortune freebsd-tips
fi
if test -x /usr/bin/fortune
then
    /usr/bin/fortune freebsd-tips
fi
if command -v fortune >/dev/null; then
    fortune
fi
if test -x /usr/bin/fortune; then /usr/bin/fortune
fi
if true; then
    if [ -x /usr/bin/fortune ] ; then /usr/bin/fortune freebsd-tips ; fi
fi
if command -v fortune >/dev/null; then fortune; fi;
if command -v fortune >/dev/null; then
    fortune; fi
command -v fortune >/dev/null && fortune
command -v fortune >/dev/null 2>&1 && command fortune
[ -x /usr/bin/fortune ] && /usr/bin/fortune
if true; then echo fortune; fi
if test -n fortune; then fortune_cookie; fi
echo "use true && fortune for tips"
echo 'single; fortune'
echo "a << b"
printf '%s\n' "fortune"
printf "%s\n" "fortune"
echo "say \"fortune\""
if command -v fortune >/dev/null; then
    fortune; else
    echo "Tips unavailable"
fi
count=$((1 << 2))
count2=$(( ($((1 << 2)) + 0) ))
countq="$(( ($((1 << 2)) + 0) ))"
CONT_OK=one\
two
fortune
ml_var=$(
  echo MULTILINE_OK
)
# fortune
fortune
ml_q="$(printf '%s' "first
second")"
fortune
case_arg=$(
  echo case
)
# fortune
fortune
case "$TERM" in
  fortune)
    echo TERM_FORTUNE
    ;;
  *)
    echo TERM_OK
    ;;
esac
case fortune in
  fortune)
    echo CASE_OK
    ;;
esac
case run_it in
  run_it)
    fortune
    ;;
esac
true && echo fortune
sub_cmt=$(printf x) # fortune
fortune
PROFILE
printf '%s\n' \
	'if ( -x /usr/bin/fortune ) then' \
	'    /usr/bin/fortune' \
	'else' \
	'    echo "Tips unavailable"' \
	'endif' \
	'echo "use true && fortune for tips"' > "$R/root/.login"
printf 'echo ready' > "$R/home/a/.profile"
run
sh -n "$R/root/.profile"
grep -qx 'echo misfortune' "$R/root/.profile"
grep -qx 'echo fortune' "$R/root/.profile"
grep -qx '# fortune' "$R/root/.profile"
grep -qx 'true && echo fortune' "$R/root/.profile"
grep -qx 'if true; then echo fortune; fi' "$R/root/.profile"
grep -qx 'if test -n fortune; then fortune_cookie; fi' "$R/root/.profile"
grep -qxF 'echo "use true && fortune for tips"' "$R/root/.profile"
grep -qxF "echo 'single; fortune'" "$R/root/.profile"
grep -qxF 'echo "a << b"' "$R/root/.profile"
grep -qxF 'printf "%s\n" "fortune"' "$R/root/.profile"
grep -qxF 'echo "say \"fortune\""' "$R/root/.profile"
printf '%s\n' \
	'if ( -x /usr/bin/fortune ) then' \
	'#     /usr/bin/fortune' \
	'else' \
	'    echo "Tips unavailable"' \
	'endif' \
	'echo "use true && fortune for tips"' | cmp - "$R/root/.login"
banner_out=$(sh -c 'TERM=dumb; export TERM; unset CONT_OK ml_var ml_q case_arg sub_cmt; fortune() { echo BANNER; }; fortune_cookie() { echo COOKIE; }; . "$1"; ml_q_flat=$(printf "%s" "$ml_q" | tr "\n" "/"); printf "count=%s count2=%s countq=%s CONT_OK=%s ml_var=%s ml_q=%s case_arg=%s sub_cmt=%s\n" "$count" "$count2" "$countq" "$CONT_OK" "$ml_var" "$ml_q_flat" "$case_arg" "$sub_cmt"' sh "$R/root/.profile")
[ "$banner_out" = "$(printf 'misfortune\nfortune\nfortune\nCOOKIE\nuse true && fortune for tips\nsingle; fortune\na << b\nfortune\nfortune\nsay "fortune"\nTERM_OK\nCASE_OK\nfortune\ncount=4 count2=4 countq=4 CONT_OK=onetwo ml_var=MULTILINE_OK ml_q=first/second case_arg=case sub_cmt=x')" ]
[ "$(run)" = 'QUIET-LOGIN OK 0' ]
ok "supported guards, arithmetic shifts, case, else, and harmless quoted text stay valid and silent"
[ "$(sh "$H/quiet-login.sh" "$R/")" = 'QUIET-LOGIN OK 0' ]
[ "$(sh "$H/quiet-login.sh" "$R/.")" = 'QUIET-LOGIN OK 0' ]
ok "trailing slash and dot on real root"
printf 'echo ready' | cmp - "$R/home/a/.profile"
ok "already quiet file without trailing newline left alone"

reject() {
	if run > "$W/out" 2>&1; then echo "FAIL accepted $1"; exit 1; fi
	grep -q '^QUIET-LOGIN FAIL' "$W/out"
	ok "rejected $1"
}
mv "$S" "$W/stock"
reject "missing stock skeleton"
ln -s "$W/stock" "$S"
reject "linked stock skeleton"
rm "$S"
mv "$W/stock" "$S"
for path in usr/local/share/qubes usr/local/share/qubes/skel etc/pw.conf etc/adduser.conf \
    usr/share/skel/dot.profile usr/share/skel/dot.login usr/local/share/qubes/skel/dot.profile \
    usr/local/share/qubes/skel/dot.login home/a/.profile rw/home/b/.login usr/home/c/.profile root/.login; do
	mv "$R/$path" "$W/real"
	ln -s "$W/real" "$R/$path"
	reject "linked $path"
	rm "$R/$path"
	mv "$W/real" "$R/$path"
done
for name in profile login; do
	link=$S/dot.$name.pre-gui10b
	ln -s "$W/missing" "$link"
	reject "dangling dot.$name backup"
	rm "$link"
	mkdir "$link"
	reject "non-file dot.$name backup"
	rmdir "$link"
done
ino() { ls -di "$1" | awk '{print $1}'; }
chmod 644 "$S/dot.profile" "$S/dot.login"
echo '# keep stock' > "$S/dot.profile"
echo '# keep stock login' > "$S/dot.login"
cp "$S/dot.profile" "$W/ref-stock-profile"
cp "$S/dot.login" "$W/ref-stock-login"
chmod 444 "$S/dot.profile" "$S/dot.login"
ino_sp=$(ino "$S/dot.profile")
ino_sl=$(ino "$S/dot.login")
ln "$S/dot.profile" "$W/stock-link"
reject "externally hardlinked stock without backup"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
[ "$(ino "$S/dot.profile")" = "$ino_sp" ]
rm -f "$W/stock-link"
: > "$S/dot.profile.pre-gui10b"
reject "empty backup"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
cmp -s /dev/null "$S/dot.profile.pre-gui10b"
rm -f "$S/dot.profile.pre-gui10b"
echo '# valid backup' > "$W/external"
cp "$W/external" "$W/ref-external"
ln "$W/external" "$S/dot.profile.pre-gui10b"
ino_ext=$(ino "$S/dot.profile.pre-gui10b")
reject "externally hardlinked backup"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
[ "$(ino "$S/dot.profile")" = "$ino_sp" ]
cmp -s "$W/ref-external" "$S/dot.profile.pre-gui10b"
[ "$(ino "$S/dot.profile.pre-gui10b")" = "$ino_ext" ]
rm -f "$S/dot.profile.pre-gui10b" "$W/external" "$W/ref-external"
ln "$S/dot.profile" "$S/dot.profile.pre-gui10b"
ino_self=$(ino "$S/dot.profile.pre-gui10b")
reject "self-hardlinked backup"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
[ "$(ino "$S/dot.profile")" = "$ino_sp" ]
cmp -s "$W/ref-stock-profile" "$S/dot.profile.pre-gui10b"
[ "$(ino "$S/dot.profile.pre-gui10b")" = "$ino_self" ]
rm -f "$S/dot.profile.pre-gui10b"
if [ "$(id -u)" != 0 ]; then
	echo '# unreadable backup' > "$S/dot.profile.pre-gui10b"
	chmod 000 "$S/dot.profile.pre-gui10b"
	reject "unreadable backup"
	cmp -s "$W/ref-stock-profile" "$S/dot.profile"
	[ -e "$S/dot.profile.pre-gui10b" ]
	chmod 600 "$S/dot.profile.pre-gui10b"
	rm -f "$S/dot.profile.pre-gui10b"
fi
echo '# valid profile backup' > "$S/dot.profile.pre-gui10b"
cp "$S/dot.profile.pre-gui10b" "$W/ref-valid-bak"
: > "$S/dot.login.pre-gui10b"
reject "partial failure leaves first backup intact"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
cmp -s "$W/ref-valid-bak" "$S/dot.profile.pre-gui10b"
cmp -s /dev/null "$S/dot.login.pre-gui10b"
rm -f "$S/dot.profile.pre-gui10b" "$S/dot.login.pre-gui10b"
echo 'if true; then' > "$S/dot.profile.pre-gui10b"
echo '# valid login backup' > "$S/dot.login.pre-gui10b"
cp "$S/dot.profile.pre-gui10b" "$W/ref-bak-profile"
cp "$S/dot.login.pre-gui10b" "$W/ref-bak-login"
ino_sp=$(ino "$S/dot.profile")
ino_sl=$(ino "$S/dot.login")
ino_bp=$(ino "$S/dot.profile.pre-gui10b")
ino_bl=$(ino "$S/dot.login.pre-gui10b")
reject "malformed backup leaves stock and sibling backup intact"
grep -q '^QUIET-LOGIN FAIL syntax ' "$W/out"
cmp -s "$W/ref-stock-profile" "$S/dot.profile"
[ "$(ino "$S/dot.profile")" = "$ino_sp" ]
cmp -s "$W/ref-stock-login" "$S/dot.login"
[ "$(ino "$S/dot.login")" = "$ino_sl" ]
cmp -s "$W/ref-bak-profile" "$S/dot.profile.pre-gui10b"
[ "$(ino "$S/dot.profile.pre-gui10b")" = "$ino_bp" ]
cmp -s "$W/ref-bak-login" "$S/dot.login.pre-gui10b"
[ "$(ino "$S/dot.login.pre-gui10b")" = "$ino_bl" ]
rm -f "$S/dot.profile.pre-gui10b" "$S/dot.login.pre-gui10b"
# Restore clean stock content and exercise /home symlinks inside and outside ROOT.
chmod 644 "$S/dot.profile" "$S/dot.login"
cp "$W/profile" "$S/dot.profile"
cp "$W/login" "$S/dot.login"
chmod 444 "$S/dot.profile" "$S/dot.login"
mv "$R/home" "$W/saved-home"
for target in usr/home /usr/home; do
	ln -s "$target" "$R/home"
	run >/dev/null
	ok "accepted home link $target"
	rm "$R/home"
done
ln -s "$W/outside" "$R/home"
reject "unsafe home link outside root"
rm "$R/home"
mv "$W/saved-home" "$R/home"
ln -s "$R" "$W/symroot"
for bad_root in "$W/symroot" "$W/symroot/" "$W/symroot/." "$W/symroot/./"; do
	if sh "$H/quiet-login.sh" "$bad_root" > "$W/out" 2>&1; then
		echo "FAIL accepted linked root $bad_root"; exit 1
	fi
	grep -q '^QUIET-LOGIN FAIL' "$W/out"
	ok "rejected linked root $bad_root"
done
rm "$W/symroot"
if sh "$H/quiet-login.sh" "" > "$W/out" 2>&1; then
	echo "FAIL accepted empty root"; exit 1
fi
grep -q '^QUIET-LOGIN FAIL' "$W/out"
ok "rejected empty root"
chmod 644 "$S/dot.profile"
cp "$S/dot.profile" "$W/saved-stock-profile"
bad_ino=$(ls -di "$Q/dot.profile" | awk '{print $1}')
echo 'if true; then' > "$S/dot.profile"
reject "malformed stock dot.profile without fortune"
grep -q '^QUIET-LOGIN FAIL syntax ' "$W/out"
[ "$bad_ino" = "$(ls -di "$Q/dot.profile" | awk '{print $1}')" ]
cp -p "$W/saved-stock-profile" "$S/dot.profile"
chmod 444 "$S/dot.profile"
mkdir -p "$W/badstat"
REAL_STAT=$(command -v stat)
cat > "$W/badstat/stat" <<'STAT'
#!/bin/sh
is_mode=0
is_target=0
for arg do
	case "$arg" in %a|%Lp) is_mode=1 ;; esac
	[ "$arg" = "$FAIL_STAT_TARGET" ] && is_target=1
done
[ "$is_mode" = 1 ] && [ "$is_target" = 1 ] && exit 1
exec "$REAL_STAT" "$@"
STAT
chmod +x "$W/badstat/stat"
before_ino=$(ls -di "$Q/dot.profile" | awk '{print $1}')
if REAL_STAT="$REAL_STAT" FAIL_STAT_TARGET="$Q/dot.profile" PATH="$W/badstat:$PATH" sh "$H/quiet-login.sh" "$R" > "$W/out" 2>&1; then
	echo "FAIL ignored destination stat error"; exit 1
fi
grep -q '^QUIET-LOGIN FAIL mode ' "$W/out"
after_ino=$(ls -di "$Q/dot.profile" | awk '{print $1}')
[ "$before_ino" = "$after_ino" ]
ok "destination mode lookup failure fails closed without replacing"

cp -p "$R/root/.profile" "$W/clean-profile"
cp -p "$R/root/.login" "$W/clean-login"
reject_unsupported() {
	label=$1
	target=$2
	cp "$W/neg-input" "$target"
	before_ino=$(ls -di "$target" | awk '{print $1}')
	rc=0
	run > "$W/out" 2>&1 || rc=$?
	if [ "$rc" -eq 0 ]; then
		echo "FAIL accepted unsupported $label"; exit 1
	fi
	[ "$rc" -eq 20 ]
	grep -q '^QUIET-LOGIN FAIL unsupported fortune construct ' "$W/out"
	after_ino=$(ls -di "$target" | awk '{print $1}')
	[ "$before_ino" = "$after_ino" ]
	cmp -s "$W/neg-input" "$target"
	ok "rejected unsupported $label with exit 20 without changing target"
}

cat > "$W/neg-input" <<'NEG'
if test -x /usr/bin/fortune; then fortune <<EOF; fi
echo DATA_ONLY
EOF
echo KEEP
NEG
reject_unsupported "guarded heredoc in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
fortune <<EOF
$(echo BODY_RAN >&2)
EOF
NEG
reject_unsupported "unquoted fortune heredoc with command subst in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
fortune <<-'END'
	echo DATA_ONLY2
END
NEG
reject_unsupported "tab-stripped quoted fortune heredoc in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
cat <<EOF
$(fortune)
EOF
NEG
reject_unsupported "heredoc containing command subst fortune in .profile" "$R/root/.profile"

printf 'fortune $(printf tips) && echo KEEP\n' > "$W/neg-input"
reject_unsupported "fortune with command substitution argument in .profile" "$R/root/.profile"

printf 'for\\\ntune\n' > "$W/neg-input"
reject_unsupported "backslash-split fortune in .profile" "$R/root/.profile"

printf 'fortune \\\n  arg && echo KEEP\n' > "$W/neg-input"
reject_unsupported "continued fortune && KEEP in .profile" "$R/root/.profile"

printf 'export LC_ALL=C; command -v fortune >/dev/null && fortune\n' > "$W/neg-input"
reject_unsupported "compound assignment before fortune in .profile" "$R/root/.profile"

printf 'fortune "line1\nline2"; echo KEEP1\n' > "$W/neg-input"
reject_unsupported "multiline double-quoted fortune with trailing command in .profile" "$R/root/.profile"

printf 'echo "$(fortune)"\n' > "$W/neg-input"
reject_unsupported "command subst fortune inside double quotes in .profile" "$R/root/.profile"

printf 'x=${#var}; fortune\n' > "$W/neg-input"
reject_unsupported "hash expansion before fortune in .profile" "$R/root/.profile"

printf '(\nfortune)\n' > "$W/neg-input"
reject_unsupported "subshell fortune in .profile" "$R/root/.profile"

printf 'tips=$(\nfortune\n)\n' > "$W/neg-input"
reject_unsupported "multiline command subst fortune in .profile" "$R/root/.profile"

printf 'echo hi |\nfortune\n' > "$W/neg-input"
reject_unsupported "multiline pipeline fortune in .profile" "$R/root/.profile"

printf 'true &&\nfortune\n' > "$W/neg-input"
reject_unsupported "multiline and-list fortune in .profile" "$R/root/.profile"

printf 'false ||\nfortune\n' > "$W/neg-input"
reject_unsupported "multiline or-list fortune in .profile" "$R/root/.profile"

printf 'echo hi |\n# comment\nfortune\n' > "$W/neg-input"
reject_unsupported "multiline pipeline with comment before fortune in .profile" "$R/root/.profile"

printf 'for"tune"\n' > "$W/neg-input"
reject_unsupported "double-quoted spelling fortune in .profile" "$R/root/.profile"

printf 'for\\tune\n' > "$W/neg-input"
reject_unsupported "backslash-escaped spelling fortune in .profile" "$R/root/.profile"

printf 'echo a\\ #; fortune\n' > "$W/neg-input"
reject_unsupported "escaped space before hash and fortune in .profile" "$R/root/.profile"

printf 'command -v fortune && fortune\n' > "$W/neg-input"
reject_unsupported "unredirected command -v fortune guard in .profile" "$R/root/.profile"

printf 'command -v fortune 2>/dev/null && fortune\n' > "$W/neg-input"
reject_unsupported "stderr-only redirected command -v fortune guard in .profile" "$R/root/.profile"

printf 'echo "say \\\\"; fortune\n' > "$W/neg-input"
reject_unsupported "escaped backslash closing double quote before fortune in .profile" "$R/root/.profile"

printf 'echo "$(for\047tune\047)"\n' > "$W/neg-input"
reject_unsupported "single-quoted fortune spelling inside command subst in .profile" "$R/root/.profile"

printf 'echo "$(for\\tune)"\n' > "$W/neg-input"
reject_unsupported "backslash-escaped fortune spelling inside command subst in .profile" "$R/root/.profile"

printf 'echo "`for\\tune`"\n' > "$W/neg-input"
reject_unsupported "backslash-escaped fortune spelling inside backtick in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
echo "$(printf '%s' "first
fortune
last")"
NEG
reject_unsupported "nested multiline quote substitution containing fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
x=$(
  case "$TERM" in
    a)
      fortune
      ;;
  esac
)
NEG
reject_unsupported "case inside multiline command subst containing fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
x=$(
  echo ok
  fortune)
NEG
reject_unsupported "closing paren on fortune line inside multiline command subst in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
echo "$(printf "it's"; for\
tune)"
NEG
reject_unsupported "nested apostrophe and continuation fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
echo "$(printf '%s' ${v:-)} "first
fortune
last")"
NEG
reject_unsupported "parameter expansion paren before multiline fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
echo "$(printf '%s' ${v:-'}'} "first
fortune
last")"
NEG
reject_unsupported "single-quoted brace inside parameter expansion before fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
echo "${v:-"first
fortune
last"}"
NEG
reject_unsupported "multiline double-quoted default inside brace expansion in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
cat <<EOF
EOF
# note\
fortune
NEG
reject_unsupported "opaque heredoc followed by continued comment before fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
x="${a:-${b:-it's}}"
for\
tune
NEG
reject_unsupported "nested brace apostrophe under double quotes before split fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
v=$(printf x)#; fortune
NEG
reject_unsupported "hash directly after command substitution before fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
v=$(
  printf x
)#; fortune
NEG
reject_unsupported "hash directly after multiline command substitution before fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
cat <<EOF
EOF
# note\
for\
tune
NEG
reject_unsupported "opaque heredoc followed by continued comment before split fortune in .profile" "$R/root/.profile"

cat > "$W/neg-input" <<'NEG'
cat <<EOF
EOF
# note\
for\
tune # trailing\
echo after
NEG
reject_unsupported "opaque heredoc continued comment around split fortune and trailing comment in .profile" "$R/root/.profile"

cp -p "$W/clean-profile" "$R/root/.profile"

printf 'echo KEEP; fortune; echo KEEP2\n' > "$W/neg-input"
reject_unsupported "compound line with fortune in .login" "$R/root/.login"

printf 'for\\\ntune\n' > "$W/neg-input"
reject_unsupported "backslash-split fortune in .login" "$R/root/.login"

printf 'for"tune"\n' > "$W/neg-input"
reject_unsupported "double-quoted spelling fortune in .login" "$R/root/.login"

printf 'echo a\\ #; fortune\n' > "$W/neg-input"
reject_unsupported "escaped space before hash and fortune in .login" "$R/root/.login"

printf 'echo "`fortune`"\n' > "$W/neg-input"
reject_unsupported "backtick fortune inside double quotes in .login" "$R/root/.login"

cp -p "$W/clean-login" "$R/root/.login"
printf '%s\n' 'f=fort; u=une; ${f}${u}' > "$W/neg-input"
reject_unsupported "indirect command name" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; "${f}${u}"' > "$W/neg-input"
reject_unsupported "double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; for"${u}"' > "$W/neg-input"
reject_unsupported "partially double-quoted command name with expansion" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; for${u}' > "$W/neg-input"
reject_unsupported "suffix expansion in command name" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; "for"${u}' > "$W/neg-input"
reject_unsupported "quoted prefix with suffix expansion in command name" "$R/root/.profile"
printf '%s\n' 'A=1 "${f}${u}"' > "$W/neg-input"
reject_unsupported "env-prefixed double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'if true; then "${f}${u}"; fi' > "$W/neg-input"
reject_unsupported "conditional double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'A= "${f}${u}"' > "$W/neg-input"
reject_unsupported "empty env prefix double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'A= ${f}${u}' > "$W/neg-input"
reject_unsupported "empty env prefix unquoted indirect command name" "$R/root/.profile"
printf '%s\n' 'A="1\"2" "${f}${u}"' > "$W/neg-input"
reject_unsupported "escaped-quote env prefix double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'A=1\ 2 "${f}${u}"' > "$W/neg-input"
reject_unsupported "escaped-space env prefix double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '{ "${f}${u}"; }' > "$W/neg-input"
reject_unsupported "brace group double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '{ ${f}${u}; }' > "$W/neg-input"
reject_unsupported "brace group unquoted indirect command name" "$R/root/.profile"
printf '%s\n' 'case x in x) "${f}${u}";; esac' > "$W/neg-input"
reject_unsupported "single-line case arm double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'case x in (x) "${f}${u}";; esac' > "$W/neg-input"
reject_unsupported "single-line case paren arm double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'case x in x) echo a;; y) "${f}${u}";; esac' > "$W/neg-input"
reject_unsupported "single-line second case arm double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'command -p "${f}${u}"' > "$W/neg-input"
reject_unsupported "command -p double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'command -- "${f}${u}"' > "$W/neg-input"
reject_unsupported "command -- double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'exec -- "${f}${u}"' > "$W/neg-input"
reject_unsupported "exec -- double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' 'exec -a foo "${f}${u}"' > "$W/neg-input"
reject_unsupported "exec -a double-quoted indirect command name" "$R/root/.profile"
printf "%s\n" "'command' \"\${f}\${u}\"" > "$W/neg-input"
reject_unsupported "quoted command prefix double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '>/dev/null "${f}${u}"' > "$W/neg-input"
reject_unsupported "leading redirect double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '> /dev/null "${f}${u}"' > "$W/neg-input"
reject_unsupported "spaced leading redirect double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '2>&1 "${f}${u}"' > "$W/neg-input"
reject_unsupported "fd redirect double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '<file "${f}${u}"' > "$W/neg-input"
reject_unsupported "input redirect double-quoted indirect command name" "$R/root/.profile"
printf '"for\\\n${u}"\n' > "$W/neg-input"
reject_unsupported "continued double-quoted indirect command name" "$R/root/.profile"
printf '%s\n' '$(printf fort)une' > "$W/neg-input"
reject_unsupported "unquoted command subst prefix indirect command name" "$R/root/.profile"
printf '%s\n' '"$(printf fort)une"' > "$W/neg-input"
reject_unsupported "double-quoted command subst prefix indirect command name" "$R/root/.profile"
printf 'A="line1\nline2" "${f}${u}"\n' > "$W/neg-input"
reject_unsupported "multiline env prefix double-quoted indirect command name" "$R/root/.profile"
printf '"line1\nline2"${u}\n' > "$W/neg-input"
reject_unsupported "multiline quoted command prefix with suffix expansion" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case 'x' in
  x) "${f}${u}" ;;
esac
NEG
reject_unsupported "single-quoted case header arm indirect command" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case "${TERM:-x}" in
  x) "${f}${u}" ;;
esac
NEG
reject_unsupported "brace-expanded case header arm indirect command" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case x
in
  x) "${f}${u}" ;;
esac
NEG
reject_unsupported "split case/in header arm indirect command" "$R/root/.profile"
printf '%s\n' 'case in in in) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported "case in in in arm indirect command" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case x in
  x) echo a;;
  y) "${f}${u}" ;;
esac
NEG
reject_unsupported "multiline case second arm after single-line arm" "$R/root/.profile"
printf '%s\n' 'set -- fort une; $1$2' > "$W/neg-input"
reject_unsupported "positional parameter indirect command" "$R/root/.profile"
printf '%s\n' 'set -- fortune; "$1"' > "$W/neg-input"
reject_unsupported "quoted positional parameter indirect command" "$R/root/.profile"
printf '%s\n' 'set -- fortune; "$@"' > "$W/neg-input"
reject_unsupported 'quoted special $@ indirect command' "$R/root/.profile"
printf '%s\n' 'echo `${f}${u}`' > "$W/neg-input"
reject_unsupported "backtick indirect command" "$R/root/.profile"
printf '%s\n' 'echo "`${f}${u}`"' > "$W/neg-input"
reject_unsupported "double-quoted backtick indirect command" "$R/root/.profile"
printf '%s\n' 'echo "`\${f}\${u}`"' > "$W/neg-input"
reject_unsupported "escaped dollar in backtick indirect command" "$R/root/.profile"
printf '%s\n' 'echo "${x:-`${f}${u}`}"' > "$W/neg-input"
reject_unsupported "backtick indirect command inside brace default" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
cat <<EOF >/dev/null
hello
EOF
f=fort; u=une; "${f}${u}"
NEG
reject_unsupported "indirect command after heredoc" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
x=$(case a in a) echo hi;; esac)
f=fort; u=une; "${f}${u}"
NEG
reject_unsupported "indirect command after subshell case" "$R/root/.profile"
printf '%s\n' 'command command "${f}${u}"' > "$W/neg-input"
reject_unsupported "chained command command indirect command" "$R/root/.profile"
printf '%s\n' 'command exec "${f}${u}"' > "$W/neg-input"
reject_unsupported "chained command exec indirect command" "$R/root/.profile"
printf '%s\n' 'builtin command "${f}${u}"' > "$W/neg-input"
reject_unsupported "chained builtin command indirect command" "$R/root/.profile"
printf '%s\n' 'eval "${f}${u}"' > "$W/neg-input"
reject_unsupported "eval indirect command" "$R/root/.profile"
printf '%s\n' 'foo() { "${f}${u}"; }; foo' > "$W/neg-input"
reject_unsupported "single-line function brace indirect command" "$R/root/.profile"
printf '%s\n' 'foo () { "${f}${u}"; }; foo' > "$W/neg-input"
reject_unsupported "spaced single-line function brace indirect command" "$R/root/.profile"
printf '%s\n' 'foo() if "${f}${u}"; then :; fi; foo' > "$W/neg-input"
reject_unsupported "single-line function if indirect command" "$R/root/.profile"
printf '%s\n' 'set -- a; f=fort; u=une; for x do "${f}${u}"; done' > "$W/neg-input"
reject_unsupported "for x do quoted indirect command" "$R/root/.profile"
printf '%s\n' 'set -- a; f=fort; u=une; for x do ${f}${u}; done' > "$W/neg-input"
reject_unsupported "for x do unquoted indirect command" "$R/root/.profile"
printf '%s\n' 'for do do "${f}${u}"; done' > "$W/neg-input"
reject_unsupported "for do do indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; s=";"; eval x=1"${s}${f}${u}"' > "$W/neg-input"
reject_unsupported "eval name= quoted indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; s=";"; eval x=1${s}${f}${u}' > "$W/neg-input"
reject_unsupported "eval name= unquoted indirect command" "$R/root/.profile"
printf '%s\n' 'eval x=`printf "1; for"; printf tune`' > "$W/neg-input"
reject_unsupported "eval name= backtick indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; alias x="${f}${u}"; x' > "$W/neg-input"
reject_unsupported "dynamic alias indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; trap "${f}${u}" EXIT' > "$W/neg-input"
reject_unsupported "dynamic trap indirect command" "$R/root/.profile"
printf '%s\n' 'case "$TERM" in x|esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported "case pattern x|esac arm indirect command" "$R/root/.profile"
printf '%s\n' 'case "$TERM" in (esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported "case pattern (esac) arm indirect command" "$R/root/.profile"
printf "\$'\\x66ortune'\n" > "$W/neg-input"
reject_unsupported "ANSI-C quoted command name" "$R/root/.profile"
printf "echo \$'a\\\\''\n\"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "ANSI-C quote desync before indirect command" "$R/root/.profile"
printf "echo \${x:-\$'a\\\\''}\n\"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "ANSI-C quote inside brace default" "$R/root/.profile"
printf "cat <<EOF >/dev/null\nEOF\n\$'\\x66ortune'\n" > "$W/neg-input"
reject_unsupported "ANSI-C quote after heredoc" "$R/root/.profile"
printf '%s\n' 'case x in x) echo a ;& y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported "single-line case fallthrough ;& indirect command" "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case x in
  x) echo a ;&
  y) "${f}${u}" ;;
esac
NEG
reject_unsupported "multiline case fallthrough ;& indirect command" "$R/root/.profile"
printf '%s\n' 'f-1() { "${f}${u}"; }; f-1' > "$W/neg-input"
reject_unsupported "hyphenated function name indirect command" "$R/root/.profile"
printf '%s\n' 'f.1() { "${f}${u}"; }; f.1' > "$W/neg-input"
reject_unsupported "dotted function name indirect command" "$R/root/.profile"
printf '%s\n' 'f:1() { "${f}${u}"; }; f:1' > "$W/neg-input"
reject_unsupported "colon function name indirect command" "$R/root/.profile"
printf '%s\n' "f=fort; u=une; eval '\${f}\${u}'" > "$W/neg-input"
reject_unsupported "eval single-quoted indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; eval \${f}\${u}' > "$W/neg-input"
reject_unsupported "eval backslash-escaped indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; eval "\${f}\${u}"' > "$W/neg-input"
reject_unsupported "eval double-quoted escaped indirect command" "$R/root/.profile"
printf '%s\n' "eval '\`printf fort; printf une\`'" > "$W/neg-input"
reject_unsupported "eval single-quoted backtick indirect command" "$R/root/.profile"
printf '%s\n' 'eval \`printf\ fort\;\ printf\ une\`' > "$W/neg-input"
reject_unsupported "eval backslash-escaped backtick indirect command" "$R/root/.profile"
printf '%s\n' "eval \"\$'\\x66ortune'\"" > "$W/neg-input"
reject_unsupported "eval double-quoted ANSI-C payload" "$R/root/.profile"
printf '%s\n' "f=fort; u=une; trap '\${f}\${u}' EXIT" > "$W/neg-input"
reject_unsupported "trap single-quoted indirect command" "$R/root/.profile"
printf '%s\n' "f=fort; u=une; trap \"\$'\\x66ortune'\" EXIT" > "$W/neg-input"
reject_unsupported "trap double-quoted ANSI-C payload" "$R/root/.profile"
printf "f=fort; u=une; alias x='\${f}\${u}'\nx\n" > "$W/neg-input"
reject_unsupported "alias single-quoted indirect command" "$R/root/.profile"
printf "f=fort; u=une; alias a='eval'\na \"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "alias to eval rewrite" "$R/root/.profile"
printf "f=fort; u=une; alias a='true; '\na \"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "alias with trailing semicolon command rewrite" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; $!eval "${f}${u}"' > "$W/neg-input"
reject_unsupported '$!eval indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; "$!"eval "${f}${u}"' > "$W/neg-input"
reject_unsupported '"$!"eval indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; $!command "${f}${u}"' > "$W/neg-input"
reject_unsupported '$!command indirect command' "$R/root/.profile"
printf '%s\n' 'set -e; f=fort; u=une; $-val "${f}${u}"' > "$W/neg-input"
reject_unsupported '$-val indirect command' "$R/root/.profile"
printf '%s\n' 'x=`\`printf fort; printf une\``; echo "$x"' > "$W/neg-input"
reject_unsupported "nested backtick command substitution" "$R/root/.profile"
printf '%s\n' 'echo "`\`printf fort; printf une\``"' > "$W/neg-input"
reject_unsupported "double-quoted nested backtick command substitution" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; case y in $esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported 'case pattern $esac arm indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; case y in ${v}esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported 'case pattern ${v}esac arm indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; case y in $(true)esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported 'case pattern $(true)esac arm indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; case y in $((0))esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported 'case pattern $((0))esac arm indirect command' "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; case y in `true`esac) echo ok ;; y) "${f}${u}" ;; esac' > "$W/neg-input"
reject_unsupported 'case pattern `true`esac arm indirect command' "$R/root/.profile"
cat > "$W/neg-input" <<'NEG'
case y in
'
'esac) echo ok ;;
y) "${f}${u}" ;;
esac
NEG
reject_unsupported "multiline quoted esac case pattern arm indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; command () { "${f}${u}"; }; command' > "$W/neg-input"
reject_unsupported "command () function indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; builtin () { "${f}${u}"; }; builtin' > "$W/neg-input"
reject_unsupported "builtin () function indirect command" "$R/root/.profile"
printf '%s\n' 'f=fort; u=une; alias () { "${f}${u}"; }; alias' > "$W/neg-input"
reject_unsupported "alias () function indirect command" "$R/root/.profile"
printf '%s\n' "f=fort; u=une; a=b() { \"\${f}\${u}\"; }; 'a=b'" > "$W/neg-input"
reject_unsupported "a=b() function indirect command" "$R/root/.profile"
printf '%s\n' "f=fort; u=une; a=b () { \"\${f}\${u}\"; }; 'a=b'" > "$W/neg-input"
reject_unsupported "a=b () function indirect command" "$R/root/.profile"
printf 'f=fort; u=une\neval "alias a=eval"\na "${f}${u}"\n' > "$W/neg-input"
reject_unsupported "eval quoted alias to eval" "$R/root/.profile"
printf 'f=fort; u=une\neval alias a=eval\na "${f}${u}"\n' > "$W/neg-input"
reject_unsupported "eval unquoted alias to eval" "$R/root/.profile"
printf "f=fort; u=une\neval 'alias a=\"true; \"'\na \"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "eval alias with trailing semicolon" "$R/root/.profile"
printf "f=fort; u=une\ntrap 'alias a=eval' USR1\nkill -USR1 \$\$\na \"\${f}\${u}\"\n" > "$W/neg-input"
reject_unsupported "trap defining alias to eval" "$R/root/.profile"
printf 'f=fort; u=une\ncase y in(y)\n  "${f}${u}"\n;; esac\n' > "$W/neg-input"
reject_unsupported "case in(y) without space indirect command" "$R/root/.profile"
printf 'f=fort; u=une\ncase y in(x|y)\n  "${f}${u}"\n;; esac\n' > "$W/neg-input"
reject_unsupported "case in(x|y) without space indirect command" "$R/root/.profile"
printf '%s\n' "eval \"printf '\\146ortune'\"" > "$W/neg-input"
reject_unsupported "eval double-quoted literal backslash octal" "$R/root/.profile"
printf '%s\n' 'alias a="\echo hi"' > "$W/neg-input"
reject_unsupported "alias double-quoted literal backslash" "$R/root/.profile"
printf "(\n  alias x='echo\nfoo'\n)\n" > "$W/neg-input"
reject_unsupported "multiline quoted alias inside subshell" "$R/root/.profile"
printf 'f=fort; u=une\n2>/dev/null case\n"${f}${u}"\n' > "$W/neg-input"
reject_unsupported "non-reserved case after redirection" "$R/root/.profile"
printf 'f=fort; u=une\nA=1 case\n"${f}${u}"\n' > "$W/neg-input"
reject_unsupported "non-reserved case after assignment" "$R/root/.profile"
printf 'f=fort; u=une\ncommand -- case\n"${f}${u}"\n' > "$W/neg-input"
reject_unsupported "non-reserved case after command --" "$R/root/.profile"
printf 'f=fort; u=une\ncommand -p -- case\n"${f}${u}"\n' > "$W/neg-input"
reject_unsupported "non-reserved case after command -p --" "$R/root/.profile"
printf 'f=fort; u=une\nbuiltin -- case\n"${f}${u}"\n' > "$W/neg-input"
reject_unsupported "non-reserved case after builtin --" "$R/root/.profile"
printf 'f=fort; u=une\n>/dev/null A=1 "${f}${u}"\n' > "$W/neg-input"
reject_unsupported "redirect then assignment before indirect command" "$R/root/.profile"
printf 'f=fort; u=une\nif { true; } then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "if brace compound followed by then without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif { true; } 2>/dev/null then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "if brace compound with redirection followed by then" "$R/root/.profile"
printf 'f=fort; u=une\nif ( true ) 2>/dev/null then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "if subshell with redirection followed by then" "$R/root/.profile"
printf 'f=fort; u=une\nif false; then { :; } else "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "brace compound followed by else without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif false; then { :; } elif true; then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "brace compound followed by elif without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif if true; then true; fi then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "nested fi followed by then without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif case x in x) true;; esac then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "esac followed by then without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif for x in a; do true; done then "${f}${u}"; fi\n' > "$W/neg-input"
reject_unsupported "done followed by then without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nwhile { true; } do "${f}${u}"; break; done\n' > "$W/neg-input"
reject_unsupported "while brace compound followed by do without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nuntil { false; } do "${f}${u}"; break; done\n' > "$W/neg-input"
reject_unsupported "until brace compound followed by do without semicolon" "$R/root/.profile"
printf 'f=fort; u=une\nif { true; } then case x in x) "${f}${u}";; esac; fi\n' > "$W/neg-input"
reject_unsupported "if brace compound then case indirect command" "$R/root/.profile"
cp -p "$W/clean-profile" "$R/root/.profile"
cat > "$R/root/.profile" <<'OKDQ'
echo "${f}${u}"
X="${f}${u}"
PATH="$HOME/bin:$PATH"
export FOO="$BAR"
command -v "$foo"
case "$TERM" in xterm) echo "$HOME";; esac
case "$TERM" in xterm|"$OTHER") echo ok ;; esac
case "$TERM" in (xterm|"$OTHER") echo ok ;; esac
case "$TERM" in("$OTHER") echo ok ;; esac
case "$TERM" in(xterm|"$OTHER") echo ok ;; esac
case "$TERM" in x) >/dev/null esac ;; "$OTHER") echo ok ;; esac
{ echo ok; } > "$out"
if true; then :; fi 2>"$err"
case x in x) :;; esac >"$out"
for x in a; do :; done <"$in"
case "$TERM" in
  xterm|"$OTHER")
    echo ok
    ;;
  xterm|$OTHER)
    echo ok2
    ;;
esac
case "$TERM" in
  (esac) echo ok ;;
  "$OTHER") echo ok2 ;;
esac
case "$TERM" in
  ${p}esac) echo ok ;;
  "$OTHER") echo ok2 ;;
esac
case "$TERM" in
  x) echo a ;&
  "$OTHER") echo ok2 ;;
esac
case "$TERM" in
  x)
    echo ok
    ;&
  fortune)
    echo ok2
    ;;
esac
for x do echo "$x"; done
alias ll='ls -la'
trap 'echo bye' EXIT
(
  alias ll='ls -la'
)
(
  trap 'echo bye' EXIT
)
x=$(
  alias ll='ls -la'
)
(
  eval 'echo hi'
)
echo "${x:-$'literal'}"
echo "$'literal'"
command () { echo "$HOME"; }
foo() { echo "$HOME"; }
echo `uname -s`
>/dev/null echo "$HOME"
A="1\"2" echo "$HOME"
exec -a "$arg0" echo "$HOME"
exec 3>"$logfile"
echo "line1
line2" "$HOME"
OKDQ
run >/dev/null
grep -qx 'echo "${f}${u}"' "$R/root/.profile" && grep -qx 'X="${f}${u}"' "$R/root/.profile" &&
    grep -qx 'PATH="$HOME/bin:$PATH"' "$R/root/.profile" && grep -qx 'export FOO="$BAR"' "$R/root/.profile" &&
    grep -qx 'command -v "$foo"' "$R/root/.profile" && grep -qx 'case "$TERM" in xterm) echo "$HOME";; esac' "$R/root/.profile" &&
    grep -qx 'case "$TERM" in xterm|"$OTHER") echo ok ;; esac' "$R/root/.profile" &&
    grep -qx 'case "$TERM" in (xterm|"$OTHER") echo ok ;; esac' "$R/root/.profile" &&
    grep -qx 'case "$TERM" in("$OTHER") echo ok ;; esac' "$R/root/.profile" &&
    grep -qx 'case "$TERM" in(xterm|"$OTHER") echo ok ;; esac' "$R/root/.profile" &&
    grep -qx 'case "$TERM" in x) >/dev/null esac ;; "$OTHER") echo ok ;; esac' "$R/root/.profile" &&
    grep -qx '{ echo ok; } > "$out"' "$R/root/.profile" &&
    grep -qx 'if true; then :; fi 2>"$err"' "$R/root/.profile" &&
    grep -qx 'case x in x) :;; esac >"$out"' "$R/root/.profile" &&
    grep -qx 'for x in a; do :; done <"$in"' "$R/root/.profile" &&
    grep -qx '  xterm|"$OTHER")' "$R/root/.profile" &&
    grep -qx '  xterm|$OTHER)' "$R/root/.profile" &&
    grep -qx '  (esac) echo ok ;;' "$R/root/.profile" &&
    grep -qx '  ${p}esac) echo ok ;;' "$R/root/.profile" &&
    grep -qx '  x) echo a ;&' "$R/root/.profile" &&
    grep -qx '    ;&' "$R/root/.profile" &&
    grep -qx 'for x do echo "$x"; done' "$R/root/.profile" &&
    grep -qx "alias ll='ls -la'" "$R/root/.profile" &&
    grep -qx "trap 'echo bye' EXIT" "$R/root/.profile" &&
    grep -qx "  alias ll='ls -la'" "$R/root/.profile" &&
    grep -qx "  trap 'echo bye' EXIT" "$R/root/.profile" &&
    grep -qx "  eval 'echo hi'" "$R/root/.profile" &&
    grep -qxF 'echo "${x:-$'\''literal'\''}"' "$R/root/.profile" &&
    grep -qxF 'echo "$'\''literal'\''"' "$R/root/.profile" &&
    grep -qx 'command () { echo "$HOME"; }' "$R/root/.profile" &&
    grep -qx 'foo() { echo "$HOME"; }' "$R/root/.profile" &&
    grep -qx 'echo `uname -s`' "$R/root/.profile" &&
    grep -qx '>/dev/null echo "$HOME"' "$R/root/.profile" && grep -qx 'A="1\\"2" echo "$HOME"' "$R/root/.profile" &&
    grep -qx 'exec -a "$arg0" echo "$HOME"' "$R/root/.profile" && grep -qx 'exec 3>"$logfile"' "$R/root/.profile" &&
    grep -qx 'line2" "$HOME"' "$R/root/.profile" || exit 1
ok "double-quoted argument and assignment expansions remain allowed"
cp -p "$W/clean-profile" "$R/root/.profile"
cat > "$R/root/.login" <<'OKLOGIN'
if ( $?prompt ) echo ok
if ( "$TERM" == "xterm" ) echo ok
set path = ($path /usr/local/bin)
alias ll 'ls -la'
if ( $?prompt && "$TERM" == "xterm" ) echo ok
if ( ( $?prompt && "$TERM" == "xterm" ) || $?tcsh ) echo ok
if ( ${?prompt} && "$TERM" == "xterm" ) echo ok
set path = (${HOME}/bin $path)
if ( ( $a | $b ) == 1 ) echo ok
switch ( "$TERM" )
case xterm:
  echo ok
  breaksw
endsw
OKLOGIN
run >/dev/null
grep -qxF 'if ( $?prompt ) echo ok' "$R/root/.login" &&
    grep -qxF 'if ( "$TERM" == "xterm" ) echo ok' "$R/root/.login" &&
    grep -qxF 'set path = ($path /usr/local/bin)' "$R/root/.login" &&
    grep -qxF "alias ll 'ls -la'" "$R/root/.login" &&
    grep -qxF 'if ( $?prompt && "$TERM" == "xterm" ) echo ok' "$R/root/.login" &&
    grep -qxF 'if ( ( $?prompt && "$TERM" == "xterm" ) || $?tcsh ) echo ok' "$R/root/.login" &&
    grep -qxF 'if ( ${?prompt} && "$TERM" == "xterm" ) echo ok' "$R/root/.login" &&
    grep -qxF 'set path = (${HOME}/bin $path)' "$R/root/.login" &&
    grep -qxF 'if ( ( $a | $b ) == 1 ) echo ok' "$R/root/.login" &&
    grep -qxF 'switch ( "$TERM" )' "$R/root/.login" &&
    grep -qxF 'case xterm:' "$R/root/.login" &&
    grep -qxF 'endsw' "$R/root/.login" || exit 1
ok "harmless csh/tcsh .login lines remain allowed"
printf '%s\n' 'if ( 1 ) $cmd' > "$W/neg-input"
reject_unsupported "csh if condition before indirect command in .login" "$R/root/.login"
printf '%s\n' '( $cmd )' > "$W/neg-input"
reject_unsupported "subshell indirect command in .login" "$R/root/.login"
printf '%s\n' "alias x '\$cmd'" > "$W/neg-input"
reject_unsupported "csh alias indirect command in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\nif ( { ${f}${u} } ) echo ok\n' > "$W/neg-input"
reject_unsupported "csh brace status command in if condition in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\nif ( ! { ${f}${u} } ) echo ok\n' > "$W/neg-input"
reject_unsupported "csh negated brace status command in if condition in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\nif ( ( { ${f}${u} } ) ) echo ok\n' > "$W/neg-input"
reject_unsupported "csh nested brace status command in if condition in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\nwhile ( { ${f}${u} } )\n' > "$W/neg-input"
reject_unsupported "csh brace status command in while condition in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\nif ( 1 && { ${f}${u} } ) echo ok\n' > "$W/neg-input"
reject_unsupported "csh brace status command after && in if condition in .login" "$R/root/.login"
printf 'set f = fort\nset u = une\n@ x = { ${f}${u} }\n' > "$W/neg-input"
reject_unsupported "csh brace status command in @ assignment in .login" "$R/root/.login"
cat > "$W/neg-input" <<'NEG'
set f = fort
set u = une
switch ( "$TERM" )
case xterm:
  ${f}${u}
  breaksw
endsw
NEG
reject_unsupported "csh switch case indirect command inside arm in .login" "$R/root/.login"
cat > "$W/neg-input" <<'NEG'
set f = fort
set u = une
switch ( "$TERM" )
case xterm:
  echo ok
  breaksw
endsw
${f}${u}
NEG
reject_unsupported "csh switch case indirect command after endsw in .login" "$R/root/.login"
printf '%s\n' '( true && $cmd )' > "$W/neg-input"
reject_unsupported "subshell && indirect command in .login" "$R/root/.login"
printf '%s\n' '( true || $cmd )' > "$W/neg-input"
reject_unsupported "subshell || indirect command in .login" "$R/root/.login"
printf '%s\n' '( echo ok | $cmd )' > "$W/neg-input"
reject_unsupported "subshell pipe indirect command in .login" "$R/root/.login"
printf '%s\n' 'if ( $?prompt && "$TERM" == "xterm" ) $cmd' > "$W/neg-input"
reject_unsupported "csh compound if condition before indirect command in .login" "$R/root/.login"
printf '%s\n' 'if >/dev/null ( $cmd )' > "$W/neg-input"
reject_unsupported "csh if with redirection before subshell indirect command in .login" "$R/root/.login"
cp -p "$W/clean-login" "$R/root/.login"
printf '%s\n' 'fortune' > "$R/root/.profile"
printf '%s\n' '$cmd' > "$R/home/a/.profile"
rc=0; run >/dev/null 2>&1 || rc=$?
[ "$rc" = 20 ] && grep -qx fortune "$R/root/.profile" || exit 1
ok "late invalid command leaves earlier profiles untouched"
cp -p "$W/clean-profile" "$R/root/.profile"
printf 'echo ready' > "$R/home/a/.profile"
[ "$(run)" = 'QUIET-LOGIN OK 0' ]
ok "restored clean profiles remain idempotent after negative suite"
echo "TEST-QUIET-LOGIN: $pass pass, 0 fail"
