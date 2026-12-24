#!/bin/sh
# Offline unit tests for FreeBSD Wave 4C NetVM, DNS-watch, setup-network, Wi-Fi/uplink,
# IPv6 privacy, and both FreeBSD/OPNsense vif-route-qubes scripts.
# Uses RFC 5737 / Qubes-internal addresses and allowed synthetic MAC 02:00:00:00:00:01 only.
set -eu
ROOT=$(cd "$(dirname "$0")/../../../../.." && pwd)
FB_BIN="$ROOT/freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin"
FB_ETC="$ROOT/freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/etc"
FB_GUEST="$ROOT/freebsd-src-snapshot/guest"
FB_VIF="$ROOT/freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/xen/scripts/vif-route-qubes"
OPN_VIF="$ROOT/opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/share/qubes/netvm/vif-route-qubes"

T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT HUP INT TERM
export T
pass=0; fail=0
check() {
    name=$1; shift
    if "$@"; then pass=$((pass + 1)); echo "PASS $name"
    else fail=$((fail + 1)); echo "FAIL $name"; fi
}

# ---- 1. FreeBSD qubes-netvm-setup (T-077, T-078, T-079, T-081, T-082, T-084, T-088, T-089, T-090, T-094, T-099) ----
NV="$T/nv"
mkdir -p "$NV/bin" "$NV/run" "$NV/log" "$NV/rc.conf.d" "$NV/etc" "$NV/x1" "$NV/x2" "$NV/x3"
sed -e "s|P=/opt/qubes/bin|P=$NV/bin|g" \
    -e "s|R=/var/run/qubes|R=$NV/run|g" \
    -e "s|RC=/etc/rc.conf.d/routing|RC=$NV/rc.conf.d/routing|g" \
    -e "s|/var/log/qubes|$NV/log|g" \
    -e "s|/etc/resolv.conf|$NV/etc/resolv.conf|g" \
    -e "s|/usr/sbin/daemon|$NV/bin/daemon|g" \
    -e "s|/var/run/xen /var/lib/xen /var/log/xen|$NV/x1 $NV/x2 $NV/x3|g" \
    "$FB_BIN/qubes-netvm-setup" > "$NV/bin/qubes-netvm-setup"
chmod +x "$NV/bin/qubes-netvm-setup"

cat > "$NV/bin/lockf" <<'SH'
#!/bin/sh
echo "lockf $*" >> "$T/nv.log"
shift 3
exec "$@"
SH
cat > "$NV/bin/timeout" <<'SH'
#!/bin/sh
shift
exec "$@"
SH
cat > "$NV/bin/sleep" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$NV/bin/kldload" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$NV/bin/sysctl" <<'SH'
#!/bin/sh
echo "sysctl $*" >> "$T/nv.log"
SH
cat > "$NV/bin/daemon" <<'SH'
#!/bin/sh
echo "daemon $*" >> "$T/nv.log"
SH
cat > "$NV/bin/qubes-uplink" <<'SH'
#!/bin/sh
echo "qubes-uplink: ${MOCK_UPLINK:-none}"
SH
cat > "$NV/bin/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/qubes-netvm-gateway) echo 10.137.0.1 ;;
/qubes-netvm-gateway6) echo fd09::1 ;;
/qubes-netvm-primary-dns) echo "${MOCK_VDNS1:-10.139.1.1}" ;;
/qubes-netvm-secondary-dns) echo 10.139.1.2 ;;
/qubes-service/qubes-firewall) echo 1 ;;
/qubes-service/qubes-updates-proxy) echo "${MOCK_UPX:-0}" ;;
*) exit 2 ;;
esac
SH
cat > "$NV/bin/qubesdb-write" <<'SH'
#!/bin/sh
printf '%s' "$2" > "$T/nv.ext"
SH
cat > "$NV/bin/route" <<'SH'
#!/bin/sh
[ -n "${MOCK_DEFAULT:-}" ] && printf '   interface: %s\n' "$MOCK_DEFAULT" || exit 1
SH
cat > "$NV/bin/ifconfig" <<'SH'
#!/bin/sh
case "$1" in
-l) echo "${MOCK_CARDS:-lo0 em0 wlan0}" ;;
em0) printf 'em0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n\tinet6 2001:db8::2 --> 2001:db8::1 prefixlen 128\n' ;;
wlan0) printf 'wlan0: flags=8843\n\tinet 192.0.2.20 netmask 0xffffff00\n' ;;
'') printf 'lo1: flags=8849\n\tinet 10.137.0.1 netmask 0xffffffff\n\tinet6 fd09::1 prefixlen 128\n' ;;
*) exit 0 ;;
esac
SH
cat > "$NV/bin/pfctl" <<'SH'
#!/bin/sh
if [ "$1" = -s ]; then echo 'Status: Enabled'; exit 0; fi
exit 0
SH
cat > "$NV/bin/pkill" <<'SH'
#!/bin/sh
echo "pkill $*" >> "$T/nv.log"
case "$*" in *"-U 0"*) exit 0 ;; *) echo "MISSING_U0" >> "$T/nv.log"; exit 99 ;; esac
SH
cat > "$NV/bin/pgrep" <<'SH'
#!/bin/sh
case "$*" in *"-U 0"*) ;; *) echo "MISSING_U0" >> "$T/nv.log"; exit 99 ;; esac
[ "${MOCK_STUCK:-0}" = 1 ] && exit 0
[ "${MOCK_RUNNING:-0}" = 1 ] && exit 0
exit 1
SH
chmod +x "$NV/bin"/*

# Case A: Dual NIC (em0 + wlan0), IPv6-first resolv.conf, malformed vdns1
printf 'nameserver 2001:db8::53\nnameserver 192.0.2.53 # ok\nnameserver 999.1.2.3\n' > "$NV/etc/resolv.conf"
: > "$T/nv.log"
MOCK_DEFAULT=em0 MOCK_CARDS='lo0 em0 wlan0' MOCK_UPLINK=none MOCK_VDNS1='10.139.1.1 pass all' \
    PATH="$NV/bin:/usr/bin:/bin" sh "$NV/bin/qubes-netvm-setup" >/dev/null
PF="$NV/run/pf.conf"
check 'T-077 FreeBSD inbound IPv4/IPv6 <qubes_downstream> blocks precede qubes-firewall/*' \
    awk '/block drop in quick on qubes_vif inet to <qubes_downstream>/{v4=NR} /block drop in quick on qubes_vif inet6 to <qubes_downstream6>/{v6=NR} /anchor "qubes-firewall\/\*"/{f=NR} END{exit !(v4 && v6 && f && v4 < f && v6 < f)}' "$PF"
check 'T-090 FreeBSD UDP {68, 546} drop precedes qubes-firewall/*' \
    awk '/block drop in quick on qubes_vif proto udp to port \{ 68, 546 \}/{u=NR} /anchor "qubes-firewall\/\*"/{f=NR} END{exit !(u && f && u < f)}' "$PF"
check 'T-079 FreeBSD uses dynamic to (self) and blocks loopback/broadcast/multicast/fe80/ff00' \
    sh -c 'grep -q "to (self)" "$1" && ! grep -q " to self" "$1" && grep -q "255.255.255.255/32" "$1" && grep -q "ff00::/8" "$1"' _ "$PF"
check 'T-078 FreeBSD filters IPv6 resolvers out of IPv4 rdr' \
    sh -c 'grep -q "to 10.139.1.2 port 53 -> 192.0.2.53" "$1" && ! grep -q "2001:db8::53" "$1" && ! grep -q "pass all" "$1" || grep -qx "pass all" "$1"' _ "$PF"
check 'T-088 FreeBSD rejects injected vdns1' \
    sh -c '! grep -q "10.139.1.1" "$1"' _ "$PF"
check 'T-081 FreeBSD default-blocks ALL ! qubes_vif inbound and NATs both em0 and wlan0' \
    sh -c 'grep -qx "block drop in on ! qubes_vif" "$1" && grep -q "nat on em0 inet" "$1" && grep -q "nat on wlan0 inet" "$1"' _ "$PF"
check 'T-082 FreeBSD maps none uplink sentinel to empty (zero nat on none)' \
    sh -c '! grep -q "nat on none" "$1"' _ "$PF"
check 'T-099 FreeBSD p2p ifconfig publishes /32 and /128' \
    sh -c 'grep -q "inet 198.51.100.20/32" "$1" && grep -q "inet6 2001:db8::2/128" "$1"' _ "$T/nv.ext"
check 'T-089 FreeBSD netvm-setup always passes -U 0 to pgrep/pkill' \
    sh -c '! grep -q "MISSING_U0" "$1"' _ "$T/nv.log"
check 'T-094 FreeBSD netvm-setup uses lockf -k' \
    grep -q 'lockf -k' "$T/nv.log"

# Case B: T-082 no default route and no physical NIC -> zero nat on none, inbound block still active
: > "$T/nv.log"
MOCK_DEFAULT="" MOCK_CARDS='lo0' MOCK_UPLINK=none \
    PATH="$NV/bin:/usr/bin:/bin" sh "$NV/bin/qubes-netvm-setup" >/dev/null
check 'T-082/T-081 no uplink produces zero nat on none while keeping ! qubes_vif block' \
    sh -c '! grep -q "nat on" "$1" && grep -qx "block drop in on ! qubes_vif" "$1"' _ "$PF"

# Case C: T-084 stop() timeout retains PID file, exits nonzero, and does NOT launch replacement
: > "$T/nv.log"
echo 99999 > "$NV/run/xl-devd.pid"
rc=0
MOCK_STUCK=1 MOCK_DEFAULT=em0 MOCK_CARDS='lo0 em0' \
    PATH="$NV/bin:/usr/bin:/bin" sh "$NV/bin/qubes-netvm-setup" >/dev/null 2>&1 || rc=$?
check 'T-084 stop timeout returns nonzero, retains pidfile, and aborts replacement launch' \
    sh -c 'test "$1" != 0 && test -f "$2" && ! grep -q "daemon.*xl-devd.pid" "$3"' _ "$rc" "$NV/run/xl-devd.pid" "$T/nv.log"
rm -f "$NV/run/xl-devd.pid"

# Case D: T-094 --refresh preserves forwarding (does not set forwarding=0) and SIGHUPs firewall
: > "$T/nv.log"
: > "$NV/run/xl-devd.pid"
: > "$NV/run/qubes-firewall.pid"
: > "$NV/run/qubes-updates-proxy.pid"
MOCK_RUNNING=1 MOCK_UPX=1 MOCK_DEFAULT=em0 MOCK_CARDS='lo0 em0' \
    PATH="$NV/bin:/usr/bin:/bin" sh "$NV/bin/qubes-netvm-setup" --refresh >/dev/null
check 'T-094 --refresh does not disable forwarding and sends SIGHUP to firewall' \
    sh -c '! grep -q "forwarding=0" "$1" && grep -q "pkill -HUP -U 0 -f" "$1"' _ "$T/nv.log"

# ---- 2. FreeBSD qubes-dns-watch (T-094): address-only change, EXPIRE, nameserver * no glob ----
DW="$T/dw"
mkdir -p "$DW/bin" "$DW/run" "$DW/etc" "$DW/work"
cp "$NV/bin/timeout" "$NV/bin/qubesdb-read" "$NV/bin/route" "$NV/bin/sleep" "$DW/bin/"
cat > "$DW/bin/lockf" <<'SH'
#!/bin/sh
echo "lockf $*" >> "$T/dw.log"
shift 3
exec "$@"
SH
cat > "$DW/bin/logger" <<'SH'
#!/bin/sh
echo "logger $*" >> "$T/dw.log"
SH
cat > "$DW/bin/ifconfig" <<'SH'
#!/bin/sh
printf 'em0: flags=8843\n\tinet %s netmask 0xffffff00\n' "${MOCK_IP:-192.0.2.50}"
SH
cat > "$DW/bin/qubes-netvm-setup" <<'SH'
#!/bin/sh
echo "refresh $*" >> "$T/dw.refreshed"
SH
chmod +x "$DW/bin"/*
printf 'nameserver 192.0.2.53\nnameserver *\n' > "$DW/etc/resolv.conf"
printf 'em0|inet 192.0.2.40/24|192.0.2.53\n' > "$DW/run/dns-real"
: > "$DW/work/glob_sentinel"
: > "$T/dw.refreshed"
(cd "$DW/work" && MOCK_DEFAULT=em0 MOCK_IP=192.0.2.50 \
    QUBES_BIN="$DW/bin" QUBES_RUN="$DW/run" QUBES_RESOLV="$DW/etc/resolv.conf" \
    PATH="$DW/bin:/usr/bin:/bin" sh "$FB_BIN/qubes-dns-watch" -- RENEW em0)
check 'T-094 qubes-dns-watch refreshes on address-only lease change with --refresh' \
    grep -qx 'refresh --refresh' "$T/dw.refreshed"
check 'T-094 qubes-dns-watch does not glob nameserver *' \
    sh -c '! grep -q "glob_sentinel" "$1"' _ "$T/dw.log"
: > "$T/dw.refreshed"
MOCK_DEFAULT="" QUBES_BIN="$DW/bin" QUBES_RUN="$DW/run" QUBES_RESOLV="$DW/etc/resolv.conf" \
    PATH="$DW/bin:/usr/bin:/bin" sh "$FB_BIN/qubes-dns-watch" -- EXPIRE em0
check 'T-094 qubes-dns-watch handles EXPIRE reason and triggers refresh' \
    grep -qx 'refresh --refresh' "$T/dw.refreshed"
check 'T-094 dhclient-exit-hooks passes -- before args' \
    grep -q 'qubes-dns-watch -- ' "$FB_ETC/dhclient-exit-hooks.qubes"

# ---- 3. FreeBSD guest/qubes-setup-network (T-083, T-089) ----
SN="$T/sn"
mkdir -p "$SN/bin" "$SN/etc"
cat > "$SN/bin/timeout" <<'SH'
#!/bin/sh
shift
exec "$@"
SH
cat > "$SN/bin/ifconfig" <<'SH'
#!/bin/sh
echo "ifconfig $*" >> "$T/sn.log"
case "$1" in
-l) echo "lo0 em0 xn0" ;;
em0) [ "$2" = ether ] && printf '\tether %s:%s\n' "02:00:00" "00:00:09" ;;
xn0) [ "$2" = ether ] && printf '\tether 02:00:00:00:00:01\n' ;;
esac
SH
cat > "$SN/bin/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/net-config/02:00:00:00:00:01/ip) echo 10.137.0.10 ;;
/net-config/02:00:00:00:00:01/gateway) echo 10.137.0.1 ;;
/qubes-primary-dns) echo 10.139.1.1 ;;
*) exit 2 ;;
esac
SH
cat > "$SN/bin/pkill" <<'SH'
#!/bin/sh
echo "pkill $*" >> "$T/sn.log"
SH
cat > "$SN/bin/route" <<'SH'
#!/bin/sh
echo "route $*" >> "$T/sn.log"
SH
cat > "$SN/bin/arp" <<'SH'
#!/bin/sh
echo "arp $*" >> "$T/sn.log"
SH
chmod +x "$SN/bin"/*
QUBES_BIN="$SN/bin" QUBES_RESOLV="$SN/etc/resolv.conf" PATH="$SN/bin:/usr/bin:/bin" \
    sh "$FB_GUEST/qubes-setup-network" >/dev/null
check 'T-083 qubes-setup-network picks xn0 by MAC over earlier physical em0' \
    sh -c 'grep -q "ifconfig xn0 inet 10.137.0.10" "$1" && ! grep -q "ifconfig em0 inet" "$1"' _ "$T/sn.log"
check 'T-089 qubes-setup-network pkill uses -U 0 anchored pattern' \
    grep -q 'pkill -U 0 -f \^dhclient: xn0' "$T/sn.log"
check 'M4/T-083 FreeBSD qubes-setup-network writes single primary DNS' \
    sh -c 'test -f "$1" && test "$(cat "$1")" = "nameserver 10.139.1.1"' _ "$SN/etc/resolv.conf"
cat > "$SN/bin/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/net-config/02:00:00:00:00:01/ip) echo 10.137.0.10 ;;
/net-config/02:00:00:00:00:01/gateway) echo 10.137.0.1 ;;
/qubes-secondary-dns) echo 10.139.1.2 ;;
*) exit 2 ;;
esac
SH
chmod +x "$SN/bin/qubesdb-read"
rm -f "$SN/etc/resolv.conf"
QUBES_BIN="$SN/bin" QUBES_RESOLV="$SN/etc/resolv.conf" PATH="$SN/bin:/usr/bin:/bin" \
    sh "$FB_GUEST/qubes-setup-network" >/dev/null
check 'M4/T-083 FreeBSD qubes-setup-network writes single secondary DNS without gateway fallback' \
    sh -c 'test -f "$1" && test "$(cat "$1")" = "nameserver 10.139.1.2"' _ "$SN/etc/resolv.conf"
cat > "$SN/bin/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/net-config/02:00:00:00:00:01/ip) echo 10.137.0.10 ;;
/net-config/02:00:00:00:00:01/gateway) echo 10.137.0.1 ;;
*) exit 2 ;;
esac
SH
chmod +x "$SN/bin/qubesdb-read"
rm -f "$SN/etc/resolv.conf"
QUBES_BIN="$SN/bin" QUBES_RESOLV="$SN/etc/resolv.conf" PATH="$SN/bin:/usr/bin:/bin" \
    sh "$FB_GUEST/qubes-setup-network" >/dev/null
check 'M4/T-083 FreeBSD qubes-setup-network falls back to gateway when both DNS keys absent' \
    sh -c 'test -f "$1" && test "$(cat "$1")" = "nameserver 10.137.0.1"' _ "$SN/etc/resolv.conf"

for pair in "qubes-netvm-setup:$FB_BIN/qubes-netvm-setup" "guest/qubes-setup-network:$FB_GUEST/qubes-setup-network" "freebsd/vif-route-qubes:$FB_VIF" "opnsense/vif-route-qubes:$OPN_VIF"; do
    lbl=${pair%%:*}
    scr=${pair#*:}
    vfn=$(sed -n '/^valid_ip6() {/,/^}/p' "$scr")
    bad_ok=1
    for bad in ':::' '1:2' '1::2::3' '12345::1'; do
        if sh -c "$vfn; valid_ip6 \"\$1\"" _ "$bad"; then bad_ok=0; fi
    done
    good_ok=1
    for good in 'fd09::1' '2001:db8:0:0:0:0:0:1'; do
        if ! sh -c "$vfn; valid_ip6 \"\$1\"" _ "$good"; then good_ok=0; fi
    done
    check "N2/T-088 $lbl valid_ip6 rejects malformed and accepts valid IPv6" \
        sh -c 'test "$1" = 1 && test "$2" = 1' _ "$bad_ok" "$good_ok"
done

# ---- 4. FreeBSD qubes-uplink + qubes-wifi-mac + qubes-ipv6-privacy (T-092, T-099) ----
UP="$T/up"
mkdir -p "$UP/bin" "$UP/conf"
sed -e "s|P=/opt/qubes/bin|P=$UP/bin|g" \
    -e "s|C=/rw/config/qubes-uplink|C=$UP/conf|g" \
    -e "s|/var/run/qubes-wlan0-scan|$UP/scan|g" \
    "$FB_BIN/qubes-uplink" > "$UP/bin/qubes-uplink"
chmod +x "$UP/bin/qubes-uplink"
cat > "$UP/bin/timeout" <<'SH'
#!/bin/sh
shift; exec "$@"
SH
cat > "$UP/bin/logger" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$UP/bin/pgrep" <<'SH'
#!/bin/sh
exit 1
SH
cat > "$UP/bin/dhclient" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$UP/bin/rtsol" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$UP/bin/wpa_supplicant" <<'SH'
#!/bin/sh
echo "wpa_supplicant $*" >> "$T/up.log"
SH
cat > "$UP/bin/qubes-wifi-mac" <<'SH'
#!/bin/sh
cat >/dev/null
echo "qubes-wifi-mac $*" >> "$T/up.log"
[ "${FAIL_WMAC:-0}" = 1 ] && exit 1
echo "QUBES-WIFI-MAC wlan0 join lladdr=02:00:00:00:00:01"
SH
cat > "$UP/bin/qubes-ipv6-privacy" <<'SH'
#!/bin/sh
echo "ok"
SH
cat > "$UP/bin/sysctl" <<'SH'
#!/bin/sh
echo "${MOCK_WLAN:-iwm0}"
SH
cat > "$UP/bin/ifconfig" <<'SH'
#!/bin/sh
echo "ifconfig $*" >> "$T/up.log"
[ "$1" = -l ] && { echo "${MOCK_CARDS:-lo0 igc0}"; exit 0; }
[ "$#" = 1 ] && echo "status: active"
exit 0
SH
cat > "$UP/bin/qubesdb-read" <<'SH'
#!/bin/sh
exit "${MOCK_QDB_RC:-2}"
SH
chmod +x "$UP/bin"/*
printf 'network={\n  ssid="TestNet"\n  psk="secret"\n}\n' > "$UP/conf/wpa_supplicant.conf"

# MAC must run before any wlan0 up or wpa_supplicant, and igc0 is recognized
: > "$T/up.log"
out=$(PATH="$UP/bin:/usr/bin:/bin" sh "$UP/bin/qubes-uplink" 2>/dev/null)
check 'T-099 FreeBSD qubes-uplink recognizes igc0' test "$out" = "qubes-uplink: igc0"
check 'T-092 FreeBSD qubes-uplink runs qubes-wifi-mac before wpa_supplicant and never up before MAC' \
    awk '/ifconfig wlan0 up/{u=NR} /qubes-wifi-mac join wlan0/{m=NR} /wpa_supplicant/{w=NR} END{exit !(m && w && m < w && (!u || u > m))}' "$T/up.log"

# Failed MAC aborts wpa_supplicant
: > "$T/up.log"
FAIL_WMAC=1 MOCK_CARDS='lo0' PATH="$UP/bin:/usr/bin:/bin" sh "$UP/bin/qubes-uplink" >/dev/null 2>&1
check 'T-092 FreeBSD qubes-uplink aborts wpa_supplicant when qubes-wifi-mac fails' \
    sh -c '! grep -q "wpa_supplicant" "$1"' _ "$T/up.log"

# Non-2 qubesdb-read exit does not act as sys-net
: > "$T/up.log"
MOCK_QDB_RC=124 PATH="$UP/bin:/usr/bin:/bin" sh "$UP/bin/qubes-uplink" >/dev/null 2>&1
check 'T-099 FreeBSD qubes-uplink refuses sys-net role on qubesdb timeout (rc=124)' \
    sh -c '! grep -q "ifconfig " "$1"' _ "$T/up.log"

# FreeBSD qubes-wifi-mac stable across kern.boottime step (uses /var/run boot-seed)
WM="$T/fbwm"
mkdir -p "$WM/bin" "$WM/conf"
cat > "$WM/bin/sysctl" <<'SH'
#!/bin/sh
case "$2" in
net.wlan.0.%parent) echo iwm0 ;;
kern.boottime) echo "{ sec = ${MOCK_BOOT:-1000}, usec = 0 }" ;;
esac
SH
cat > "$WM/bin/ifconfig" <<'SH'
#!/bin/sh
if [ "$2" = create ]; then printf '%s\n' "$6" > "$T/fbwm.mac"; exit 0; fi
if [ "$#" = 1 ]; then printf 'wlan0: flags=8802\n\tether %s\n' "$(cat "$T/fbwm.mac" 2>/dev/null || echo 02:00:00:00:00:01)"; fi
SH
cat > "$WM/bin/sha256" <<'SH'
#!/bin/sh
sha256sum | awk '{print $1}'
SH
cat > "$WM/bin/sleep" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$WM/bin"/*
m1=$(printf 'NetA\n' | MOCK_BOOT=1000 QUBES_UPLINK_CONF="$WM/conf" QUBES_BOOT_SEED="$WM/seed" PATH="$WM/bin:/usr/bin:/bin" sh "$FB_BIN/qubes-wifi-mac" join wlan0)
m2=$(printf 'NetA\n' | MOCK_BOOT=9999 QUBES_UPLINK_CONF="$WM/conf" QUBES_BOOT_SEED="$WM/seed" PATH="$WM/bin:/usr/bin:/bin" sh "$FB_BIN/qubes-wifi-mac" join wlan0)
check 'T-092 FreeBSD qubes-wifi-mac produces same MAC across kern.boottime step' test "$m1" = "$m2"

# ---- 5. vif-route-qubes (T-088 & T-098) tested against BOTH FreeBSD and OPNsense copies ----
for pair in "freebsd:$FB_VIF" "opnsense:$OPN_VIF"; do
    os=${pair%%:*}
    export os
    orig_script=${pair#*:}
    VF="$T/vf-$os"
    mkdir -p "$VF/bin" "$VF/state"
    script="$VF/vif-route-qubes"
    sed "s|PATH=/usr/local/bin:/usr/local/sbin:/bin:/usr/bin:/sbin:/usr/sbin:/opt/qubes/bin|PATH=$VF/bin:/usr/bin:/bin|" "$orig_script" > "$script"
    chmod +x "$script"
    cat > "$VF/bin/timeout" <<'SH'
#!/bin/sh
shift; exec "$@"
SH
    cat > "$VF/bin/logger" <<'SH'
#!/bin/sh
exit 0
SH
    cat > "$VF/bin/sysctl" <<'SH'
#!/bin/sh
echo 1
SH
    cat > "$VF/bin/ifconfig" <<'SH'
#!/bin/sh
echo "ifconfig $*" >> "$T/vf-$os.log"
SH
    cat > "$VF/bin/route" <<'SH'
#!/bin/sh
echo "route $*" >> "$T/vf-$os.log"
SH
    cat > "$VF/bin/arp" <<'SH'
#!/bin/sh
echo "arp $*" >> "$T/vf-$os.log"
SH
    cat > "$VF/bin/ndp" <<'SH'
#!/bin/sh
echo "ndp $*" >> "$T/vf-$os.log"
SH
    cat > "$VF/bin/pfctl" <<'SH'
#!/bin/sh
echo "pfctl $*" >> "$T/vf-$os.log"
if [ "$4" = -f ]; then cat >/dev/null; [ "${FAIL_ANCHOR:-0}" = 1 ] && exit 1; fi
exit 0
SH
    cat > "$VF/bin/xenstore-read" <<'SH'
#!/bin/sh
case "$1" in
*/ip) [ -n "${XS_IP:-}" ] && echo "$XS_IP" || exit 1 ;;
*/mac) [ -n "${XS_MAC:-}" ] && echo "$XS_MAC" || exit 1 ;;
*) exit 1 ;;
esac
SH
    cat > "$VF/bin/xenstore-write" <<'SH'
#!/bin/sh
echo "xs $*" >> "$T/vf-$os.xs"
SH
    cat > "$VF/bin/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/qubes-netvm-gateway) echo 10.137.0.1 ;;
/qubes-netvm-gateway6) [ -n "${QDB_GW6:-}" ] && echo "$QDB_GW6" || exit 2 ;;
*) exit 2 ;;
esac
SH
    chmod +x "$VF/bin"/*

    # Reject CIDR bypass ip=10.137.0.5/0 and bad iface_dev
    rc=0
    : > "$T/vf-$os.xs"
    iface_dev="xnb1.0" XS_IP="10.137.0.5/0" XS_MAC="02:00:00:00:00:01" QUBES_VIF_STATE="$VF/state" \
        PATH="$VF/bin:/usr/bin:/bin" sh "$script" backend/vif/1/0 add >/dev/null 2>&1 || rc=$?
    check "T-088 $os vif-route-qubes rejects CIDR mask 10.137.0.5/0" \
        sh -c 'test "$1" != 0 && grep -q "hotplug-status error" "$2"' _ "$rc" "$T/vf-$os.xs"

    # Partial-add rollback when pfctl anchor fails
    rc=0
    : > "$T/vf-$os.log"
    FAIL_ANCHOR=1 iface_dev="xnb1.0" XS_IP="10.137.0.10 fd09::10" XS_MAC="02:00:00:00:00:01" QDB_GW6="fd09::1" \
        QUBES_VIF_STATE="$VF/state" PATH="$VF/bin:/usr/bin:/bin" sh "$script" backend/vif/1/0 add >/dev/null 2>&1 || rc=$?
    check "T-098 $os vif-route-qubes rolls back downstream tables on partial add failure" \
        sh -c 'test "$1" != 0 && grep -q "qubes_downstream -T delete 10.137.0.10" "$2" && grep -q "qubes_downstream6 -T delete fd09::10" "$2"' _ "$rc" "$T/vf-$os.log"

    # Full add then remove AFTER XenStore ip AND gateway6 disappear!
    : > "$T/vf-$os.log"
    iface_dev="xnb2.0" XS_IP="10.137.0.20 fd09::20" XS_MAC="02:00:00:00:00:01" QDB_GW6="fd09::1" \
        QUBES_VIF_STATE="$VF/state" PATH="$VF/bin:/usr/bin:/bin" sh "$script" backend/vif/2/0 add
    : > "$T/vf-$os.log"
    iface_dev="xnb2.0" XS_IP="" QDB_GW6="" \
        QUBES_VIF_STATE="$VF/state" PATH="$VF/bin:/usr/bin:/bin" sh "$script" backend/vif/2/0 remove
    check "T-098 $os vif-route-qubes remove cleans IPv4+IPv6 tables and kills PF states even after XenStore/gw6 gone" \
        sh -c 'grep -q "qubes_downstream -T delete 10.137.0.20" "$1" && grep -q "qubes_downstream6 -T delete fd09::20" "$1" && grep -q "pfctl -q -k 10.137.0.20" "$1" && grep -q "pfctl -q -k fd09::20" "$1" && test ! -e "$2"' \
        _ "$T/vf-$os.log" "$VF/state/xnb2.0"
done

echo "TEST-FREEBSD-NETVM-WIFI: $pass pass, $fail fail"
[ "$fail" = 0 ]
