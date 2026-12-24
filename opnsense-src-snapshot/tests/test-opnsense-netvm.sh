#!/bin/sh
# Offline only. Relocate installed paths in disposable copies, never run a host
# service, change the host network, or need root. Run from any directory.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d "$PWD/tests/.netvm.XXXXXXXX") || exit 1
[ -d "$T" ] && [ -n "$T" ] || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
trap 'exit 1' HUP INT TERM
export T
B=$T/bin
mkdir -p "$B" "$T/conf" "$T/etc" "$T/var/run/qubes" "$T/var/log/qubes"
export PATH="$B:/usr/bin:/bin:/usr/local/bin" PYTHONDONTWRITEBYTECODE=1
for f in 30-qubes 50-qubes qubes-netvm-setup-opnsense 50-qubes-newwanip qubes-opnsense-wan qubes.inc; do
    [ -f "guest/$f" ] || continue
    sed -e "s|/opt/qubes/bin|$B|g" -e "s|/usr/sbin/daemon|$B/daemon|g" \
        -e "s|/usr/local/bin/|$B/|g" -e "s|/var/|$T/var/|g" \
        -e "s|/conf/|$T/conf/|g" -e "s|/etc/resolv.conf|$T/etc/resolv.conf|g" \
        -e "s|/usr/local/etc/rc.syshook.d/newwanip/|$B/|g" \
        "guest/$f" > "$B/$f"
    chmod +x "$B/$f"
done
cat > "$B/mock" <<'MOCK'
#!/bin/sh
cmd=${0##*/}
printf '%s %s\n' "$cmd" "$*" >> "$T/log"
case "$cmd" in
    lockf) shift 3; exec "$@" ;;
    qubesdb-read)
        if [ "${DB_ERROR_DNS:-0}" = 1 ]; then
            case "$1" in /qubes-primary-dns|/qubes-secondary-dns) exit 1 ;; esac
        fi
        [ "$DB_ERROR" = 0 ] || exit 1
        [ -f "$T/db$1" ] || exit 2
        cat "$T/db$1" ;;
    qubesdb-write)
        [ "$1" = /qubes-netvm-external-ip ] && [ "$#" = 2 ] || exit 1
        printf '%s' "$2" > "$T/external" ;;
    ifconfig)
        case "$1" in
            -l) echo "$CARDS" ;;
            '') cat "$T/local" "$T/addr" ;;
            *) case " $CARDS " in *" $1 "*)
                if [ "$#" = 2 ] && [ "$2" = ether ]; then
                    printf '\tether 02:00:00:00:00:01\n'
                elif [ "$#" = 1 ]; then
                    cat "$T/addr"
                fi ;; *) exit 1 ;; esac ;;
        esac ;;
    route)
        case "$*" in
            *-inet6*) [ -n "${DEFAULT6:-}" ] || exit 1; echo " interface: $DEFAULT6" ;;
            *) [ -n "$DEFAULT" ] || exit 1; echo " interface: $DEFAULT" ;;
        esac ;;
    pfctl)
        [ "$2" = -a ] || exit 0
        file="$T/${3%/*}"
        case "$4" in
            -f) cat "$5" > "$file"; [ "$FAIL_LOAD" != "$3" ] || exit 1 ;;
            -F) : > "$file" ;;
        esac ;;
    pkill)
        if [ "$1" = -U ] && [ "$2" = 0 ]; then
            case "$3" in
                -F) touch "$4.dead" ;;
                -f) printf '%s\n' "$4" >> "$T/killed_f" ;;
            esac
        fi ;;
    pgrep)
        [ -n "$RUNNING" ] || exit 1
        if [ "$1" = -U ] && [ "$2" = 0 ] && [ "$3" = -F ]; then
            [ ! -f "$4.dead" ] || exit 1
        elif [ "$1" = -U ] && [ "$2" = 0 ] && [ "$3" = -f ]; then
            [ ! -f "$T/killed_f" ] || ! grep -qxF -- "$4" "$T/killed_f" || exit 1
        fi
        echo "$*" | tr -d '[]' | grep -Eq "$RUNNING" ;;
    daemon) case "$*" in *"$FAIL_DAEMON.log"*) exit 1 ;; esac ;;
    php)
        # Only the config query is simulated. No implementation of WAN policy here.
        if [ "$2" = --wan-if ]; then
            if [ -n "$PHP_XML" ]; then exec "$PHP_XML" "$@"; fi
            python3 -c 'import sys, xml.etree.ElementTree as ET
print(ET.parse(sys.argv[1]).findtext("interfaces/wan/if", "").strip())' "$T/conf/config.xml"
        else
            echo "$*" >> "$T/wan-write"
            exit "$PHP_STATUS"
        fi ;;
esac
MOCK
chmod +x "$B/mock"
for cmd in qubesdb-read qubesdb-write qubesdb-daemon qrexec-agent qubes-updates-proxy \
    ifconfig route pfctl sysctl pgrep pkill daemon lockf ldconfig sleep arp ndp php; do
    ln -s mock "$B/$cmd"
done
PHP_XML=
for php in /usr/bin/php /usr/local/bin/php; do
    if [ -x "$php" ] && "$php" -r 'exit(function_exists("simplexml_load_file") ? 0 : 1);'; then
        PHP_XML=$php
        break
    fi
done
export PHP_XML
ln -s "$(command -v python3)" "$B/python3"
pass=0 fail=0
check() {
    name=$1
    shift
    if "$@"; then pass=$((pass+1)); echo "ok - $name"
    else fail=$((fail+1)); echo "FAIL - $name"; fi
}
has() { grep -qF -- "$2" "$T/$1" 2>/dev/null; }
no_rules() { [ -f "$T/$1" ] && ! grep -q '[^[:space:]]' "$T/$1"; }
lacks() { [ -f "$T/$1" ] && ! has "$@"; }
put() { printf '%s\n' "$2" > "$T/db/$1"; }
wan() {
    cat > "$T/conf/config.xml" <<EOF
<opnsense><interfaces>
  <lan><if>xn0</if></lan><wan>
    <if>$1</if>
  </wan></interfaces></opnsense>
EOF
}
reset_case() {
    rm -rf "${T:?}/db" "$T/killed_f" "$T"/var/run/qubes/*.pid "$T"/var/run/qubes/*.dead
    mkdir -p "$T/db/qubes-service"
    for f in log qubes-nat qubes-rdr qubes-vif qubes-tail wan-write etc/resolv.conf; do : > "$T/$f"; done
    echo stale > "$T/external"
    put name test
    put qubes-netvm-gateway 10.137.0.1
    put qubes-netvm-primary-dns 10.139.1.1
    put qubes-netvm-secondary-dns 10.139.1.2
    export CARDS='lo0 lo1 xn0 xn1 igc0 wlan0 pppoe0' DEFAULT=igc0 DEFAULT6='' DB_ERROR=0 DB_ERROR_DNS=0 FAIL_LOAD='' \
        FAIL_DAEMON=never RUNNING='' PHP_STATUS=0
    wan igc0
    printf '%s\n' 'inet 127.0.0.1 netmask 0xff000000' 'inet 10.137.0.1 netmask 0xffffffff' > "$T/local"
    echo 'inet 192.0.2.20 netmask 0xffffff00' > "$T/addr"
}
run() {
    rc=0
    "$B/$1" > "$T/output" 2>&1 || rc=$?
}
setup() { run qubes-netvm-setup-opnsense; }

reset_case
cat > "$T/etc/resolv.conf" <<'EOF'
nameserver ::1
nameserver 127.0.0.1
nameserver 127.42.0.1
nameserver 0.0.0.0
nameserver 256.1.2.3
nameserver 10.0.1
nameserver 1.2.3.4 extra
nameserver 192.0.2.53 # WAN DHCP
nameserver 198.51.100.53
EOF
setup
check 'physical WAN setup succeeds' test "$rc" = 0
check 'default route beats unrelated Xen card' has qubes-nat 'nat on igc0 inet from <qubes_downstream> to any -> (igc0)'
check 'physical offloads left alone' lacks log 'ifconfig igc0 -'
check 'external IPv4 with prefix' has external 'inet 192.0.2.20/24'
check 'validated preferred external resolver' has qubes-rdr 'rdr on qubes_vif proto { tcp udp } from <qubes_downstream> to 10.139.1.1 port 53 -> 192.0.2.53'
check 'second external resolver' has qubes-rdr '10.139.1.2 port 53 -> 198.51.100.53'
check 'no rdr pass' lacks qubes-rdr 'rdr pass'
check 'no service key starts worker' has log 'qubes-firewall.pid'
check 'no service key blocks unmatched clients' has qubes-tail 'inet from any to ! <qubes_self>'
check 'without gateway6 block IPv6' has qubes-vif 'block drop quick on qubes_vif inet6'
check 'no IPv6 forwarding without feature' lacks log 'ip6.forwarding=1'
check 'root-only stop' has log 'pkill -U 0 -f'
check 'root-only wait' has log 'pgrep -U 0 -f'
check 'proxy off by default' lacks log 'qubes-updates-proxy.pid -o'

reset_case
DEFAULT=xn1
wan xn1
put qubes-primary-dns 203.0.113.53
put qubes-secondary-dns '198.51.100.1 pass all'
put qubes-service/qubes-firewall ''
put qubes-service/qubes-updates-proxy 1
echo 'nameserver 127.0.0.1' > "$T/etc/resolv.conf"
setup
check 'Xen WAN setup succeeds' test "$rc" = 0
check 'routed Xen card selected' has qubes-nat 'nat on xn1 '
check 'Xen aggregation and segmentation off' has log 'ifconfig xn1 -lro -tso'
check 'Xen IPv4 checksums off' has log 'ifconfig xn1 -rxcsum -txcsum'
check 'Xen IPv6 checksums off' has log 'ifconfig xn1 -rxcsum6 -txcsum6'
check 'single valid Qubes resolver cycles before file fallback' has qubes-rdr '10.139.1.2 port 53 -> 203.0.113.53'
check 'malformed Qubes DNS discarded' lacks qubes-rdr 'pass all'
check 'empty firewall value enables worker' has log 'qubes-firewall.pid'
check 'updates proxy supervised on request' has log 'qubes-updates-proxy.pid -o'
put qubes-service/qubes-updates-proxy 0
: > "$T/log"
setup
check 'disabled updates proxy stopped' has log "pkill -U 0 -f ^$B/python3 $B/qubes-updates-proxy([[:space:]]|\$)"

reset_case
wan xn1
setup
check 'configured Xen WAN takes priority over another default' has qubes-nat 'nat on xn1 '
DEFAULT=xn0
setup
check 'routed Xen WAN takes priority over configured Xen' has qubes-nat 'nat on xn0 '
reset_case
DEFAULT=
wan missing0
setup
check 'absent configured device blocks clients' grep -qx 'block drop quick on qubes_vif' "$T/qubes-vif"
check 'absent device never reaches PF' no_rules qubes-nat

reset_case
DEFAULT=
wan wlan0
: > "$T/addr"
printf 'nameserver ::1\nnameserver 127.0.0.1\n' > "$T/etc/resolv.conf"
setup
check 'Wi-Fi before lease uses XML WAN' has qubes-nat 'nat on wlan0 '
check 'no lease clears published address' test ! -s "$T/external"
check 'local DNS redirected and tagged' has qubes-rdr '10.139.1.1 port 53 tag QUBES_DNS -> 127.0.0.1'
check 'second virtual DNS reaches Unbound' has qubes-rdr '10.139.1.2 port 53 tag QUBES_DNS -> 127.0.0.1'
check 'direct loopback blocked before worker' has qubes-vif 'to 127.0.0.0/8 ! tagged QUBES_DNS'
check 'base never passes DNS around client rules' lacks qubes-vif 'pass '
check 'no local pass without a client rule' lacks qubes-tail 'port 53'
check 'unmatched self traffic refused' has qubes-tail 'block return in quick on qubes_vif to (self)'
put qubes-service/qubes-firewall 0
echo 'nameserver ::1' > "$T/etc/resolv.conf"
: > "$T/log"
setup
check 'explicit zero disables firewall' lacks log 'qubes-firewall.pid -o'
check 'explicit zero removes default deny' lacks qubes-tail 'to ! <qubes_self>'
check 'loopback-only resolution uses IPv4 listener' has qubes-rdr '-> 127.0.0.1'
check 'only tagged DNS allowed with firewall off' has qubes-tail 'to 127.0.0.1 port 53 tagged QUBES_DNS'
check 'tagged pass before self block' awk '/port 53 tagged/{dns=NR} /block return .*to \(self\)/{exit !(dns && dns<NR)}' "$T/qubes-tail"

reset_case
echo 'nameserver 2001:db8::53' > "$T/etc/resolv.conf"
put qubes-netvm-secondary-dns '10.139.1.2 pass all'
setup
check 'no IPv4 resolver empties rdr' no_rules qubes-rdr
check 'DNS blocked without a resolver' has qubes-vif 'to 10.139.1.1 port 53'
check 'bad virtual DNS cannot inject rules' lacks qubes-vif 'pass all'
reset_case
wan xn1
DEFAULT=
put qubes-netvm-gateway6 fd09::1
put qubes-service/qubes-firewall 1
printf '%s\n' 'inet6 fe80::1%xn1 prefixlen 64' 'inet6 fd09::2 prefixlen 64 temporary' \
    'inet6 fd09::3 prefixlen 64' >> "$T/addr"
setup
check 'configured Xen before default route' has qubes-nat 'nat on xn1 '
check 'gateway6 installed locally' has log 'ifconfig lo1 inet6 fd09::1 prefixlen 128 alias up'
check 'NAT66 uses stable uplink address' has qubes-nat 'inet6 from <qubes_downstream6> to any -> fd09::3'
check 'external IPv6 published' has external 'inet6 fd09::3/64'
check 'IPv6 clients table' has log '-t qubes_downstream6 -T add 100::'
check 'local address table includes IPv6' grep -q 'qubes_self -T replace .*fd09::3' "$T/log"
check 'IPv6 forwarding enabled' has log 'net.inet6.ip6.forwarding=1'
check 'router advertisements accepted upstream' has log 'net.inet6.ip6.rfc6204w3=1'
check 'client router advertisements and redirects blocked' has qubes-vif 'icmp6-type { routeradv, redir }'
check 'IPv6 loopback blocked' has qubes-vif 'block drop in quick on qubes_vif inet6 to ::1'
check 'IPv6 link-local non-ICMPv6 blocked' has qubes-vif 'block drop in quick on qubes_vif inet6 proto ! icmp6 to fe80::/10'
check 'IPv6 anti-spoof' has qubes-vif 'on ! qubes_vif inet6 from <qubes_downstream6>'
check 'IPv6 default deny' has qubes-tail 'return-icmp6 (admin-unr)'
check 'IPv6 ICMP to dynamic self' has qubes-tail 'proto icmp6 to (self)'
check 'IPv6 no blanket drop' lacks qubes-vif 'block drop quick on qubes_vif inet6'
check 'no link-local in NAT' lacks qubes-nat 'fe80:'
sed '/^inet6/d' "$T/addr" > "$T/v4"
mv "$T/v4" "$T/addr"
setup
check 'no stable IPv6 uses dynamic primary address' has qubes-nat 'inet6 from <qubes_downstream6> to any -> (xn1:0)'
reset_case
DEFAULT=
wan 'bad name'
echo stale > "$T/qubes-nat"
setup
check 'no usable uplink reported' has output 'no usable uplink'
check 'no stale NAT without WAN' no_rules qubes-nat
check 'no stale external IP without WAN' test ! -s "$T/external"
check 'no forwarding without WAN' grep -qx 'block drop quick on qubes_vif' "$T/qubes-vif"
reset_case
FAIL_DAEMON=qubes-firewall
setup
check 'firewall startup failure reported' test "$rc" != 0
check 'no pass on firewall startup failure' test ! -s "$T/qubes-tail"
reset_case
FAIL_LOAD=qubes-rdr/main
setup
check 'anchor load failure reported' test "$rc" != 0
check 'failed load flushes tail' test ! -s "$T/qubes-tail"
check 'failed load blocks clients' grep -qx 'block drop quick on qubes_vif' "$T/qubes-vif"
check 'failure does not enable forwarding' lacks log 'forwarding=1'
reset_case
DB_ERROR=1
setup
check 'QubesDB error reported' test "$rc" != 0
check 'QubesDB outage leaves rules alone' lacks log 'pfctl '
reset_case
rm "$T/db/qubes-netvm-gateway"
setup
check 'non-NetVM stops cleanly' test "$rc" = 0
check 'non-NetVM stops proxy' has log "pkill -U 0 -f ^$B/python3 $B/qubes-updates-proxy([[:space:]]|\$)"
check 'non-NetVM clears publication' test ! -s "$T/external"
check 'non-NetVM does not enable forwarding' lacks log 'forwarding=1'

reset_case
DEFAULT=
DEFAULT6=igc0
wan ''
put qubes-netvm-gateway6 fd09::1
printf '%s\n' 'inet6 fd09::4 prefixlen 64' > "$T/addr"
setup
check 'IPv6-only uplink falls back to inet6 default route' has qubes-nat 'nat on igc0 inet6 from <qubes_downstream6> to any -> fd09::4'

reset_case
DEFAULT=pppoe0
wan pppoe0
printf '%s\n' 'inet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff' \
    'inet6 2001:db8::2 --> 2001:db8::1 prefixlen 128' > "$T/addr"
setup
check 'point-to-point IPv4 uses netmask prefixlen' grep -qx 'inet 198.51.100.20/32' "$T/external"
check 'point-to-point IPv6 uses prefixlen keyword' grep -qx 'inet6 2001:db8::2/128' "$T/external"

reset_case
wan wlan0
DEFAULT=wlan0
: > "$T/var/run/qubes/qubes-firewall.pid"
: > "$T/var/run/qubes/xl-devd.pid"
RUNNING='qubes-firewall[.]pid|qubes-firewall-pf|xl-devd[.]pid|xl devd'
echo 'nameserver 198.51.100.54' > "$T/etc/resolv.conf"
echo 'inet 198.51.100.24 netmask 0xfffff000' > "$T/addr"
run 50-qubes-newwanip
check 'newwanip hook succeeds' test "$rc" = 0
check 'lease refreshes NAT' has qubes-nat 'nat on wlan0 '
check 'lease refreshes DNS' has qubes-rdr '-> 198.51.100.54'
check 'lease refreshes self table' grep -q 'qubes_self -T replace .*198.51.100.24' "$T/log"
check 'lease refreshes external IP' has external 'inet 198.51.100.24/20'
check 'lease reloads only anchored firewall worker' has log "pkill -HUP -U 0 -f ^$B/python3 $B/qubes-firewall-pf([[:space:]]|\$)"
check 'lease SIGHUP pattern cannot match daemon supervisor' lacks log 'pkill -HUP -U 0 -f [q]ubes-firewall-pf'
check 'lease leaves xl alone' lacks log "pkill -U 0 -f ^$B/xl devd"
check 'lease does not duplicate xl' lacks log 'xl-devd.pid -o'
: > "$T/log"
rm -f "$T/killed_f" "$T"/var/run/qubes/*.dead
: > "$T/var/run/qubes/qubes-firewall.pid"
RUNNING='qubes-firewall[.]pid|xl-devd[.]pid|xl devd'
run 50-qubes-newwanip
check 'dead worker in daemon backoff restarts cleanly on refresh' has log 'qubes-firewall.pid -o'
: > "$T/log"
rm -f "$T/killed_f" "$T"/var/run/qubes/*.dead "$T/var/run/qubes/qubes-firewall.pid"
RUNNING='qubes-firewall-pf|xl-devd[.]pid|xl devd'
run 50-qubes-newwanip
check 'orphaned worker without supervisor restarts cleanly on refresh' has log 'qubes-firewall.pid -o'
check 'OPNsense plugin subscribes to newwanip' has bin/qubes.inc "'newwanip' => ['qubes_newwanip"
check 'OPNsense plugin subscribes to dns' has bin/qubes.inc "'dns' => ['qubes_newwanip"
check 'OPNsense plugin guards PHP 8 parameter defaults and type' has bin/qubes.inc 'function qubes_newwanip($verbose = false, $interfaces = [])'
check 'OPNsense plugin allows multi-WAN refresh' lacks bin/qubes.inc "in_array('wan'"
reset_case
rm "$T/db/qubes-netvm-gateway"
run 50-qubes-newwanip
check 'lease harmless outside NetVM' test "$rc" = 0
check 'lease outside NetVM touches no anchors' lacks log 'pfctl '
reset_case
put qubes-ip 10.137.0.1
put qubes-gateway 10.137.0.2
run 30-qubes
check 'early root-only daemon stop' has log 'pkill -U 0 -x qubesdb-daemon'
check 'physical WAN preserved when Xen temporarily attached' test ! -s "$T/wan-write"
check 'physical WAN guard logged' has var/log/qubes/early.log 'preserving WAN'
check 'writer independently checks physical WAN before models' awk '
    /--force-xen/ {force=NR}
    /preserving WAN/ {guard=NR}
    /new Gateways/ {exit !(force && guard && guard < NR)}' "$B/qubes-opnsense-wan"
if [ -n "$PHP_XML" ]; then
    # A fake OPNsense model exits at construction. This exercises the actual
    # PHP guard and override without ever reaching a config write.
    mkdir -p "$T/script"
    cat > "$T/script/load_phalcon.php" <<'PHP'
<?php
namespace OPNsense\Core;
class Config {
    public static function getInstance() { return new self(); }
    public function object() { return simplexml_load_file(getenv('T') . '/conf/config.xml'); }
}
namespace OPNsense\Routing;
class Gateways { public function __construct() { exit(42); } }
PHP
    writer() {
        "$PHP_XML" -d "include_path=$T" "$B/qubes-opnsense-wan" "$@" xn0 10.137.0.1 10.137.0.2
    }
    check 'PHP refuses physical reassignment before model construction' writer
    rc=0
    writer --force-xen || rc=$?
    check 'manual PHP override reaches gateway model' test "$rc" = 42
else
    echo 'SKIP - PHP with SimpleXML unavailable, XML query simulated and writer guard checked statically'
fi
echo '<broken' > "$T/conf/config.xml"
: > "$T/wan-write"
run 30-qubes
check 'unreadable WAN config never written' test ! -s "$T/wan-write"
wan xn1
run 30-qubes
check 'early chooses configured Xen WAN' has wan-write 'qubes-opnsense-wan xn1 10.137.0.1 10.137.0.2'
PHP_STATUS=1
run 30-qubes
check 'early propagates writer failure' test "$rc" != 0
reset_case
wan ''
run 30-qubes
check 'no upstream means no config write' test ! -s "$T/wan-write"
put qubes-ip 10.137.0.1
put qubes-gateway 10.137.0.2
run 30-qubes
check 'unassigned WAN may use first Xen NIC' has wan-write 'qubes-opnsense-wan xn0 10.137.0.1 10.137.0.2'
check 'start hook supervises QubesDB' has bin/50-qubes 'qubesdb-sup.pid'
check 'start hook supervises qrexec-agent under daemon' has bin/50-qubes 'qrexec-agent.pid'
check 'start hook runs qrexec without fork server' has bin/50-qubes 'qrexec-agent --no-fork-server'
check 'start hook looks for root daemon' has bin/50-qubes 'pgrep -U 0 -x qubesdb-daemon'
check 'start hook kills supervisor root-only' has bin/50-qubes 'pkill -U 0 -F'
check 'netvm setup uses lockf -k' has bin/qubes-netvm-setup-opnsense 'lockf -k'

# Wave 4C regressions: T-077, T-079, T-090, T-096, T-097
reset_case
put qubes-netvm-gateway6 fd09::1
setup
check 'T-077 inbound IPv4 client-to-downstream block in 0base (before qubes-firewall)' has qubes-vif 'block drop in quick on qubes_vif inet to <qubes_downstream>'
check 'T-077 inbound IPv6 client-to-downstream6 block in 0base (before qubes-firewall)' has qubes-vif 'block drop in quick on qubes_vif inet6 to <qubes_downstream6>'
check 'T-090 UDP 68/546 anti-spoof drop in 0base (before qubes-firewall)' has qubes-vif 'block drop in quick on qubes_vif proto udp to port { 68, 546 }'
check 'T-090 unreachable port 68 rule removed from tail' lacks qubes-tail 'port 68'
check 'T-079 broadcast and IPv4 multicast blocked in 0base' has qubes-vif 'block drop in quick on qubes_vif inet to { 224.0.0.0/4, 255.255.255.255/32 }'
check 'T-079 IPv6 non-ICMPv6 multicast ff00::/8 blocked in 0base' has qubes-vif 'block drop in quick on qubes_vif inet6 proto ! icmp6 to ff00::/8'

# T-096: 50-qubes uses --wan-if (no arp on spare xn0 for physical WAN; uses xn1 when WAN=xn1)
reset_case
wan igc0
put qubes-gateway 10.137.0.2
run 50-qubes
check 'T-096 50-qubes skips arp -S when WAN is physical igc0 with spare xn0' lacks log 'arp -S'
check 'T-096 50-qubes launches supervised qrexec-agent' has log 'qrexec-agent.pid'
reset_case
wan xn1
put qubes-gateway 10.137.0.2
run 50-qubes
check 'T-096 50-qubes pins gateway ARP for configured Xen WAN xn1' has log 'arp -S 10.137.0.2'
check 'T-096 50-qubes logs selected xn1 not xn0' has var/log/qubes/start.log 'uplink xn1 gateway 10.137.0.2'

# T-096: 30-qubes preserves saved DNS on transient QubesDB DNS read failure
reset_case
wan xn1
put qubes-ip 10.137.0.1
put qubes-gateway 10.137.0.2
DB_ERROR_DNS=1
run 30-qubes
check 'T-096 30-qubes defers config write on transient DNS read error' test "$rc" != 0
check 'T-096 30-qubes does not overwrite saved DNS on timeout' test ! -s "$T/wan-write"

# T-096: qubes-opnsense-wan preserves non-placeholder LAN and skips non-IPv4 DNS (static check when php absent)
check 'T-096 qubes-opnsense-wan skips non-IPv4 DNS instead of exiting 2' has bin/qubes-opnsense-wan 'skipping non-IPv4 DNS entry'
check 'T-096 qubes-opnsense-wan guards empty ifconfig -l before LAN check' has bin/qubes-opnsense-wan 'keeping non-placeholder LAN'

# T-097: qubes-opn-netvm POSIX sed [[:blank:]], live-root QUBES_TEST_ROOT gate, boot failure exit code
NROOT="$T/opn-root"
mkdir -p "$NROOT/boot/netvm" "$NROOT/boot/kernel.test" "$NROOT/etc/xen/scripts" \
    "$NROOT/usr/local/share/qubes/netvm" "$NROOT/var/backups/qubes-opn-netvm" "$NROOT/var/run"
printf 'hotplug_wait\n' > "$NROOT/boot/netvm/kernel"
printf 'hotplug_wait\n' > "$NROOT/boot/kernel.test/kernel"
cat > "$B/strings" <<'STR'
#!/bin/sh
cat "$1"
STR
chmod +x "$B/strings"
printf 'kernel="netvm"\n' > "$NROOT/boot/loader.conf.local"
OPN_NETVM="$PWD/pkg/qubes-vm-agent/flavor/opnsense/usr/local/sbin/qubes-opn-netvm"
st_netvm=$(QUBES_ROOT="$NROOT" sh "$OPN_NETVM" status)
check 'T-097 POSIX sed preserves kernel name containing t (netvm)' \
    sh -c 'printf "%s\n" "$1" | grep -q "next kernel: /boot/netvm/kernel tunable: yes"' _ "$st_netvm"
printf '\tkernel="kernel.test"\n' > "$NROOT/boot/loader.conf.local"
st_tab=$(QUBES_ROOT="$NROOT" sh "$OPN_NETVM" status)
check 'T-097 POSIX sed handles tab-indented kernel= line' \
    sh -c 'printf "%s\n" "$1" | grep -q "next kernel: /boot/kernel.test/kernel tunable: yes"' _ "$st_tab"
: > "$NROOT/.qubes-test-hooks"
st_live=$(QUBES_ROOT="" QUBES_TEST_ROOT="$NROOT" QUBES_NETVM_KERNEL="$NROOT/boot/netvm/kernel" sh "$OPN_NETVM" status)
check 'T-097 QUBES_TEST_ROOT ignored on live root (QUBES_ROOT empty)' \
    sh -c '! printf "%s\n" "$1" | grep -q "$2"' _ "$st_live" "$NROOT/boot/netvm/kernel"
# T-097 boot reconciliation returns nonzero when shipped script is missing/mismatched
printf '# >>> qubes-opn-netvm (Qubes net qube: vif-route-qubes v4 + hotplug wait; remove with qubes-opn-netvm disable)\nhw.xnb.hotplug_wait="1"\n# <<< qubes-opn-netvm\n' > "$NROOT/boot/loader.conf.local"
printf 'corrupt\n' > "$NROOT/usr/local/share/qubes/netvm/vif-route-qubes"
cat > "$B/sysctl" <<'SYS'
#!/bin/sh
[ "$2" = hw.xnb.hotplug_wait ] && echo 1
SYS
chmod +x "$B/sysctl"
brc=0
QUBES_ROOT="$NROOT" QUBES_TEST_ROOT="$NROOT" sh "$OPN_NETVM" boot >/dev/null 2>&1 || brc=$?
check 'T-097 qubes-opn-netvm boot returns nonzero on checksum mismatch' test "$brc" != 0

for scr in guest/qubes-netvm-setup-opnsense guest/50-qubes pkg/qubes-vm-agent/opn-guest/50-qubes; do
    vfn=$(sed -n '/^valid_ip6() {/,/^}/p' "$scr")
    bad_ok=1
    for bad in ':::' '1:2' '1::2::3' '12345::1'; do
        if sh -c "$vfn; valid_ip6 \"\$1\"" _ "$bad"; then bad_ok=0; fi
    done
    good_ok=1
    for good in 'fd09::1' '2001:db8:0:0:0:0:0:1'; do
        if ! sh -c "$vfn; valid_ip6 \"\$1\"" _ "$good"; then good_ok=0; fi
    done
    check "N2/T-088 $scr valid_ip6 rejects malformed and accepts valid IPv6" \
        sh -c 'test "$1" = 1 && test "$2" = 1' _ "$bad_ok" "$good_ok"
done

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
