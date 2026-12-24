#!/bin/sh
# Announce the features this OpenBSD template supports (2026-12-11; the advertising spec). Counterpart of upstream
# v4.3.48 post-install.d/10-qubes-core-agent-features.sh, sending only what the OpenBSD agents honour:
#   qubes-agent-version (marker-vm), os-distribution=openbsd, os-version=$(uname -r),
#   qrexec=1, os=OpenBSD (never Linux: spec point 4; dom0 keeps only Linux/Windows, so it may drop it),
#   vmexec=1 only when /usr/local/etc/qubes/advertise-vmexec exists (after the VMExec bench row passes), else 0;
#   qubes-firewall=1 and supported-service.qubes-firewall / qubes-network when the netvm side is installed
#   (qubes-xnb-net and qubes-firewall-pf);
#   supported-service.qubes-update-check when rc.d qubes_update_check is enabled (it honours the switch).
# Not sent: updates-proxy-setup (the forwarder in rc.local starts in every TemplateVM, it does not read the
# switch), gui, meminfo-writer, crond, clocksync and the other Linux service switches.
F=/usr/local/bin/qvm-features-request
fr() { $F "$@" || echo "10-qubes-agent-features: request $* refused" >&2; }
v=$(grep -m1 '^[0-9]' /usr/local/share/qubes/marker-vm 2>/dev/null) && fr qubes-agent-version="$v"
fr os-distribution=openbsd os-version="$(uname -r)"
fr qrexec=1 os="$(uname -s)"
if [ -e /usr/local/etc/qubes/advertise-vmexec ]; then fr vmexec=1; else fr vmexec=0; fi
if [ -x /usr/local/sbin/qubes-xnb-net ] && [ -x /usr/local/lib/qubes-agent/qubes-firewall-pf ]; then
	fr qubes-firewall=1 supported-service.qubes-firewall=1 supported-service.qubes-network=1
else
	fr qubes-firewall=0
fi
[ -x /usr/local/libexec/qubes/qubes-updates-proxy ] && [ -x /etc/qubes-rpc/qubes.UpdatesProxy ] && fr supported-service.qubes-updates-proxy=1
[ -x /etc/rc.d/qubes_update_check ] && { rcctl ls on 2>/dev/null | grep -qx qubes_update_check || rcctl get qubes_late flags 2>/dev/null | tr ' ' '\n' | grep -qx qubes_update_check; } && fr supported-service.qubes-update-check=1
exit 0
