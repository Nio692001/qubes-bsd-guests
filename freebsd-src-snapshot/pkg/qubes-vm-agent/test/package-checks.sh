#!/bin/sh
# Shared assertions for the native package tests.
extract_post() (
	pkg info -F "$1" -R --raw-format ucl > "$2.ucl" 2>/dev/null || :
	if [ -s "$2.ucl" ]; then
		awk '/^[[:space:]]*post-install[[:space:]]*=[[:space:]]*<<EOD$/ {body=1; next}
		    body && /^EOD;?$/ {exit} body' "$2.ucl" | sed 's/%25/%/g' > "$2"
	else
		tar xOf "$1" +MANIFEST 2>/dev/null | sed -n '/^  post-install: <<EOS$/,/^EOS$/p' | sed '1d;$d' > "$2"
	fi
	[ -s "$2" ]
)

# Check each invocation, including two commands on the same line.
unscoped() {
	awk '{
		line=$0
		while (match(line, /(^|[^a-z])(pgrep|pkill) /)) {
			line=substr(line, RSTART)
			sub(/^[^a-z]/, "", line)
			if (line !~ /^(pgrep|pkill)( -[A-Za-z0-9]+)* -U (0|_sndio)([[:space:]]|$)/)
				print substr(line, 1, index(line ";", ";")-1)
			line=substr(line, 6)
		}
	}'
}

file_mode() {
	[ -f "$1" ] && [ ! -L "$1" ] && [ "$(stat -f '%Lp:%Su:%Sg' "$1")" = "$2:root:wheel" ]
}

installed_file() {
	file_mode "$T$2" "$1" && cmp -s "$X$2" "$T$2" &&
		[ "$(c pkg which -q "$2" 2>/dev/null)" = "qubes-vm-agent-$NV" ]
}

# MODES555=1 makes the default 0644 forwarder read-only; require exact mode match to NEW.
installed_forwarder() (
	f=/opt/qubes/etc/inetd.conf.qubes-updates
	[ -f "$X$f" ] && [ ! -L "$X$f" ] || exit 1
	m=$(stat -f '%Lp:%Su:%Sg' "$X$f" 2>/dev/null) || exit 1
	m=${m%%:*}
	case "$m" in
	644|444) ;;
	*) exit 1 ;;
	esac
	installed_file "$m" "$f"
)

# Missing values are populated by the post-install script. Exercise an
# existing template with explicit choices, including an owner's NO.
template_config() {
	for kv in qubes_rw_enable=YES qubes_rw_late_enable=YES qubes_sync_time_enable=YES ifconfig_DEFAULT=up \
	    qubes_meminfo_enable=NO qubes_ready_enable=YES qubes_readvertise_enable=YES \
	    qubes_update_check_enable=YES qubes_updates_proxy_enable=YES; do
		c sysrc "$kv" >/dev/null || return 1
	done
	if [ -f "$X/usr/local/etc/rc.d/qubes_audio" ]; then
		c sysrc qubes_audio_enable=YES qubes_audio_mic=NO qubes_audio_oss_mic=NO >/dev/null || return 1
		grep -q '^kld_list=.*cuse' "$T/etc/rc.conf" || c sysrc kld_list+=cuse >/dev/null || return 1
	fi
	cp "$T/etc/rc.conf" "$X/rc.before"
}

upgrade_inputs() {
	OLD=$(realpath "${1:?}") || exit 1
	NEW=$(realpath "${2:?}") || exit 1
	OV=$(pkg query -F "$OLD" %v) || exit 1
	NV=$(pkg query -F "$NEW" %v) || exit 1
	[ -n "$OV" ] && [ -n "$NV" ] && [ "$OV" != "$NV" ] || exit 1
	RP=$(realpath "${3:?}") || exit 1
	T=${4:?}; M=${5:?}; M2=${6:?}
	SF=$(realpath "${7:?}") || exit 1
	X=$(mktemp -d "${TMPDIR:-/tmp}/upgrade.XXXXXX") || exit 1
	trap 'rm -rf "$X"' EXIT
	tar -xpf "$NEW" -C "$X" 2>/dev/null || exit 1
}

c() {
	chroot "$T" /usr/bin/env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin HOME=/root "$@"
}

install_dependencies() {
	mount -t devfs devfs "$T/dev" || return 1
	mkdir -p "$T/mnt/m1" "$T/mnt/m2" "$T/usr/local/etc/pkg/repos" || return 1
	mount_nullfs -o ro "$M" "$T/mnt/m1" || return 1
	mount_nullfs -o ro "$M2" "$T/mnt/m2" || return 1
	conf=$T/usr/local/etc/pkg/repos/t.conf
	off='FreeBSD: { enabled: no }
FreeBSD-base: { enabled: no }
FreeBSD-ports: { enabled: no }
FreeBSD-ports-kmods: { enabled: no }'
	printf '%s\n' "$off" > "$conf" || return 1
	cat >> "$conf" <<'REPOS'
l1: { url: "file:///mnt/m1", signature_type: "fingerprints", fingerprints: "/usr/share/keys/pkg", enabled: yes }
l2: { url: "file:///mnt/m2", signature_type: "fingerprints", fingerprints: "/usr/share/keys/pkg", enabled: yes }
REPOS
	c pkg lock -y pkg >/dev/null 2>&1
	{ c env ASSUME_ALWAYS_YES=yes IGNORE_OSVERSION=yes pkg install -y -r l2 xen-tools &&
	    c env ASSUME_ALWAYS_YES=yes IGNORE_OSVERSION=yes pkg install -y -r l1 bash; } >/dev/null 2>&1 && ok deps || no deps
	umount "$T/mnt/m1" "$T/mnt/m2" || return 1
	printf '%s\n' "$off" > "$conf"
}

install_old() {
	cp "$OLD" "$T/tmp/old.pkg" && c env ASSUME_ALWAYS_YES=yes pkg add /tmp/old.pkg >/dev/null 2>&1 &&
		[ "$(c pkg query %v qubes-vm-agent)" = "$OV" ] && ok "old $OV" || no "install $OV"
}

upgrade_agent() {
	template_config || return 1
	mkdir -p "$T/usr/local/share/qubes-repo" &&
		cp -R "$RP/FreeBSD:15:amd64/freebsd" "$T/usr/local/share/qubes-repo/freebsd" || return 1
	echo 'qubes: { url: "file:///usr/local/share/qubes-repo/freebsd", enabled: yes }' > "$T/usr/local/etc/pkg/repos/zz-qubes-local.conf"
	c pkg update -f >/dev/null 2>&1 || return 1
	c /opt/qubes/libexec/qubes-update-run --leave-obsolete --no-cleanup > "$T/tmp/$1" 2>&1; r=$?
	v=$(c pkg query %v qubes-vm-agent)
	if [ "$r" = 0 ] && [ "$v" = "$NV" ]; then
		ok "$OV runner installed $NV"
	else
		no "runner rc $r version $v"
		tail -8 "$T/var/log/qubes/qubes-update/update-agent.log"
	fi
	cmp -s "$X/rc.before" "$T/etc/rc.conf" && ok "rc.conf preserved across $OV -> $NV" || no "rc.conf changed"
	c pkg check -s qubes-vm-agent > "$X/check" 2>&1 && ! grep -q mismatch "$X/check" && ok "pkg check -s clean" || no "pkg check -s"
}
