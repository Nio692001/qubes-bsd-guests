#!/bin/sh
# Offline unit tests for FreeBSD qubes-user-calls-setup (T-113: DOAS_DEFAULT=1).
set -eu
ROOT=$(cd "$(dirname "$0")/../../../../.." && pwd)
SRC="$ROOT/freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-user-calls-setup"
REF_SRC="$ROOT/openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/share/qubes/doas.conf.qubes"

T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT HUP INT TERM
B="$T/bin"
mkdir -p "$B" "$T/etc" "$T/share"
cp "$REF_SRC" "$T/share/doas.conf.qubes"
chmod 644 "$T/share/doas.conf.qubes"

cat > "$B/id" <<'SH'
#!/bin/sh
echo 0
SH
cat > "$B/logger" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$B/timeout" <<'SH'
#!/bin/sh
shift
exec "$@"
SH
cat > "$B/chown" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$B/stat" <<'SH'
#!/bin/sh
if [ "${1:-}" = "-f" ] && [ "${2:-}" = "%Lp:%Su:%Sg" ]; then
    mode=$(/usr/bin/stat -c '%a' "$3") || exit 1
    printf '%s:root:wheel\n' "$mode"
    exit 0
fi
exec /usr/bin/stat "$@"
SH
cat > "$B/sha256" <<'SH'
#!/bin/sh
if [ "${1:-}" = "-q" ]; then
    if [ -f "${2:-}" ] && grep -qx '# HISTORICAL-KNOWN-V1' "$2"; then
        echo 694240d0ae92890bef019f582a3719d5ba656f1f8ae0b61058837aa21166ed1a
        exit 0
    fi
    sha256sum "$2" | awk '{print $1}'
    exit $?
fi
exec sha256sum "$@"
SH
cat > "$B/doas" <<'SH'
#!/bin/sh
if [ "${1:-}" = "-C" ] && [ -f "${2:-}" ]; then
    exit 0
fi
exit 1
SH
cat > "$B/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/name) echo test-vm; exit 0 ;;
/qubes-netvm-gateway)
    [ "${MOCK_NETVM:-0}" = 1 ] && { echo 10.137.0.1; exit 0; }
    exit 2 ;;
/qubes-vm-type) echo "${MOCK_TYPE:-AppVM}"; exit 0 ;;
/qubes-gui-enabled) echo "${MOCK_GUI:-True}"; exit 0 ;;
/qubes-service/qubes-user-doas)
    case "${MOCK_SVC:-absent}" in
    absent) exit 2 ;;
    error) exit 1 ;;
    *) printf '%s\n' "$MOCK_SVC"; exit 0 ;;
    esac ;;
*) exit 2 ;;
esac
SH
chmod +x "$B"/*

sed \
    -e "s|^PATH=.*|PATH=$B:/usr/bin:/bin; export PATH|" \
    -e "s|^QDB=.*|QDB=$B/qubesdb-read|" \
    -e "s|^DOAS=.*|DOAS=$B/doas|" \
    -e "s|^DC=.*|DC=$T/etc/doas.conf|" \
    -e "s|^REF=.*|REF=$T/share/doas.conf.qubes|" \
    -e "s|/usr/bin/timeout|$B/timeout|g" \
    "$SRC" > "$T/qubes-user-calls-setup"
chmod 755 "$T/qubes-user-calls-setup"

pass=0; fail=0
check() {
    name=$1; shift
    if "$@"; then
        pass=$((pass + 1)); echo "PASS $name"
    else
        fail=$((fail + 1)); echo "FAIL $name"
    fi
}
run_setup() {
    run_rc=0
    env PATH="$B:/usr/bin:/bin" \
        MOCK_NETVM="${1:-0}" MOCK_TYPE="${2:-AppVM}" MOCK_GUI="${3:-True}" MOCK_SVC="${4:-absent}" \
        sh "$T/qubes-user-calls-setup" >/dev/null 2>&1 || run_rc=$?
    return "$run_rc"
}
run_expect() {
    want_rc=$1; shift
    got_rc=0
    run_setup "$@" || got_rc=$?
    test "$got_rc" -eq "$want_rc"
}
DC="$T/etc/doas.conf"
REF="$T/share/doas.conf.qubes"

test_install_on() {
    rm -f "$DC"
    run_expect 0 0 "$1" True absent && test -f "$DC" && test ! -L "$DC" && cmp -s "$DC" "$REF" && test "$(/usr/bin/stat -c %a "$DC")" = 600
}
test_off_removes() {
    rm -f "$DC"
    cp "$REF" "$DC"
    run_expect 0 "$1" "$2" "$3" "$4" && test ! -e "$DC" && test ! -L "$DC"
}
test_hand_edited() {
    rm -f "$DC"
    { cat "$REF"; echo "# local edit"; } > "$DC"
    cp "$DC" "$T/hand.orig"
    run_expect "$1" 0 AppVM True "$2" && test -f "$DC" && test ! -L "$DC" && cmp -s "$DC" "$T/hand.orig"
}
test_hist_on() {
    rm -f "$DC"
    printf '%s\n' '# HISTORICAL-KNOWN-V1' > "$DC"
    chmod 644 "$DC"
    run_expect 0 0 AppVM True absent && test -f "$DC" && test ! -L "$DC" && cmp -s "$DC" "$REF" && test "$(/usr/bin/stat -c %a "$DC")" = 600
}
test_hist_off() {
    rm -f "$DC"
    printf '%s\n' '# HISTORICAL-KNOWN-V1' > "$DC"
    chmod 644 "$DC"
    run_expect 0 0 AppVM True 0 && test ! -e "$DC" && test ! -L "$DC"
}
test_symlink_managed() {
    rm -f "$DC" "$T/managed-target.conf"
    cp "$REF" "$T/managed-target.conf"
    chmod 600 "$T/managed-target.conf"
    ln -s "$T/managed-target.conf" "$DC"
    run_expect "$1" 0 AppVM True "$2" && test -L "$DC" && test "$(readlink "$DC")" = "$T/managed-target.conf" && cmp -s "$T/managed-target.conf" "$REF"
}
test_symlink_dangling() {
    rm -f "$DC" "$T/dangling-target.conf"
    ln -s "$T/dangling-target.conf" "$DC"
    run_expect "$1" 0 AppVM True "$2" && test -L "$DC" && test "$(readlink "$DC")" = "$T/dangling-target.conf" && test ! -e "$T/dangling-target.conf"
}

# (a) Absent service in graphical AppVM installs 0600 doas.conf matching REF
check 'absent service in graphical AppVM installs 0600 doas.conf' test_install_on AppVM

# (b) Absent service in graphical DispVM installs 0600 doas.conf matching REF
check 'absent service in graphical DispVM installs 0600 doas.conf' test_install_on DispVM

# (c) Explicit 0 removes managed doas.conf
check 'explicit 0 removes managed doas.conf' test_off_removes 0 AppVM True 0

# (d) TemplateVM, NetVM, headless, and unreadable service stay off and remove managed doas.conf
for tc in "0:TemplateVM:True:absent" "1:AppVM:True:absent" "0:AppVM:False:absent" "0:AppVM:True:error"; do
    IFS=: read -r nm ty gu sv <<EOF
$tc
EOF
    check "stays off for netvm=$nm type=$ty gui=$gu svc=$sv" test_off_removes "$nm" "$ty" "$gu" "$sv"
done

# (e) Hand-edited doas.conf (even matching line-1 MARK) is untouched (exit 1 when on, 0 when off)
check 'hand-edited doas.conf with MARK preserved when on (exit 1)' test_hand_edited 1 absent
check 'hand-edited doas.conf with MARK preserved when off (exit 0)' test_hand_edited 0 0

# (f) Historical KNOWN digest copy is treated as ours (replaced with REF when on, removed when off)
check 'historical KNOWN doas.conf replaced when on (exit 0)' test_hist_on
check 'historical KNOWN doas.conf removed when off (exit 0)' test_hist_off

# (g) Symlink to a managed copy is untouched (exit 1 when on, 0 when off)
check 'symlink to managed doas.conf preserved when on (exit 1)' test_symlink_managed 1 absent
check 'symlink to managed doas.conf preserved when off (exit 0)' test_symlink_managed 0 0

# (h) Dangling symlink is untouched (exit 1 when on, 0 when off)
check 'dangling symlink doas.conf preserved when on (exit 1)' test_symlink_dangling 1 absent
check 'dangling symlink doas.conf preserved when off (exit 0)' test_symlink_dangling 0 0

echo "TEST-USER-CALLS-DEFAULT: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
