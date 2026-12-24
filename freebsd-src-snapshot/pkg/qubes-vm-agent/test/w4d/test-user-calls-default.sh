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
    env PATH="$B:/usr/bin:/bin" \
        MOCK_NETVM="${1:-0}" MOCK_TYPE="${2:-AppVM}" MOCK_GUI="${3:-True}" MOCK_SVC="${4:-absent}" \
        sh "$T/qubes-user-calls-setup" >/dev/null 2>&1
}
DC="$T/etc/doas.conf"
REF="$T/share/doas.conf.qubes"

# (a) Absent service in graphical AppVM installs 0600 doas.conf matching REF
rm -f "$DC"
check 'absent service in graphical AppVM installs 0600 doas.conf' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=absent sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && test -f "$3" && test ! -L "$3" && cmp -s "$3" "$4" && test "$(/usr/bin/stat -c %a "$3")" = 600' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$REF"

# (b) Absent service in graphical DispVM installs 0600 doas.conf matching REF
rm -f "$DC"
check 'absent service in graphical DispVM installs 0600 doas.conf' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=DispVM MOCK_GUI=True MOCK_SVC=absent sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && test -f "$3" && test ! -L "$3" && cmp -s "$3" "$4" && test "$(/usr/bin/stat -c %a "$3")" = 600' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$REF"

# (c) Explicit 0 removes managed doas.conf
cp "$REF" "$DC"
check 'explicit 0 removes managed doas.conf' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=0 sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && test ! -e "$3"' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC"

# (d) TemplateVM, NetVM, headless, and unreadable service stay off and remove managed doas.conf
for tc in "0:TemplateVM:True:absent" "1:AppVM:True:absent" "0:AppVM:False:absent" "0:AppVM:True:error"; do
    IFS=: read -r nm ty gu sv <<EOF
$tc
EOF
    cp "$REF" "$DC"
    check "stays off for netvm=$nm type=$ty gui=$gu svc=$sv" \
        sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM="$2" MOCK_TYPE="$3" MOCK_GUI="$4" MOCK_SVC="$5" sh "$6" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && test ! -e "$7"' \
        _ "$B" "$nm" "$ty" "$gu" "$sv" "$T/qubes-user-calls-setup" "$DC"
done

# (e) Hand-edited doas.conf (even matching line-1 MARK) is untouched (exit 1 when on, 0 when off)
{ cat "$REF"; echo "# local edit"; } > "$DC"
cp "$DC" "$T/hand.orig"
check 'hand-edited doas.conf with MARK preserved when on (exit 1)' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=absent sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 1 && cmp -s "$3" "$4"' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$T/hand.orig"
check 'hand-edited doas.conf with MARK preserved when off (exit 0)' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=0 sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && cmp -s "$3" "$4"' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$T/hand.orig"

# (f) Symlinked doas.conf is untouched
rm -f "$DC"
echo "target" > "$T/target.conf"
ln -s "$T/target.conf" "$DC"
check 'symlinked doas.conf preserved when on (exit 1)' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=absent sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 1 && test -L "$3" && test "$(cat "$4")" = target' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$T/target.conf"
check 'symlinked doas.conf preserved when off (exit 0)' \
    sh -c 'run_rc=0; env PATH="$1:/usr/bin:/bin" MOCK_NETVM=0 MOCK_TYPE=AppVM MOCK_GUI=True MOCK_SVC=0 sh "$2" >/dev/null 2>&1 || run_rc=$?; test "$run_rc" -eq 0 && test -L "$3" && test "$(cat "$4")" = target' \
    _ "$B" "$T/qubes-user-calls-setup" "$DC" "$T/target.conf"

echo "TEST-USER-CALLS-DEFAULT: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
