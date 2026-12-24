#!/bin/sh
# Exercise native pkg output and the upgrade assertions without a chroot.
set -eu
D=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/pkg-check.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
pass=0
ok() { echo "PASS $*"; pass=$((pass+1)); }
. "$D/package-checks.sh"
printf '%s\n' '{"scripts":{"post-install":"echo %25ok"}}' > "$W/+MANIFEST"
tar -cf "$W/native.pkg" -C "$W" +MANIFEST
pkg() {
	[ "$*" = "info -F $W/native.pkg -R --raw-format ucl" ] || return 1
	printf '%s\n' 'scripts {' '    post-install = <<EOD' 'echo %25ok' "EOD$end" '    pre-deinstall = <<EOD' 'exit 1' 'EOD;' '}'
}
for end in ';' ''; do
	extract_post "$W/native.pkg" "$W/post"
	[ "$(cat "$W/post")" = 'echo %ok' ]
	ok "compact JSON via pkg info, EOD$end"
done
pkg() { return 1; }
if extract_post "$W/native.pkg" "$W/post"; then exit 1; fi
ok "empty extraction refused"
printf '%s\n' '  post-install: <<EOS' 'echo fallback' EOS > "$W/+MANIFEST"
tar -cf "$W/raw.pkg" -C "$W" +MANIFEST
extract_post "$W/raw.pkg" "$W/post"
[ "$(cat "$W/post")" = 'echo fallback' ]
ok "raw UCL fallback"
for line in 'pkill -HUP -U 0 -f "$fw_pat"' 'pgrep -a -U 0 -x foo' 'pkill -U 0 -9 -F /run/f' 'pkill -U _sndio -xf foo'; do
	[ -z "$(echo "$line" | unscoped)" ]
	ok "scoped $line"
done
for line in 'pkill -HUP -f foo' 'pgrep -x foo' 'pkill -9 -F /run/f' 'pkill -U 01 foo' 'pkill -U _sndio1 -xf foo' 'pkill -U 0,_sndio -xf foo' 'pgrep -U 0 foo && pkill foo'; do
	[ -n "$(echo "$line" | unscoped)" ]
	ok "rejected $line"
done
[ -f "$D/../../../guest/audio/rc/freebsd/qubes_audio" ]
[ -z "$(unscoped < "$D/../../../guest/audio/rc/freebsd/qubes_audio")" ]
ok "qubes_audio rc script passes unscoped audit"
T=$W/installed; X=$W/archive; NV=9.2
mkdir "$T" "$X"
c() { [ "$*" = 'pkg which -q /file' ] && echo "qubes-vm-agent-$owner"; }
stat() { [ "$1" = -f ] && [ "$2" = '%Lp:%Su:%Sg' ] && [ -f "$3" ] && echo "$metadata"; }
owner=$NV
for mode in 444 555; do
	metadata=$mode:root:wheel
	echo new > "$X/file"; cp "$X/file" "$T/file"
	installed_file "$mode" /file
	ok "NEW bytes, mode $mode and current owner"
	echo stale > "$T/file"
	if installed_file "$mode" /file; then exit 1; fi
	ok "wrong bytes refused"
done
cp "$X/file" "$T/file"
for metadata in 555:root:other 555:other:wheel 755:root:wheel; do
	if installed_file 555 /file; then exit 1; fi
	ok "wrong permissions refused ($metadata)"
done
metadata=555:root:wheel; owner=9.1
if installed_file 555 /file; then exit 1; fi
ok "old package owner refused"
# The forwarder is data in both default and read-only packages.
forwarder=/opt/qubes/etc/inetd.conf.qubes-updates
mkdir -p "$T/opt/qubes/etc" "$X/opt/qubes/etc"
echo new > "$X$forwarder"
cp "$X$forwarder" "$T$forwarder"
c() { [ "$*" = "pkg which -q $forwarder" ] && echo "qubes-vm-agent-$owner"; }
stat() {
	[ "$1" = -f ] && [ "$2" = '%Lp:%Su:%Sg' ] && [ -f "$3" ] || return 1
	case "$3" in
	"$X"*) echo "$pkg_metadata" ;;
	*) echo "$metadata" ;;
	esac
}
owner=$NV
for mode in 644 444; do
	pkg_metadata=$mode:root:wheel
	metadata=$mode:root:wheel
	f=keep; m=keep
	installed_forwarder
	[ "$f:$m" = keep:keep ]
	ok "0150 forwarder mode $mode preserves globals"
done
pkg_metadata=444:root:wheel; metadata=644:root:wheel
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects mode drift vs NEW"
pkg_metadata=644:root:wheel; metadata=444:root:wheel
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects reverse mode drift vs NEW"
pkg_metadata=664:root:wheel; metadata=664:root:wheel
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects disallowed packaged mode"
pkg_metadata=644:root:wheel
for metadata in 664:root:wheel 646:root:wheel 755:root:wheel 444:other:wheel 644:root:other; do
	if installed_forwarder; then exit 1; fi
	ok "0150 forwarder rejects $metadata"
done
metadata=644:root:wheel; owner=9.1
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects stale owner"
owner=$NV
echo stale > "$T$forwarder"
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects stale bytes"
rm "$T$forwarder"
ln -s "$X$forwarder" "$T$forwarder"
if installed_forwarder; then exit 1; fi
ok "0150 forwarder rejects symlink"
# Exercise both upgrade suites' input path with arbitrary package versions.
pkg() {
	[ "$1 $2 $4" = 'query -F %v' ] || return 1
	case "$3" in "$W/raw.pkg") echo 9.1 ;; "$W/native.pkg") echo 9.2 ;; *) return 1 ;; esac
}
(
	upgrade_inputs "$W/raw.pkg" "$W/native.pkg" "$W" "$T" m1 m2 "$W"
	[ "$OV" = 9.1 ] && [ "$NV" = 9.2 ] && [ -s "$X/+MANIFEST" ]
)
ok "0149 and 0150 read both archive versions"
# Run the real rc.d policy with a synthetic qubesdb and no host sockets.
sed -e '/^\. \/etc\/rc.subr/d' -e '/^load_rc_config/,$d' \
    -e 's|/usr/sbin/inetd|record_inetd|' -e 's|mkdir -p /var/run/qubes|:|' \
    "$D/../files/usr/local/etc/rc.d/qubes_updates_proxy" > "$W/policy"
. "$W/policy"
q() {
	case "$1" in
	/qubes-vm-type) echo "$vm" ;;
	/qubes-service/updates-proxy-setup) echo "$key" ;;
	/qubes-service/qubes-updates-proxy) echo "$proxy" ;;
	esac
}
sockstat() { :; }
record_inetd() { echo "$*" >> "$W/inetd"; }
check_proxy() {
	vm=$1; key=$2; proxy=$3
	: > "$W/inetd"
	qubes_updates_proxy_start >/dev/null
	[ "$(wc -l < "$W/inetd")" -eq "$4" ]
	ok "0150 $vm setup=${key:-unset} proxy=${proxy:-unset} forwarders=$4"
}
check_proxy TemplateVM '' '' 1
check_proxy TemplateVM 0 '' 0
check_proxy AppVM '' '' 0
check_proxy AppVM 1 '' 1
check_proxy TemplateVM 1 1 0
echo "TEST-PACKAGE-CHECKS: $pass pass, 0 fail"
