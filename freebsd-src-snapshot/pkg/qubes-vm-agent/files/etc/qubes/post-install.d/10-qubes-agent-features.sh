#!/bin/sh
# Announce the features this BSD template supports (spec, 2026-12). Counterpart of upstream
# v4.3.48 post-install.d/10-qubes-core-agent-features.sh, sending only what the BSD agents honour:
#   qubes-agent-version (marker-vm), os-distribution, os-distribution-like, os-version, os-eol,
#   qrexec=1, os=$(uname -s) (never Linux: point 4; dom0 keeps only Linux/Windows, so it may drop it),
#   vmexec=1 only when /usr/local/etc/qubes/advertise-vmexec exists (set after the VMExec bench row passes,
#   point 5), else vmexec=0;
#   qubes-firewall=1 and supported-service.qubes-firewall / qubes-network only on a netvm-capable install;
#   supported-service.qubes-update-check / updates-proxy-setup only when their rc.d script (FreeBSD) or
#   start hook (OPNsense) is installed and enabled, since only those honour the qvm-service switch.
#   supported-service.meminfo-writer when meminfo-writer is installed, runnable and its start script enabled.
#   supported-service.qubes-updates-proxy when the updates proxy a net qube serves (qubes-updates-proxy and its RPC
#   qubes.UpdatesProxy) is installed (2026-12-16; upstream advertises it where tinyproxy is).
# 2026-12-16: both OPNsense and FreeBSD count as netvm-capable only when the running kernel supports
# and enables hotplug wait (sysctl -n hw.xnb.hotplug_wait = 1): vif-route-qubes checks sysctl -n hw.xnb.hotplug_wait and
# refuses every client vif without it, so falling back to loader kenv on an unpatched kernel would promise a net qube
# that drops its clients; and qubes-firewall-pf must be there.
# Not sent (not honoured on the BSDs yet): gui, crond, clocksync, network-manager and the
# other Linux service switches.
set -u
F=/opt/qubes/bin/qvm-features-request
fr() { $F "$@" || echo "10-qubes-agent-features: request $* refused" >&2; }
# Check the rc.d script's rcvar (service NAME rcvar), not sysrc -n: sysrc reads only rc.conf
# files, so rc.d defaults (qubes_meminfo, qubes_update_check, qubes_updates_proxy default YES) would be missed; an rc.conf NO still wins (rcvar shows it)
rcyes() { /usr/sbin/service "${1%_enable}" rcvar 2>/dev/null | grep -qiE "^$1=\"?(yes|true|on|1)\"?\$"; }
opnsense=0; [ -x /usr/local/sbin/opnsense-version ] && opnsense=1

v=$(grep -m1 '^[0-9]' /usr/local/share/qubes/marker-vm 2>/dev/null) && fr qubes-agent-version="$v"

distro=; like=; version=; eol=
if [ $opnsense = 1 ]; then
	distro=opnsense; like=freebsd
	version=$(/usr/local/sbin/opnsense-version -v 2>/dev/null)
else
	for f in /etc/os-release /var/run/os-release; do
		[ -r $f ] || continue
		while IFS='=' read -r key val; do
			val=${val#[\"\']}; val=${val%[\"\']}
			case "$key" in
			ID) distro=$val ;;
			ID_LIKE) like=$val ;;
			VERSION_ID) version=$val ;;
			SUPPORT_END) eol=$val ;;
			esac
		done < $f
		break
	done
	[ -n "$distro" ] || distro=$(uname -s | tr 'A-Z' 'a-z')
	[ -n "$version" ] || version=$(freebsd-version -u 2>/dev/null | sed 's/-.*//')
fi
fr os-distribution="$distro" os-version="$version"
[ -z "$like" ] || fr os-distribution-like="$like"
[ -z "$eol" ] || fr os-eol="$eol"

fr qrexec=1 os="$(uname -s)"
if [ -e /usr/local/etc/qubes/advertise-vmexec ]; then fr vmexec=1; else fr vmexec=0; fi

netvm=0
hpw=$(sysctl -n hw.xnb.hotplug_wait 2>/dev/null)
if [ $opnsense = 1 ]; then
	[ -x /opt/qubes/bin/qubes-netvm-setup-opnsense ] && [ -x /opt/qubes/bin/qubes-firewall-pf ] && [ "$hpw" = 1 ] && netvm=1
else
	# 0.1.4.9: the package itself now ships the net-qube scripts, so their presence alone no longer marks a
	# netvm-capable image: the running kernel must also expose hw.xnb.hotplug_wait=1 (which vif-route-qubes requires).
	# Images without it advertise 0, as before 0.1.4.9.
	[ -x /opt/qubes/bin/qubes-netvm-setup ] && [ -x /opt/qubes/bin/qubes-firewall-pf ] && [ "$hpw" = 1 ] && netvm=1
fi
if [ $netvm = 1 ]; then
	fr qubes-firewall=1 supported-service.qubes-firewall=1 supported-service.qubes-network=1
else
	fr qubes-firewall=0
fi
# the updates proxy for templates (Qubes service qubes-updates-proxy, started by the net-qube setup / start hook)
[ -x /opt/qubes/bin/qubes-updates-proxy ] && [ -x /etc/qubes-rpc/qubes.UpdatesProxy ] && fr supported-service.qubes-updates-proxy=1

# meminfo-writer (memory balancing): only when the writer is installed and runnable (its libraries load: with no
# arguments it refuses with its usage, exit 2) and its start script is installed and enabled; without this
# feature dom0 gives HVM templates that advertise other services maxmem 0 (no balancing).
mw=/opt/qubes/bin/meminfo-writer
mwok=0; if [ -x $mw ]; then $mw >/dev/null 2>&1; [ $? = 2 ] && mwok=1; fi
if [ $opnsense = 1 ]; then
	[ $mwok = 1 ] && [ -x /usr/local/etc/rc.syshook.d/start/55-qubes-meminfo ] && fr supported-service.meminfo-writer=1
	[ -x /usr/local/etc/rc.syshook.d/start/60-qubes-update ] && fr supported-service.qubes-update-check=1 supported-service.updates-proxy-setup=1
else
	[ $mwok = 1 ] && [ -x /usr/local/etc/rc.d/qubes_meminfo ] && rcyes qubes_meminfo_enable && fr supported-service.meminfo-writer=1
	[ -x /usr/local/etc/rc.d/qubes_update_check ] && rcyes qubes_update_check_enable && fr supported-service.qubes-update-check=1
	[ -x /usr/local/etc/rc.d/qubes_updates_proxy ] && rcyes qubes_updates_proxy_enable && fr supported-service.updates-proxy-setup=1
fi
exit 0
