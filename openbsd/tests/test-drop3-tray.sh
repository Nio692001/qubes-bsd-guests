#!/bin/sh
# Test the exact session block without touching the host Qubes database or X session.
set -eu
cd "$(dirname "$0")/../.."
gui=$PWD/common/gui-agent-bsd
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drop3.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q
for patch in "$gui"/000[234]-*.patch; do
    git apply --whitespace=nowarn "$patch"
done
for f in bsd/qubes-run-xorg bsd/build-openbsd.sh bsd/pkg/build-pkg-openbsd.sh; do
    sh -n "$f"
done
test "$(cat bsd/pkg/VERSION)" = 0.1.0.19
sed -n '/Network controller only for a GUI network provider/,/^[[:space:]]*) <\/dev\/null/p' bsd/qubes-run-xorg |
    sed -e 's|/usr/local/bin/qubesdb-read|./read|' \
        -e 's|/usr/bin/timeout 3 ||' \
        -e 's|/usr/local/libexec/qubes/qubes-network-control|./tray|' \
        -e 's|^[[:space:]]*) .*|)|' > session
cat >read <<'END'
#!/bin/sh
[ "$1" != /qubes-netvm-gateway ] || exit "$GATEWAY"
test "$1" = /qubes-ip || exit 1
printf %s "$VALUE"
exit "$RC"
END
printf '%s\n' '#!/bin/sh' 'test "$1" = sessionuser && echo started' >tray
chmod +x read tray
export OS=OpenBSD DEFAULT_USER=sessionuser GATEWAY=0
test "$(RC=2 VALUE='' sh session)" = started
test -z "$(RC=0 VALUE=192.0.2.1 sh session)"
test -z "$(RC=2 VALUE=unexpected sh session)"
test -z "$(RC=1 VALUE='' sh session)"
test -z "$(RC=124 VALUE='' sh session)"
test -z "$(GATEWAY=2 RC=2 VALUE='' sh session)"
test -z "$(GATEWAY=124 RC=2 VALUE='' sh session)"
test -z "$(OS=FreeBSD RC=2 VALUE='' sh session)"
rm read
test -z "$(sh session)"
echo "PASS Drop 3 patch series and tray startup checks"
agent=$gui/../../openbsd/agent/qubes-vm-agent
uplink=$agent/files/usr/local/sbin/qubes-uplink
if command -v sha256sum >/dev/null; then pin=$(sha256sum "$uplink" | cut -d" " -f1); else pin=$(sha256 -q "$uplink"); fi
grep -Fq "$pin" "$agent/build-pkg.sh"
grep -Fq '/usr/local/sbin/qubes-uplink </dev/null' "$agent/files/usr/local/libexec/qubes/qubes-late-start"
sed -n '/^cards=""/,/^done$/p' "$uplink" >cards
cat >probe <<'END'
ifconfig() {
    case $1 in
    -a) printf '%s\n' 'lo0: flags=8049' 'iwm0: flags=8802' '  status: no network' 'xnf0: flags=8843' 'em0: flags=8802' ;;
    iwm0|em0|xnf0) echo lladdr ;;
    *) exit 1 ;;
    esac
}
. ./cards
test "$cards" = " iwm0 em0"
END
sh probe
echo 'PASS OpenBSD uplink enumeration and source pin'
