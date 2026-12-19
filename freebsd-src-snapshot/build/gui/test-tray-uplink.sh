#!/bin/sh
# Repeat the provider setup while an interactive connection is in progress.
set -eu
cd "$(dirname "$0")/../../pkg/qubes-vm-agent"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -e "s|^P=.*|P=$tmp|" -e "s|^C=.*|C=$tmp|" -e "s|/var/run/qubes-wlan0-scan|$tmp/scan|" flavor/freebsd/opt/qubes/bin/qubes-uplink >"$tmp/uplink"
printf '%s\n' '#!/bin/sh' 'echo reset >>"$0.log"' >"$tmp/qubes-wifi-mac"
chmod +x "$tmp/qubes-wifi-mac"
ifconfig() {
    case "$*" in
    -l) echo wlan0 ;;
    wlan0) echo "status: $state" ;;
    *) echo "$*" >>"$tmp/actions" ;;
    esac
}
sysctl() { echo iwm0; }
logger() { :; }
pgrep() { test "$running" = yes; }
running=yes
state=associated
test "$( . "$tmp/uplink" )" = "qubes-uplink: wlan0"
state=scanning
test "$( . "$tmp/uplink" )" = "qubes-uplink: none"
test ! -e "$tmp/actions"
test ! -e "$tmp/qubes-wifi-mac.log"
running=no
( . "$tmp/uplink" ) >/dev/null
( . "$tmp/uplink" ) >/dev/null
test "$(wc -l <"$tmp/qubes-wifi-mac.log")" -eq 1
test ! -e "$tmp/actions"
echo 'PASS repeat setup preserves Wi-Fi sessions and initializes scanning once'
