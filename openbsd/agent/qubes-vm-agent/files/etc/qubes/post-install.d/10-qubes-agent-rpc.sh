#!/bin/sh
# Announce the RPC services of this qube (spec point 2); as upstream v4.3.48
# post-install.d/10-qubes-core-agent-rpc.sh: a template or standalone (/qubes-vm-persistence full, the
# default when qubesdb doesn't answer) reports /etc/qubes-rpc, an app qube (rw-only) only
# /usr/local/etc/qubes-rpc (what lives on its own disk), a disposable nothing. Each executable file or socket
# gives supported-rpc.<name>=1 (name up to the first '+'). All in one call: dom0 replaces the whole
# supported-rpc set on each request (spec point 3).
persistence=$(timeout 3 /usr/local/bin/qubesdb-read /qubes-vm-persistence 2>/dev/null) || persistence=full
case "$persistence" in
full) dir=/etc/qubes-rpc ;;
rw-only) dir=/usr/local/etc/qubes-rpc ;;
*) exit 0 ;;
esac
# 0.1.6.5: qubes.USBAttach/USBDetach only where the running kernel has qvhci(4) (qubes-vm-kernel-xen 8.0.35.2+)
usb=0; grep -q '^qvhci0 at root' /var/run/dmesg.boot 2>/dev/null && usb=1
set --
for srv in "$dir"/*; do
	if { [ -f "$srv" ] && [ -x "$srv" ]; } || [ -S "$srv" ]; then
		n=${srv##*/}; n=${n%%+*}
		# 0.1.4.6 / 0.1.6.5: no backup copies (pkg's .pkgsave, .pre-*, .orig, .bak, ~) as services of their own
		case $n in *.pkgsave|*.pre-*|*.orig|*.bak|*~) continue ;; esac
		case $n in qubes.USBAttach|qubes.USBDetach) [ $usb = 1 ] || continue ;; esac
		set -- "$@" "supported-rpc.$n=1"
	fi
done
[ $# -gt 0 ] && /usr/local/bin/qvm-features-request "$@"
exit 0
