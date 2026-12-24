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
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin|PATH=$B:/usr/bin:/bin|" "$SBIN/qubes-xnb-net" > "$T/qubes-xnb-net.sh"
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

# ---- 1b. M6: versioned Python fallback under set -f without QUBES_PY ----
PYBIN="$T/pybin"
NOPYBIN="$T/nopybin"
mkdir -p "$PYBIN" "$NOPYBIN" "$T/run-m6" "$T/vif-m6" "$T/map-m6" "$T/paf-m6" "$T/log-m6"
for _cmd in sh awk sed grep ls sort tr cat rm mkdir mv chmod cut head tail cksum env dirname basename seq; do
    _path=$(command -v "$_cmd" 2>/dev/null || true)
    [ -n "$_path" ] && ln -sf "$_path" "$NOPYBIN/$_cmd"
done
printf '#!/bin/sh\nexit 0\n' > "$PYBIN/python3.12"
printf '#!/bin/sh\nexit 0\n' > "$PYBIN/python3.12-config"
chmod +x "$PYBIN/python3.12" "$PYBIN/python3.12-config"
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin|PATH=$B:$NOPYBIN|" "$SBIN/qubes-xnb-net" > "$T/qubes-xnb-net-m6.sh"
chmod +x "$T/qubes-xnb-net-m6.sh"
: > "$T/proc.log"
env -u QUBES_PY PATH="$B:$NOPYBIN" \
    QDB="$B/qubesdb-read" QLS="$B/qubesdb-list" QWR="$B/qubesdb-write" \
    QUBES_RUN="$T/run-m6" QUBES_VIF_DIR="$T/vif-m6" QUBES_VIF_MAP="$T/map-m6" QUBES_PAF_DIR="$T/paf-m6" \
    QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/run-m6/qubes-pf.conf" QUBES_LOG_DIR="$T/log-m6" \
    QUBES_FWD="$T/fwd" QUBES_PY_DIR="$PYBIN" QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
    sh "$T/qubes-xnb-net-m6.sh"
re_esc() { printf '%s\n' "$1" | sed 's/[][\.^$*+?(){}|]/\\&/g'; }
check 'M6/T-095 OpenBSD finds versioned python3.12 without QUBES_PY under set -f' \
    sh -c 'grep -q "anchor \"qubes-firewall/\*\"" "$1" && grep -Fq "pgrep -U 0 -f ^$2/python3\.12 " "$3"' _ "$T/run-m6/qubes-pf.conf" "$(re_esc "$PYBIN")" "$T/proc.log"

# ---- 1b2. p5e regression: prefer QUBES_PY_DIR over earlier PATH python3 wrapper, filter dirs/non-exec, sort python3.N numerically, escape regex metachars ----
PYWRAP="$T/pywrap"
PYPREF="$T/pypref"
PYNUM="$T/pynum"
PYEMPTY="$T/pyempty"
WRAPB="$T/wrapbin"
mkdir -p "$PYWRAP" "$PYPREF" "$PYNUM" "$PYNUM/python3" "$PYNUM/python3.99" "$PYEMPTY" "$WRAPB" \
    "$T/run-p5e-a" "$T/vif-p5e-a" "$T/map-p5e-a" "$T/paf-p5e-a" "$T/log-p5e-a" \
    "$T/run-p5e-b" "$T/vif-p5e-b" "$T/map-p5e-b" "$T/paf-p5e-b" "$T/log-p5e-b" \
    "$T/run-p5e-c" "$T/vif-p5e-c" "$T/map-p5e-c" "$T/paf-p5e-c" "$T/log-p5e-c"
cp "$B"/* "$WRAPB/"
cat > "$WRAPB/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/qubes-netvm-gateway) echo 10.137.0.1 ;;
/qubes-netvm-gateway6) echo fd09::1 ;;
/qubes-netvm-primary-dns) echo 10.139.1.1 ;;
/qubes-netvm-secondary-dns) echo 10.139.1.2 ;;
/qubes-service/qubes-firewall) echo 1 ;;
/qubes-service/qubes-updates-proxy) echo 1 ;;
*) exit 2 ;;
esac
SH
chmod +x "$WRAPB/qubesdb-read"
printf '#!/bin/sh\nexit 0\n' > "$PYWRAP/python3"
printf '#!/bin/sh\nexit 0\n' > "$PYPREF/python3"
printf '#!/bin/sh\nexit 0\n' > "$PYNUM/python3.9"
printf '#!/bin/sh\nexit 0\n' > "$PYNUM/python3.14"
printf '#!/bin/sh\nexit 0\n' > "$PYNUM/python3.20"
printf '#!/bin/sh\nexit 0\n' > "$T/fake-upx"
chmod +x "$PYWRAP/python3" "$PYPREF/python3" "$PYNUM/python3.9" "$PYNUM/python3.14" "$T/fake-upx"
chmod -x "$PYNUM/python3.20"
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin|PATH=$PYWRAP:$WRAPB:$NOPYBIN|" "$SBIN/qubes-xnb-net" > "$T/qubes-xnb-net-p5e.sh"
chmod +x "$T/qubes-xnb-net-p5e.sh"

# Test A: QUBES_PY_DIR/python3 beats earlier PATH wrapper for FW_PAT and UPX_PAT
: > "$T/proc.log"
env -u QUBES_PY PATH="$PYWRAP:$WRAPB:$NOPYBIN" \
    QDB="$WRAPB/qubesdb-read" QLS="$WRAPB/qubesdb-list" QWR="$WRAPB/qubesdb-write" \
    QUBES_RUN="$T/run-p5e-a" QUBES_VIF_DIR="$T/vif-p5e-a" QUBES_VIF_MAP="$T/map-p5e-a" QUBES_PAF_DIR="$T/paf-p5e-a" \
    QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/run-p5e-a/qubes-pf.conf" QUBES_LOG_DIR="$T/log-p5e-a" \
    QUBES_FWD="$T/fwd" QUBES_UPX="$T/fake-upx" QUBES_PY_DIR="$PYPREF" QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
    sh "$T/qubes-xnb-net-p5e.sh"
fw_pat_a=$(sed -n 's/^pgrep -U 0 -f //p' "$T/proc.log" | grep 'qubes-firewall-pf' | head -n 1)
upx_pat_a=$(sed -n 's/^pgrep -U 0 -f //p' "$T/proc.log" | grep 'fake-upx' | head -n 1)
check 'p5e Test A prefers QUBES_PY_DIR/python3 over earlier PATH wrapper for FW_PAT and UPX_PAT' \
    sh -c '
        printf "%s\n" "$1" | grep -Fq "^$4/python3 $5/qubes-firewall-pf(" &&
        printf "%s\n" "$2" | grep -Fq "^$4/python3 $6(" &&
        printf "%s\n" "$3/python3 $7/qubes-firewall-pf (python3.14)" | grep -Eq "$1" &&
        ! printf "%s\n" "$8/python3 $7/qubes-firewall-pf (python3.14)" | grep -Eq "$1" &&
        printf "%s\n" "$3/python3 $9 (python3.14)" | grep -Eq "$2" &&
        ! printf "%s\n" "$8/python3 $9 (python3.14)" | grep -Eq "$2"
    ' _ "$fw_pat_a" "$upx_pat_a" "$PYPREF" "$(re_esc "$PYPREF")" "$(re_esc "$T/fwd")" "$(re_esc "$T/fake-upx")" "$T/fwd" "$PYWRAP" "$T/fake-upx"

# Test B: ignores dir python3 and dir python3.99, skips non-exec python3.20, beats earlier PATH wrapper, picks python3.14 over python3.9, and escapes '.'
: > "$T/proc.log"
env -u QUBES_PY PATH="$PYWRAP:$WRAPB:$NOPYBIN" \
    QDB="$WRAPB/qubesdb-read" QLS="$WRAPB/qubesdb-list" QWR="$WRAPB/qubesdb-write" \
    QUBES_RUN="$T/run-p5e-b" QUBES_VIF_DIR="$T/vif-p5e-b" QUBES_VIF_MAP="$T/map-p5e-b" QUBES_PAF_DIR="$T/paf-p5e-b" \
    QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/run-p5e-b/qubes-pf.conf" QUBES_LOG_DIR="$T/log-p5e-b" \
    QUBES_FWD="$T/fwd" QUBES_UPX="$T/fake-upx" QUBES_PY_DIR="$PYNUM" QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
    sh "$T/qubes-xnb-net-p5e.sh"
fw_pat_b=$(sed -n 's/^pgrep -U 0 -f //p' "$T/proc.log" | grep 'qubes-firewall-pf' | head -n 1)
check 'p5e Test B filters dirs/non-exec, beats PATH wrapper, sorts python3.14 > python3.9, and escapes dot in FW_PAT' \
    sh -c '
        printf "%s\n" "$1" | grep -Fq "^$3/python3\.14 " &&
        printf "%s\n" "$2/python3.14 $4/qubes-firewall-pf (python3.14)" | grep -Eq "$1" &&
        ! printf "%s\n" "$2/python3X14 $4/qubes-firewall-pf (python3.14)" | grep -Eq "$1"
    ' _ "$fw_pat_b" "$PYNUM" "$(re_esc "$PYNUM")" "$T/fwd"

# Test C: falls back to earlier PATH wrapper when QUBES_PY_DIR has no usable candidate
: > "$T/proc.log"
env -u QUBES_PY PATH="$PYWRAP:$WRAPB:$NOPYBIN" \
    QDB="$WRAPB/qubesdb-read" QLS="$WRAPB/qubesdb-list" QWR="$WRAPB/qubesdb-write" \
    QUBES_RUN="$T/run-p5e-c" QUBES_VIF_DIR="$T/vif-p5e-c" QUBES_VIF_MAP="$T/map-p5e-c" QUBES_PAF_DIR="$T/paf-p5e-c" \
    QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/run-p5e-c/qubes-pf.conf" QUBES_LOG_DIR="$T/log-p5e-c" \
    QUBES_FWD="$T/fwd" QUBES_UPX="$T/fake-upx" QUBES_PY_DIR="$PYEMPTY" QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
    sh "$T/qubes-xnb-net-p5e.sh"
fw_pat_c=$(sed -n 's/^pgrep -U 0 -f //p' "$T/proc.log" | grep 'qubes-firewall-pf' | head -n 1)
check 'p5e Test C falls back to PATH python3 when QUBES_PY_DIR is empty' \
    sh -c 'printf "%s\n" "$1" | grep -Fq "^$3/python3 " && printf "%s\n" "$2/python3 $4/qubes-firewall-pf (python3.14)" | grep -Eq "$1"' \
    _ "$fw_pat_c" "$PYWRAP" "$(re_esc "$PYWRAP")" "$T/fwd"

# ---- 1c. M5: two-client XenStore discovery (reversed order, prefix safety, ambiguity refusal) ----
M5B="$T/m5bin"
mkdir -p "$M5B" "$T/m5-run" "$T/m5-vif" "$T/m5-map" "$T/m5-paf" "$T/m5-log"
cp "$B"/* "$M5B/"
cat > "$M5B/ifconfig" <<'SH'
#!/bin/sh
case "$1" in
-a)
    printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n'
    printf 'xnb0: flags=8843\n\tlladdr 02:00:00:00:00:01\n'
    printf 'xnb1: flags=8843\n\tlladdr 02:00:00:00:00:01\n' ;;
pppoe0) printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n' ;;
xnb0) printf 'xnb0: flags=8843\n\tgroups: qubes_vif\n\tinet 169.254.0.1 netmask 0xffffffff\n' ;;
xnb1) printf 'xnb1: flags=8843\n\tgroups: qubes_vif\n\tinet 169.254.0.2 netmask 0xffffffff\n' ;;
lo1|vether127) printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n' ;;
'') printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n' ;;
*) exit 0 ;;
esac
SH
cat > "$M5B/hostctl" <<'SH'
#!/bin/sh
case "$1" in
backend/vif) printf '6\n5\n' ;;
backend/vif/5) echo 0 ;;
backend/vif/6) echo 0 ;;
backend/vif/5/0/ip) echo '10.137.0.10' ;;
backend/vif/6/0/ip) echo '10.137.0.11' ;;
backend/vif/*/0/mac) echo '02:00:00:00:00:01' ;;
*) exit 1 ;;
esac
SH
cat > "$M5B/route" <<'SH'
#!/bin/sh
case "$*" in
*"-inet default"*) printf '   interface: pppoe0\n' ;;
*"-host 10.137.0.10"*) printf '   interface: xnb0\n' ;;
*"-host 10.137.0.11"*) printf '   interface: xnb1\n' ;;
*) exit 1 ;;
esac
SH
chmod +x "$M5B"/*
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin|PATH=$M5B:/usr/bin:/bin|" "$SBIN/qubes-xnb-net" > "$T/qubes-xnb-net-m5.sh"
PATH="$M5B:/usr/bin:/bin" \
QDB="$M5B/qubesdb-read" QLS="$M5B/qubesdb-list" QWR="$M5B/qubesdb-write" \
QUBES_RUN="$T/m5-run" QUBES_VIF_DIR="$T/m5-vif" QUBES_VIF_MAP="$T/m5-map" QUBES_PAF_DIR="$T/m5-paf" \
QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/m5-run/qubes-pf.conf" QUBES_LOG_DIR="$T/m5-log" \
QUBES_FWD="$T/fwd" QUBES_PY=/usr/local/bin/python3 QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
sh "$T/qubes-xnb-net-m5.sh"
check 'M5/T-095 OpenBSD two-client reversed XenStore maps by confirmed route' \
    sh -c 'test "$(cat "$1/xnb0")" = "5 0" && test "$(cat "$1/xnb1")" = "6 0"' _ "$T/m5-map"

# Prefix safety: xnb1 vs xnb10
rm -rf "$T/m5-map"/* "$T/m5-vif"/*
cat > "$M5B/ifconfig" <<'SH'
#!/bin/sh
case "$1" in
-a)
    printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n'
    printf 'xnb1: flags=8843\n\tlladdr 02:00:00:00:00:01\n'
    printf 'xnb10: flags=8843\n\tlladdr 02:00:00:00:00:01\n' ;;
pppoe0) printf 'pppoe0: flags=8843\n\tinet 198.51.100.20 --> 198.51.100.1 netmask 0xffffffff\n' ;;
xnb1) printf 'xnb1: flags=8843\n\tgroups: qubes_vif\n\tinet 169.254.0.2 netmask 0xffffffff\n' ;;
xnb10) printf 'xnb10: flags=8843\n\tgroups: qubes_vif\n\tinet 169.254.0.11 netmask 0xffffffff\n' ;;
lo1|vether127) printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n' ;;
'') printf 'vether127: flags=8843\n\tinet 10.137.0.1 netmask 0xffffffff\n' ;;
*) exit 0 ;;
esac
SH
cat > "$M5B/route" <<'SH'
#!/bin/sh
case "$*" in
*"-inet default"*) printf '   interface: pppoe0\n' ;;
*"-host 10.137.0.10"*) printf '   interface: xnb1\n' ;;
*"-host 10.137.0.11"*) printf '   interface: xnb10\n' ;;
*) exit 1 ;;
esac
SH
chmod +x "$M5B/ifconfig" "$M5B/route"
PATH="$M5B:/usr/bin:/bin" \
QDB="$M5B/qubesdb-read" QLS="$M5B/qubesdb-list" QWR="$M5B/qubesdb-write" \
QUBES_RUN="$T/m5-run" QUBES_VIF_DIR="$T/m5-vif" QUBES_VIF_MAP="$T/m5-map" QUBES_PAF_DIR="$T/m5-paf" \
QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/m5-run/qubes-pf.conf" QUBES_LOG_DIR="$T/m5-log" \
QUBES_FWD="$T/fwd" QUBES_PY=/usr/local/bin/python3 QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
sh "$T/qubes-xnb-net-m5.sh"
check 'M5/T-095 OpenBSD route matching distinguishes xnb1 from xnb10' \
    sh -c 'test "$(cat "$1/xnb1")" = "5 0" && test "$(cat "$1/xnb10")" = "6 0"' _ "$T/m5-map"

# Ambiguous: two unmapped interfaces and zero routes -> refuses to guess
rm -rf "$T/m5-map"/* "$T/m5-vif"/*
: > "$T/calls.log"
cat > "$M5B/route" <<'SH'
#!/bin/sh
case "$*" in
*"-inet default"*) printf '   interface: pppoe0\n' ;;
*) exit 1 ;;
esac
SH
chmod +x "$M5B/route"
PATH="$M5B:/usr/bin:/bin" \
QDB="$M5B/qubesdb-read" QLS="$M5B/qubesdb-list" QWR="$M5B/qubesdb-write" \
QUBES_RUN="$T/m5-run" QUBES_VIF_DIR="$T/m5-vif" QUBES_VIF_MAP="$T/m5-map" QUBES_PAF_DIR="$T/m5-paf" \
QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/m5-run/qubes-pf.conf" QUBES_LOG_DIR="$T/m5-log" \
QUBES_FWD="$T/fwd" QUBES_PY=/usr/local/bin/python3 QUBES_PA=/nonexistent QUBES_XNB_ONCE=1 \
sh "$T/qubes-xnb-net-m5.sh"
check 'M5/T-095 OpenBSD refuses ambiguous two-client discovery without routes' \
    sh -c 'test ! -e "$1/xnb1" && test ! -e "$1/xnb10" && grep -q "ambiguous XenStore client discovery" "$2"' _ "$T/m5-map" "$T/calls.log"

# ---- 1d. M4: OpenBSD qubes-setup-network single primary/secondary DNS ----
SNB="$T/snbin"
mkdir -p "$SNB" "$T/snetc" "$T/snrun"
cp "$B/logger" "$B/sleep" "$B/jot" "$B/arp" "$B/ndp" "$B/route" "$SNB/"
cat > "$SNB/ifconfig" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$SNB/qubesdb-read" <<'SH'
#!/bin/sh
case "$1" in
/qubes-ip) echo 10.137.0.10 ;;
/qubes-gateway) echo 10.137.0.1 ;;
/qubes-ip6) echo "${MOCK_IP6:-}" ;;
/qubes-gateway6) echo "${MOCK_GW6:-}" ;;
/qubes-primary-dns) echo "${MOCK_DNS1:-}" ;;
/qubes-secondary-dns) echo "${MOCK_DNS2:-}" ;;
/qubes-service/disable-dns-server) echo 0 ;;
*) exit 2 ;;
esac
SH
cat > "$SNB/pfctl" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$SNB/pgrep" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$SNB/slaacd" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$SNB"/*
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin|PATH=$SNB:/usr/bin:/bin|" "$SBIN/qubes-setup-network" > "$T/qubes-setup-network.sh"
rm -f "$T/snetc/resolv.conf"
MOCK_DNS1=10.139.1.1 MOCK_DNS2="" MOCK_IP6=fd09::10 MOCK_GW6=fd09::1 \
    PATH="$SNB:/usr/bin:/bin" QDB="$SNB/qubesdb-read" QUBES_RESOLV="$T/snetc/resolv.conf" \
    QUBES_SN_MARK="$T/snrun/mk" QUBES_SN_LOCK="$T/snrun/lock" QUBES_RA6_PID="$T/snrun/ra6.pid" \
    QUBES_XNB_PF="$T/snrun/xnb-pf" sh "$T/qubes-setup-network.sh"
check 'M4/T-083 OpenBSD qubes-setup-network writes single primary DNS' \
    sh -c 'test -f "$1" && test "$(cat "$1")" = "nameserver 10.139.1.1"' _ "$T/snetc/resolv.conf"
rm -f "$T/snetc/resolv.conf"
MOCK_DNS1="" MOCK_DNS2=10.139.1.2 MOCK_IP6=fd09::10 MOCK_GW6=fd09::1 \
    PATH="$SNB:/usr/bin:/bin" QDB="$SNB/qubesdb-read" QUBES_RESOLV="$T/snetc/resolv.conf" \
    QUBES_SN_MARK="$T/snrun/mk" QUBES_SN_LOCK="$T/snrun/lock" QUBES_RA6_PID="$T/snrun/ra6.pid" \
    QUBES_XNB_PF="$T/snrun/xnb-pf" sh "$T/qubes-setup-network.sh"
check 'M4/T-083 OpenBSD qubes-setup-network writes single secondary DNS' \
    sh -c 'test -f "$1" && test "$(cat "$1")" = "nameserver 10.139.1.2"' _ "$T/snetc/resolv.conf"

# ---- 1e. N1: SIGTERM exits (143) and releases lock instead of continuing ----
SIGB="$T/sigbin"
mkdir -p "$SIGB" "$T/sigrun" "$T/sig-xnb-run"
cp "$SNB"/* "$SIGB/"
cat > "$SIGB/ifconfig" <<'SH'
#!/bin/sh
if [ ! -e "$T/sn_sig_once" ]; then
    : > "$T/sn_sig_once"
    /bin/sleep 2
fi
exit 0
SH
cat > "$SIGB/qubesdb-read" <<'SH'
#!/bin/sh
if [ "$1" = /qubes-ip ]; then : > "$T/sn_after_sig"; fi
exit 2
SH
chmod +x "$SIGB"/*
rm -f "$T/sn_sig_once" "$T/sn_after_sig" "$T/sigrun/mk"
rm -rf "$T/sigrun/lock"
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin|PATH=$SIGB:/usr/bin:/bin|" "$SBIN/qubes-setup-network" > "$T/sn-sig.sh"
PATH="$SIGB:/usr/bin:/bin" QDB="$SIGB/qubesdb-read" QUBES_RESOLV="$T/snetc/resolv.conf" \
    QUBES_SN_MARK="$T/sigrun/mk" QUBES_SN_LOCK="$T/sigrun/lock" QUBES_RA6_PID="$T/sigrun/ra6.pid" \
    sh "$T/sn-sig.sh" &
snpid=$!
i=0; while [ ! -f "$T/sn_sig_once" ] && [ "$i" -lt 40 ]; do /bin/sleep 0.05; i=$((i + 1)); done
kill -TERM "$snpid" 2>/dev/null || true
snrc=0; wait "$snpid" || snrc=$?
check 'N1/T-095 OpenBSD qubes-setup-network exits 143 on SIGTERM and removes lock/marker' \
    sh -c 'test "$1" = 143 && test ! -e "$2" && test ! -e "$3" && test ! -e "$4"' _ "$snrc" "$T/sigrun/lock" "$T/sigrun/mk" "$T/sn_after_sig"

XB="$T/xsigbin"
mkdir -p "$XB"
cp "$B"/* "$XB/"
cat > "$XB/qubesdb-read" <<'SH'
#!/bin/sh
if [ ! -e "$T/xnb_sig_once" ]; then
    : > "$T/xnb_sig_once"
    /bin/sleep 2
else
    : > "$T/xnb_after_sig"
fi
exit 2
SH
chmod +x "$XB"/*
rm -f "$T/xnb_sig_once" "$T/xnb_after_sig"
rm -rf "$T/sig-xnb-run/xnb-net.lock"
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin|PATH=$XB:/usr/bin:/bin|" "$SBIN/qubes-xnb-net" > "$T/xnb-sig.sh"
PATH="$XB:/usr/bin:/bin" QDB="$XB/qubesdb-read" QLS="$XB/qubesdb-list" QWR="$XB/qubesdb-write" \
    QUBES_RUN="$T/sig-xnb-run" QUBES_VIF_DIR="$T/vif" QUBES_VIF_MAP="$T/map" QUBES_PAF_DIR="$T/paf" \
    QUBES_RESOLV="$T/etc/resolv.conf" QUBES_PF_CONF="$T/sig-xnb-run/qubes-pf.conf" QUBES_LOG_DIR="$T/log" \
    sh "$T/xnb-sig.sh" &
xpid=$!
i=0; while [ ! -f "$T/xnb_sig_once" ] && [ "$i" -lt 40 ]; do /bin/sleep 0.05; i=$((i + 1)); done
kill -TERM "$xpid" 2>/dev/null || true
xrc=0; wait "$xpid" || xrc=$?
check 'N1/T-099 OpenBSD qubes-xnb-net exits 143 on SIGTERM and removes lock' \
    sh -c 'test "$1" = 143 && test ! -e "$2" && test ! -e "$3"' _ "$xrc" "$T/sig-xnb-run/xnb-net.lock" "$T/xnb_after_sig"

# ---- 1f. N2: strict RFC 4291 valid_ip6 in qubes-xnb-net and qubes-setup-network ----
for scr in "$SBIN/qubes-xnb-net" "$SBIN/qubes-setup-network"; do
    sbase=$(basename "$scr")
    vfn=$(sed -n '/^valid_ip6() {/,/^}/p' "$scr")
    bad_ok=1
    for bad in ':::' '1:2' '1::2::3' '1:2:3:4::5:6:7:8' '12345::1' ':1::2'; do
        if sh -c "$vfn; valid_ip6 \"\$1\"" _ "$bad"; then bad_ok=0; fi
    done
    good_ok=1
    for good in 'fd09::1' '::1' '2001:db8:0:0:0:0:0:1'; do
        if ! sh -c "$vfn; valid_ip6 \"\$1\"" _ "$good"; then good_ok=0; fi
    done
    check "N2/T-088 OpenBSD $sbase valid_ip6 rejects malformed and accepts valid IPv6" \
        sh -c 'test "$1" = 1 && test "$2" = 1' _ "$bad_ok" "$good_ok"
done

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

# ---- 3b. M7: OpenBSD branch qubes-wifi-join tests (with print builtin shim) ----
OJDIR="$T/owjoin"
mkdir -p "$OJDIR/bin"
cp "$JDIR/bin/qubesdb-read" "$JDIR/bin/qubes-wifi-mac" "$JDIR/bin/qubes-wifi-key" "$JDIR/bin/jot" "$JDIR/bin/sleep" "$JDIR/bin/logger" "$JDIR/bin/sha256" "$OJDIR/bin/"
cat > "$OJDIR/bin/print" <<'SH'
#!/bin/sh
if [ "${1:-}" = -rn ] && [ "${2:-}" = -- ]; then shift 2; printf '%s' "$*";
elif [ "${1:-}" = -r ] && [ "${2:-}" = -- ]; then shift 2; printf '%s\n' "$*";
else printf '%s\n' "$*"; fi
SH
cat > "$OJDIR/bin/ifconfig" <<'SH'
#!/bin/sh
echo "ifconfig $*" >> "$T/owjoin.log"
if [ "$1" = -a ]; then printf 'iwm0: flags=8843\n\tieee80211:\n'; exit 0; fi
if [ "$#" = 1 ]; then
    cnt=$(cat "$T/owjoin.cnt" 2>/dev/null || echo 0)
    cnt=$((cnt + 1))
    echo "$cnt" > "$T/owjoin.cnt"
    case "${OWJ_MODE:-}" in
    missing_nwid)
        printf 'iwm0: flags=8843\n\tstatus: active\n\tinet 198.51.100.42 netmask 0xffffff00\n' ;;
    switch_net)
        if [ "$cnt" -le 2 ]; then
            printf 'iwm0: flags=8843\n\tstatus: active\n\tieee80211: nwid "TestNet"\n'
        else
            printf 'iwm0: flags=8843\n\tstatus: active\n\tieee80211: nwid "OtherNet"\n\tinet 198.51.100.42 netmask 0xffffff00\n'
        fi ;;
    stale_lease)
        printf 'iwm0: flags=8843\n\tstatus: no network\n\tinet 198.51.100.42 netmask 0xffffff00\n' ;;
    ok)
        printf 'iwm0: flags=8843\n\tstatus: active\n\tieee80211: nwid "TestNet"\n\tinet 198.51.100.42 netmask 0xffffff00\n' ;;
    esac
fi
SH
cat > "$OJDIR/bin/jot" <<'SH'
#!/bin/sh
if [ "${OWJ_MODE:-}" = switch_net ]; then printf '1\n2\n'; else echo 1; fi
SH
chmod +x "$OJDIR/bin"/*
sed "s|PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/sbin:/usr/local/bin|PATH=$OJDIR/bin:/usr/bin:/bin|" "$SBIN/qubes-wifi-join" > "$T/owjoin.sh"
chmod +x "$T/owjoin.sh"

for mcase in missing_nwid switch_net stale_lease; do
    echo 0 > "$T/owjoin.cnt"; : > "$T/owjoin.log"
    rc=0
    printf 'TestNet\npassphrase\n' | \
        OWJ_MODE="$mcase" PATH="$OJDIR/bin:/usr/bin:/bin" QUBES_OS=OpenBSD \
        QDB="$OJDIR/bin/qubesdb-read" QUBES_WIFI_MAC="$OJDIR/bin/qubes-wifi-mac" QUBES_WIFI_KEY="$OJDIR/bin/qubes-wifi-key" \
        sh "$T/owjoin.sh" >/dev/null 2>&1 || rc=$?
    check "M7/T-093 OpenBSD qubes-wifi-join rejects $mcase" test "$rc" = 6
    if [ "$mcase" = stale_lease ]; then
        check 'M7/T-093 OpenBSD qubes-wifi-join flushes stale IPv4 lease before joining' \
            grep -q 'ifconfig iwm0 -inet' "$T/owjoin.log"
    fi
done
echo 0 > "$T/owjoin.cnt"
out_ok=$(printf 'TestNet\npassphrase\n' | \
    OWJ_MODE=ok PATH="$OJDIR/bin:/usr/bin:/bin" QUBES_OS=OpenBSD \
    QDB="$OJDIR/bin/qubesdb-read" QUBES_WIFI_MAC="$OJDIR/bin/qubes-wifi-mac" QUBES_WIFI_KEY="$OJDIR/bin/qubes-wifi-key" \
    sh "$T/owjoin.sh")
check 'M7/T-093 OpenBSD qubes-wifi-join succeeds on matching nwid + lease' \
    test "$out_ok" = "JOINED $(printf 'TestNet' | sha256sum | cut -c1-8) lease=198.51.100.42"

# ---- 4. qubes-ipv6-privacy (T-099): rejects bad IF ----
rc=0
sh "$SBIN/qubes-ipv6-privacy" 'em0;id' >/dev/null 2>&1 || rc=$?
check 'T-099 OpenBSD qubes-ipv6-privacy rejects invalid interface name' test "$rc" = 2

# ---- 5. qubes-uplink (T-092): static checks when ksh absent, plus full ksh run if available ----
check 'T-092 OpenBSD qubes-uplink enables set -f and refuses wpapsk/nwkey' \
    sh -c 'grep -q "^set -f$" "$1" && grep -q "wpapsk|nwkey)" "$1" && grep -q "aborting join to protect hardware MAC" "$1"' _ "$SBIN/qubes-uplink"

echo "TEST-OPENBSD-NETVM-WIFI: $pass pass, $fail fail"
[ "$fail" = 0 ]
