#!/bin/sh
# test-agent-features.sh [FEATURES_SCRIPT] (2026-12, 2026-12-16ii): post-install.d/10-qubes-agent-features.sh on
# scratch roots (FreeBSD or Linux): a copy with /opt/qubes, /usr/local, /etc and /usr/sbin moved under the root, stand-ins for
# qvm-features-request (records its arguments), kenv / sysctl (hw.xnb.hotplug_wait from KENV_WAIT / SYSCTL_WAIT), service and
# opnsense-version. Cases:
#  F1 OPNsense with the net-qube scripts but no hotplug wait: qubes-firewall=0, no supported-service.qubes-firewall (a vif
#     would be refused by vif-route-qubes v5 without hw.xnb.hotplug_wait=1)
#  F2 OPNsense with the scripts and kenv hw.xnb.hotplug_wait=1: qubes-firewall=1, supported-service.qubes-firewall / qubes-network
#  F3 OPNsense, kenv silent but sysctl hw.xnb.hotplug_wait=1 (the running kernel): counts as on
#  F4 OPNsense without qubes-firewall-pf: qubes-firewall=0 even with the wait on
#  F5 OPNsense with qubes-updates-proxy + qubes.UpdatesProxy: supported-service.qubes-updates-proxy=1; F6 without: none
#  F7 FreeBSD flavor unchanged: wait on + scripts -> qubes-firewall=1; FreeBSD with qubes-updates-proxy -> supported-service.qubes-updates-proxy=1
# Last line: TEST-AGENT-FEATURES: n pass, m fail.
set -u
D=$(cd "$(dirname "$0")" && pwd)
FS=$(realpath "${1:-$D/../../files/etc/qubes/post-install.d/10-qubes-agent-features.sh}") || exit 1
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
W=$(mktemp -d "${TMPDIR:-/tmp}/feat.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
mk() { # FLAVOR(opnsense|freebsd) FILES...
	R=$W/r$((${N:-0}+1)); N=$((${N:-0}+1)); rm -rf "$R"; mkdir -p "$R/opt/qubes/bin" "$R/usr/local/sbin" "$R/usr/local/share/qubes" "$R/etc/qubes-rpc" \
		"$R/usr/local/etc/rc.syshook.d/start" "$R/usr/local/etc/rc.d" "$R/usr/sbin" "$R/stub"
	printf '#!/bin/sh\nfor a in "$@"; do echo "$a"; done >> %s/req\n' "$R" > "$R/opt/qubes/bin/qvm-features-request"
	echo 0.1.3.19 > "$R/usr/local/share/qubes/marker-vm"
	printf 'ID=freebsd\nVERSION_ID=15.1\n' > "$R/etc/os-release"
	[ "$1" = opnsense ] && printf '#!/bin/sh\necho 26.7.11\n' > "$R/usr/local/sbin/opnsense-version"
	printf '#!/bin/sh\necho "${1%%%%_enable}_enable=\\"NO\\""\n' > "$R/usr/sbin/service"
	printf '#!/bin/sh\n[ "$1" = -q ] && shift\n[ "$1" = hw.xnb.hotplug_wait ] && [ -n "${KENV_WAIT:-}" ] && { echo "$KENV_WAIT"; exit 0; }\nexit 1\n' > "$R/stub/kenv"
	printf '#!/bin/sh\n[ "$1" = -n ] && shift\n[ "$1" = hw.xnb.hotplug_wait ] && [ -n "${SYSCTL_WAIT:-}" ] && { echo "$SYSCTL_WAIT"; exit 0; }\nexit 1\n' > "$R/stub/sysctl"
	shift
	for f in "$@"; do mkdir -p "$(dirname "$R$f")"; printf '#!/bin/sh\nexit 0\n' > "$R$f"; done
	chmod 755 "$R/opt/qubes/bin/qvm-features-request" "$R/usr/sbin/service" "$R"/stub/* "$R/usr/local/sbin/"* 2>/dev/null
	for f in "$@"; do chmod 755 "$R$f"; done
	sed -e "s|/opt/qubes|$R/opt/qubes|g" -e "s|/usr/local/|$R/usr/local/|g" -e "s|/etc/os-release|$R/etc/os-release|g" \
	    -e "s|/var/run/os-release|$R/var/run/os-release|g" -e "s|/etc/qubes-rpc|$R/etc/qubes-rpc|g" -e "s|/usr/sbin/service|$R/usr/sbin/service|g" "$FS" > "$R/feat.sh"
	: > "$R/req"; }
run() { env PATH="$R/stub:$PATH" "$@" sh "$R/feat.sh" > "$R/out" 2>&1; }
has() { grep -qx "$1" "$R/req"; }
NV='/opt/qubes/bin/qubes-netvm-setup-opnsense /opt/qubes/bin/qubes-firewall-pf'

mk opnsense $NV; run
has qubes-firewall=0 && ! has supported-service.qubes-firewall=1 && ok "F1 OPNsense scripts without the hotplug wait: qubes-firewall=0" || no "F1 $(tr '\n' ' ' < "$R/req")"
mk opnsense $NV; run KENV_WAIT=1
has qubes-firewall=0 && ! has supported-service.qubes-firewall=1 && ok "F2b OPNsense + kenv=1 only (unpatched kernel, sysctl missing): qubes-firewall=0" || no "F2b $(tr '\n' ' ' < "$R/req")"
mk opnsense $NV; run SYSCTL_WAIT=1
has qubes-firewall=1 && has supported-service.qubes-firewall=1 && has supported-service.qubes-network=1 && ok "F2 OPNsense + sysctl hw.xnb.hotplug_wait=1: qubes-firewall=1 and the net services" || no "F2 $(tr '\n' ' ' < "$R/req")"
mk opnsense $NV; run KENV_WAIT=1 SYSCTL_WAIT=0
has qubes-firewall=0 && ok "F3b running kernel has disabled the wait" || no F3b
mk opnsense /opt/qubes/bin/qubes-netvm-setup-opnsense; run SYSCTL_WAIT=1
has qubes-firewall=0 && ok "F4 OPNsense without qubes-firewall-pf: qubes-firewall=0" || no "F4 $(tr '\n' ' ' < "$R/req")"
mk opnsense $NV /opt/qubes/bin/qubes-updates-proxy /etc/qubes-rpc/qubes.UpdatesProxy; run SYSCTL_WAIT=1
has supported-service.qubes-updates-proxy=1 && ok "F5 OPNsense with qubes-updates-proxy: supported-service.qubes-updates-proxy=1" || no "F5 $(tr '\n' ' ' < "$R/req")"
mk opnsense $NV; run SYSCTL_WAIT=1
! has supported-service.qubes-updates-proxy=1 && ok "F6 OPNsense without qubes-updates-proxy: not advertised" || no "F6 $(tr '\n' ' ' < "$R/req")"
mk freebsd /opt/qubes/bin/qubes-netvm-setup /opt/qubes/bin/qubes-firewall-pf /opt/qubes/bin/qubes-updates-proxy /etc/qubes-rpc/qubes.UpdatesProxy; run SYSCTL_WAIT=1
has qubes-firewall=1 && has supported-service.qubes-updates-proxy=1 && ok "F7 FreeBSD: qubes-firewall=1 with sysctl wait, qubes-updates-proxy advertised" || no "F7 $(tr '\n' ' ' < "$R/req")"
mk freebsd /opt/qubes/bin/qubes-netvm-setup /opt/qubes/bin/qubes-firewall-pf; run
has qubes-firewall=0 && ok "F7b FreeBSD without the wait: qubes-firewall=0" || no "F7b $(tr '\n' ' ' < "$R/req")"
mk freebsd /opt/qubes/bin/qubes-netvm-setup /opt/qubes/bin/qubes-firewall-pf; run KENV_WAIT=1
has qubes-firewall=0 && ok "F7c FreeBSD + kenv=1 only (sysctl missing): qubes-firewall=0" || no "F7c $(tr '\n' ' ' < "$R/req")"
echo "TEST-AGENT-FEATURES: $pass pass, $fail fail"; [ $fail = 0 ]
