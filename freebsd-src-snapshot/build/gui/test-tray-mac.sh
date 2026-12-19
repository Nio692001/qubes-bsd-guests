#!/bin/sh
# A failed address change must never start a factory-address interface.
set -eu
cd "$(dirname "$0")/../../pkg/qubes-vm-agent"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '/^cur()/p; /^setmac()/,/^.*sleep 2; }/p' flavor/freebsd/opt/qubes/bin/qubes-wifi-mac >"$tmp/mac"
. "$tmp/mac"
sysctl() { echo iwm0; }
sleep() { :; }
ifconfig() {
    echo "$*" >>"$tmp/actions"
    case "$*" in
    "wlan0 create wlandev iwm0 wlanaddr "*) test "$mode" != fail ;;
    "wlan0") test "$mode" != fail || return 1
        if [ "$mode" = match ]; then echo "ether $expected"; else echo "ether different"; fi ;;
    esac
}
expected=02:00:00:00:00:01
for mode in fail mismatch match; do
    : >"$tmp/actions"
    if setmac wlan0 "$expected" >/dev/null; then test "$mode" = match; else test "$mode" != match; fi
    if grep -qx 'wlan0 create wlandev iwm0' "$tmp/actions"; then exit 1; fi
    if grep -qx 'wlan0 up' "$tmp/actions"; then test "$mode" = match; else test "$mode" != match; fi
done
echo 'PASS only the requested randomized address can be brought up'

# Use a public fixture and an isolated fake interface. No hardware changes.
sed "s|^C=/rw/config/qubes-uplink;|C=$tmp;|" flavor/freebsd/opt/qubes/bin/qubes-wifi-mac >"$tmp/helper"
printf '%s\n' fixture >"$tmp/mac-secret"
sysctl() {
    case "$2" in
    kern.boottime) echo "{ sec = $boot_id, usec = 0 }" ;;
    *) echo iwm0 ;;
    esac
}
ifconfig() {
    case "$*" in
    "wlan0 create wlandev iwm0 wlanaddr "*) echo "$6" >"$tmp/address" ;;
    wlan0) echo "ether $(cat "$tmp/address")" ;;
    esac
}
if ! command -v sha256 >/dev/null; then
    sha256() { sha256sum | cut -d' ' -f1; }
fi
join() (
    boot_id=$1
    network=$2
    set -- tray-join wlan0
    printf '%s\n' "$network" | ( . "$tmp/helper" ) >"$tmp/output"
    test ! -s "$tmp/output"
    cat "$tmp/address"
)
first=$(join 100 'test one')
case "$first" in ?[26ae]:*) ;; *) exit 1 ;; esac
test "$first" = "$(join 100 'test one')"
test "$first" != "$(join 100 'test two')"
test "$first" != "$(join 101 'test one')"
echo 'PASS quiet private address is stable per network and boot'
