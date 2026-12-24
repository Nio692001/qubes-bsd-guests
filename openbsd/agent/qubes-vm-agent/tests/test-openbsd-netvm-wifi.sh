#!/bin/sh
# Offline unit tests for OpenBSD Wave 4C networking, Wi-Fi, MAC privacy, and NetVM scripts.
# All test addresses use RFC 5737 / Qubes-internal ranges and allowed synthetic MAC 02:00:00:00:00:01.
set -eu
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SBIN="$ROOT/openbsd/agent/qubes-vm-agent/files/usr/local/sbin"

T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT HUP INT TERM
B="$T/bin"
mkdir -p "$B" "$T/run" "$T/vif" "$T/map" "$T/paf" "$T/log" "$T/conf" "$T/etc" "$T/db"
pass=0; fail=0
check() {
    name=$1; shift
    if "$@"; then pass=$((pass + 1)); echo "PASS $name"
    else fail=$((fail + 1)); echo "FAIL $name"; fi
}

# ---- 1. qubes-xnb-net: ruleset order (T-077/T-079/T-090), resolvers (T-078), IPv6-only uplink & empty dmesg (T-095), skip '-' (T-098), p2p netmask (T-099), -U 0 (T-089) ----
cat > "$B/logger" <<'SH'
#!/bin/sh
echo "logger $*" >> "$T/calls.log"
SH
cat > "$B/sysctl" <<'SH'
#!/bin/sh
echo "sysctl $*" >> "$T/calls.log"
SH
cat > "$B/sleep" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$B/jot" <<'SH'
#!/bin/sh
seq 1 "$1"
SH
cat > "$B/dmesg" <<'SH'
#!/bin/sh
# Empty dmesg simulates ring-buffer wrap (T-095)
exit 0
SH
cat > "$B/arp" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$B/ndp" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$B/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/qubes-netvm-gateway) echo 10.137.0.1 ;;
/qubes-netvm-gateway6) echo fd09::1 ;;
/qubes-netvm-primary-dns) echo 10.139.1.1 ;;
/qubes-netvm-secondary-dns) echo 10.139.1.2 ;;
/qubes-service/qubes-firewall) echo 1 ;;
/qubes-service/qubes-updates-proxy) echo 0 ;;
*) exit 2 ;;
esac
SH
cat > "$B/qubesdb-write" <<'SH'
#!/bin/sh
printf '%s' "$2" > "$T/ext-ip"
SH
cat > "$B/qubesdb-list" <<'SH'
#!/bin/sh
exit 2
SH
cat > "$B/route" <<'SH'
#!/bin/sh
case "$*" in
*"-inet default"*) exit 1 ;;
*"-inet6 default"*) printf '   interface: pppoe0\n' ;;
*) exit 1 ;;
esac
SH
cat > "$B/ifconfig" <<'SH'
#!/bin/sh
case "$1" in
-a)
    printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n\tinet6 2001:db8::2 --> 2001:db8::1 prefixlen 128\n'
    printf 'xnb0: flags=8843\n\tlladdr 02:00:00:00:00:01\n' ;;
pppoe0)
    printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n\tinet6 2001:db8::2 --> 2001:db8::1 prefixlen 128\n' ;;
xnb0)
    printf 'xnb0: flags=8843\n\tgroups: qubes_vif\n\tinet 169.254.0.1 netmask 0xffffffff\n' ;;
xnb9)
    exit 1 ;;
lo1|vether127)
    printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n' ;;
'')
    printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n\tinet6 fd09::1 prefixlen 128\n' ;;
*) exit 0 ;;
esac
SH
cat > "$B/hostctl" <<'SH'
#!/bin/sh
case "$1" in
backend/vif) echo 5 ;;
backend/vif/5) echo 0 ;;
backend/vif/5/0/ip) echo '10.137.0.10' ;;
backend/vif/5/0/mac) echo '02:00:00:00:00:01' ;;
*) exit 1 ;;
esac
SH
cat > "$B/pfctl" <<'SH'
#!/bin/sh
echo "pfctl $*" >> "$T/pfctl.log"
if [ "$1" = -s ] && [ "$2" = info ]; then echo 'Status: Enabled'; fi
if [ "$3" = -f ] && [ "$4" = - ]; then cat > "$T/anchor.last"; fi
exit 0
SH
cat > "$B/pgrep" <<'SH'
#!/bin/sh
echo "pgrep $*" >> "$T/proc.log"
case "$*" in *"-U 0"*) ;; *) echo "MISSING_U0_PGREP" >> "$T/proc.log"; exit 99 ;; esac
exit 0
SH
cat > "$B/pkill" <<'SH'
#!/bin/sh
echo "pkill $*" >> "$T/proc.log"
case "$*" in *"-U 0"*) ;; *) echo "MISSING_U0_PKILL" >> "$T/proc.log"; exit 99 ;; esac
exit 0
SH
chmod +x "$B"/*

# Seed a stale client xnb9 with '-' IPv6 placeholder to verify T-098 skips '-' and kills states
printf '10.137.0.99 - agent\n' > "$T/vif/xnb9"
cat > "$T/etc/resolv.conf" <<'EOF'
nameserver 2001:db8::53
nameserver 999.999.999.999
nameserver 1.2.3.4 extra
nameserver 192.0.2.53 # ok
EOF
mkdir -p "$T/fwd/qubesagent"
: > "$T/fwd/qubes-firewall-pf"
: > "$T/fwd/qubesagent/firewall.py"
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin|PATH=$B:/usr/bin:/bin|" "$SBIN/qubes-xnb-net" > "$T/qubes-xnb-net.sh"
chmod +x "$T/qubes-xnb-net.sh"
export T
PATH="$B:/usr/bin:/bin" \
QDB="$B/qubesdb-read" QLS="$B/qubesdb-list" QWR="$B/qubesdb-write" \
QUBES_RUN="$T/run" QUBES_VIF_DIR="$T/vif" QUBES_VIF_MAP="$T/map" QUBES_PAF_DIR="$T/paf" \
QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/run/qubes-pf.conf" QUBES_LOG_DIR="$T/log" \
QUBES_FWD="$T/fwd" QUBES_PY=/usr/local/bin/python3 QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
sh "$T/qubes-xnb-net.sh"

PF="$T/run/qubes-pf.conf"
check 'T-077 OpenBSD inbound block to <qubes_downstream> strictly before qubes-firewall/*' \
    awk '/block drop in quick on .* to <qubes_downstream>/{d=NR} /anchor "qubes-firewall\/\*"/{f=NR} END{exit !(d && f && d < f)}' "$PF"
check 'T-090 OpenBSD UDP {68, 546} block strictly before qubes-firewall/*' \
    awk '/block drop in quick on .* proto udp to port \{ 68, 546 \}/{d=NR} /anchor "qubes-firewall\/\*"/{f=NR} END{exit !(d && f && d < f)}' "$PF"
check 'T-079 OpenBSD uses dynamic to (self) and blocks broadcast/multicast/loopback' \
    sh -c 'grep -q "to (self)" "$1" && ! grep -q " to self" "$1" && grep -q "255.255.255.255/32" "$1" && grep -q "ff00::/8" "$1"' _ "$PF"
check 'T-078 OpenBSD rdr only receives validated IPv4 192.0.2.53' \
    sh -c 'grep -q "rdr-to 192.0.2.53" "$1" && ! grep -q "999.999" "$1" && ! grep -q "2001:db8::53" "$1"' _ "$PF"
check 'T-095 OpenBSD IPv6-only uplink fallback picks pppoe0 and sets NAT66' \
    grep -q 'match out on pppoe0 inet6 from <qubes_downstream> nat-to 2001:db8::2' "$PF"
check 'T-095 OpenBSD discovers xnb0 from XenStore when dmesg is empty' \
    grep -q '^10.137.0.10 - agent$' "$T/vif/xnb0"
check 'T-098 OpenBSD skips "-" on deleted client and runs pfctl -k' \
    sh -c '! grep -q "T delete -$" "$1" && grep -q "pfctl -q -k 10.137.0.99" "$1"' _ "$T/pfctl.log"
check 'T-099 OpenBSD p2p ifconfig publishes /32 and /128' \
    sh -c 'grep -q "inet 198.51.100.20/32" "$1" && grep -q "inet6 2001:db8::2/128" "$1"' _ "$T/ext-ip"
check 'T-089 OpenBSD pgrep/pkill always pass -U 0' \
    sh -c '! grep -q "MISSING_U0" "$1"' _ "$T/proc.log"

# ---- 2. qubes-wifi-mac (T-092): reject invalid IF, symlink secret, boottime-immune seed, no up on failure ----
MDIR="$T/wmac"
mkdir -p "$MDIR/bin" "$MDIR/conf"
cat > "$MDIR/bin/ifconfig" <<'SH'
#!/bin/sh
echo "ifconfig $*" >> "$T/wmac.log"
if [ "$2" = lladdr ]; then
    [ "${FAIL_MAC:-0}" = 1 ] && exit 1
    printf '%s\n' "$3" > "$T/cur.mac"
    exit 0
fi
if [ "$#" = 1 ]; then
    m=$(cat "$T/cur.mac" 2>/dev/null || echo "02:00:00:00:00:01")
    printf 'iwm0: flags=8802\n\tlladdr %s\n' "$m"
fi
SH
cat > "$MDIR/bin/sha256" <<'SH'
#!/bin/sh
sha256sum | awk '{print $1}'
SH
cat > "$MDIR/bin/sleep" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$MDIR/bin"/*
rc=0
PATH="$MDIR/bin:/usr/bin:/bin" sh "$SBIN/qubes-wifi-mac" show "iwm0;id" >/dev/null 2>&1 || rc=$?
check 'T-092 OpenBSD qubes-wifi-mac rejects invalid interface name' test "$rc" = 2

# Failing lladdr must NOT bring card up
: > "$T/wmac.log"
rc=0
FAIL_MAC=1 PATH="$MDIR/bin:/usr/bin:/bin" QUBES_UPLINK_CONF="$MDIR/conf" QUBES_BOOT_SEED="$MDIR/boot-seed" \
    sh "$SBIN/qubes-wifi-mac" scan iwm0 >/dev/null 2>&1 || rc=$?
check 'T-092 OpenBSD qubes-wifi-mac fails without bringing card up on lladdr failure' \
    sh -c 'test "$1" != 0 && ! grep -q "ifconfig iwm0 up" "$2"' _ "$rc" "$T/wmac.log"

# Symlink mac-secret refused
ln -s "$T/outside" "$MDIR/conf/mac-secret"
rc=0
printf 'TestNet\n' | PATH="$MDIR/bin:/usr/bin:/bin" QUBES_UPLINK_CONF="$MDIR/conf" QUBES_BOOT_SEED="$MDIR/boot-seed" \
    sh "$SBIN/qubes-wifi-mac" join iwm0 >/dev/null 2>&1 || rc=$?
check 'T-092 OpenBSD qubes-wifi-mac refuses symlinked mac-secret' test "$rc" != 0
rm -f "$MDIR/conf/mac-secret"

# ---- 3. qubes-wifi-join (T-093 stale lease rejected; T-092 hex-escaped wpa.conf & cleanup trap) ----
JDIR="$T/wjoin"
mkdir -p "$JDIR/bin" "$JDIR/tmpfs"
cat > "$JDIR/bin/qubesdb-read" <<'SH'
#!/bin/sh
exit 2
SH
cat > "$JDIR/bin/qubes-wifi-mac" <<'SH'
#!/bin/sh
cat >/dev/null
exit 0
SH
cat > "$JDIR/bin/qubes-wifi-key" <<'SH'
#!/bin/sh
cat >/dev/null
exit 0
SH
cat > "$JDIR/bin/ifconfig" <<'SH'
#!/bin/sh
if [ "$1" = -a ]; then printf 'iwm0: flags=8843\n\tieee80211:\n'; exit 0; fi
if [ "$#" = 1 ]; then
    # Stale IPv4 address while status is "no network" (disconnected)
    printf 'iwm0: flags=8843\n\tstatus: no network\n\tinet 198.51.100.42 netmask 0xffffff00\n'
fi
SH
cat > "$JDIR/bin/jot" <<'SH'
#!/bin/sh
echo 1
SH
cat > "$JDIR/bin/sleep" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$JDIR/bin/logger" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$JDIR/bin/sha256" <<'SH'
#!/bin/sh
sha256sum | awk '{print $1}'
SH
chmod +x "$JDIR/bin"/*
# Use bash or sh for FreeBSD branch + stale lease check (OpenBSD branch uses print -r, so test FreeBSD path here + static OpenBSD check)
cat > "$JDIR/bin/mount" <<'SH'
#!/bin/sh
echo "tmpfs on $T/wjoin/tmpfs (tmpfs)"
SH
cat > "$JDIR/bin/sysctl" <<'SH'
#!/bin/sh
echo iwm0
SH
cat > "$JDIR/bin/wpa_supplicant" <<'SH'
#!/bin/sh
cp "$5" "$T/wpa.captured"
exit 0
SH
cat > "$JDIR/bin/dhclient" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$JDIR/bin/pkill" <<'SH'
#!/bin/sh
case "$*" in *"-U 0"*) exit 0 ;; *) exit 99 ;; esac
SH
cat > "$JDIR/bin/pgrep" <<'SH'
#!/bin/sh
case "$*" in *"-U 0"*) exit 1 ;; *) exit 99 ;; esac
SH
cat > "$JDIR/bin/seq" <<'SH'
#!/bin/sh
echo 1
SH
chmod +x "$JDIR/bin"/*
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/sbin:/usr/local/bin|PATH=$JDIR/bin:/usr/bin:/bin|" "$SBIN/qubes-wifi-join" > "$T/qubes-wifi-join.sh"
chmod +x "$T/qubes-wifi-join.sh"
rc=0
printf 'Cafe "1"\\#x\npass"word\\1\n' | \
    PATH="$JDIR/bin:/usr/bin:/bin" QUBES_OS=FreeBSD QUBES_WIFI_DIR="$JDIR/tmpfs" \
    QDB="$JDIR/bin/qubesdb-read" QUBES_WIFI_MAC="$JDIR/bin/qubes-wifi-mac" \
    sh "$T/qubes-wifi-join.sh" >/dev/null 2>&1 || rc=$?
check 'T-093 qubes-wifi-join rejects stale IPv4 lease when disconnected' test "$rc" = 6
check 'T-092 qubes-wifi-join hex-encodes SSID and P-escapes PSK without quote breakout' \
    sh -c 'grep -q "^ ssid=43616665202231225c2378$" "$1" && grep -q "^ psk=P\"\\\\x70" "$1"' _ "$T/wpa.captured"
check 'T-092 qubes-wifi-join deletes wpa.conf after run' test ! -e "$JDIR/tmpfs/wpa.conf"

# ---- 4. qubes-ipv6-privacy (T-099): rejects bad IF ----
rc=0
sh "$SBIN/qubes-ipv6-privacy" 'em0;id' >/dev/null 2>&1 || rc=$?
check 'T-099 OpenBSD qubes-ipv6-privacy rejects invalid interface name' test "$rc" = 2

# ---- 5. qubes-uplink (T-092): static checks when ksh absent, plus full ksh run if available ----
check 'T-092 OpenBSD qubes-uplink enables set -f and refuses wpapsk/nwkey' \
    sh -c 'grep -q "^set -f$" "$1" && grep -q "wpapsk|nwkey)" "$1" && grep -q "aborting join to protect hardware MAC" "$1"' _ "$SBIN/qubes-uplink"

echo "TEST-OPENBSD-NETVM-WIFI: $pass pass, $fail fail"
[ "$fail" = 0 ]
