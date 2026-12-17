#!/bin/sh
# Announce the RPC services of this qube (point 2, 2026-12); as upstream v4.3.48
# post-install.d/10-qubes-core-agent-rpc.sh: a template or standalone (/qubes-vm-persistence full, the
# default when qubesdb doesn't answer) reports /etc/qubes-rpc, an app qube (rw-only) only
# /usr/local/etc/qubes-rpc (what lives on its own disk), a disposable nothing. Each executable file or socket
# gives supported-rpc.<name>=1 (name up to the first '+'). All in one call: dom0 replaces the whole
# supported-rpc set on each request (point 3).
persistence=$(timeout 3 /opt/qubes/bin/qubesdb-read /qubes-vm-persistence 2>/dev/null) || persistence=full
case "$persistence" in
full) dir=/etc/qubes-rpc ;;
rw-only) dir=/usr/local/etc/qubes-rpc ;;
*) exit 0 ;;
esac
# 0.1.4.5: qubes.USBAttach/USBDetach only where the USB attach driver qvhci.ko is loaded or loads (it is built for
# this FreeBSD version; a mismatched kernel refuses it, and then dom0 is not told the qube can take USB devices)
usb=0; { kldstat -q -n qvhci.ko || kldload -n qvhci; } >/dev/null 2>&1 && usb=1
set --
for srv in "$dir"/*; do
	tcp=0
	if [ -L "$srv" ]; then
		case "$(readlink "$srv" 2>/dev/null)" in /dev/tcp/*|/dev/tcp6/*) tcp=1 ;; esac
	fi
	if { [ -f "$srv" ] && [ -x "$srv" ]; } || [ -S "$srv" ] || [ "$tcp" = 1 ]; then
		n=${srv##*/}; n=${n%%+*}
		# 0.1.4.6 / 0.1.6.5: no backup copies (pkg's .pkgsave, .pre-*, .orig, .bak, ~) as services of their own
		case $n in *.pkgsave|*.pre-*|*.orig|*.bak|*~) continue ;; esac
		case $n in qubes.USBAttach|qubes.USBDetach) [ $usb = 1 ] || continue ;; esac
		set -- "$@" "supported-rpc.$n=1"
	fi
done
[ $# -gt 0 ] && /opt/qubes/bin/qvm-features-request "$@"
exit 0
