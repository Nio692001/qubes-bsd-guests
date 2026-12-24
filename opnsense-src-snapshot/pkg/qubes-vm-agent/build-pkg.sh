#!/bin/sh
# build-pkg.sh FLAVOR AGENTS_ROOT OUTDIR [OPN_GUEST]: build the qubes-vm-agent package (2026-12, 2026-12-11
# packaging of what sits in /opt/qubes today, first step). Runs in the FreeBSD 15.1 build host as root.
#   FLAVOR opnsense  qubes-vm-agent-opnsense-<ver>.pkg for OPNsense 26.7 (FreeBSD 15.1 base: an OPNsense qube reports
#                    15.1-RELEASE-p7); agents with private copies of the Xen libraries and bash (OPNsense's
#                    repository has neither); AGENTS_ROOT 'none' gives the scripts-only package; see README
#   AGENTS_ROOT      an image root that holds the built agents (/opt/qubes/bin, /opt/qubes/lib),
#                    rc.d qubes_agent and /etc/pam.d/qrexec: from build-agents-from-source.sh
#   OPN_GUEST        (opnsense only) the opnsense repo's guest/ dir: 30-qubes, 50-qubes, ldconfig-qubes, qubes-opnsense-wan,
#                    and (2026-12-16) the net-qube runtime: qubes-netvm-setup-opnsense, qubes.inc, 50-qubes-newwanip. Read
#                    only. Default: $OPNSENSE_GUEST_DIR, else the local guest directory (lib/build-lib.sh)
# Paths stay where the images have them (/opt/qubes), so rc.d scripts and existing build scripts keep
# working; moving to hier(7) paths is a later step. Last line: BUILD-PKG OK <file> <sha256> or BUILD-PKG FAIL.
# 0.1.4.16 / OPNsense 0.1.3.19 (2026-12-16):
#   netvm-fw   qubes-firewall-pf v3 (DNS to a local resolver before the to-(self) block; shared with OPNsense)
#   netvm-pkg  the OPNsense package carries the whole net-qube runtime: OG's qubes-netvm-setup-opnsense, qubes.inc plugin and
#              newwanip hook; the FreeBSD flavor's qubes-firewall-pf, qubesdb.py, qubesagent/firewall.py (+ empty __init__.py),
#              qubes-updates-proxy + qubes.UpdatesProxy, qubes-sync-time + qubes.SetDateTime (same pinned bytes); flavor/opnsense's
#              qubes.ConnectTCP (-> /dev/tcp/127.0.0.1, as upstream) + rpc-config and start hooks 52-qubes-updates-proxy and
#              62-qubes-sync-time; private xl + xenstore-{read,write,list,rm,exists} from XL_TOOLS_ROOT (default /usr/local) with
#              their libraries (OPN_PRIVATE_XL=0: none). 50-qubes: the pinned v5 (OG's copy when it is v5; OPN_START_HOOK=guest ships
#              OG's copy unpinned). A missing OG net-qube file fails the build unless OPN_GUEST_PARTIAL=1.
# 0.1.4.18 / OPNsense 0.1.3.20 (2026-12-21, Drop 3):
#   usb        qvhci-import presents the high-speed control packet size for USB 3 devices (as FreeBSD 0.1.4.17)
#   clean-room build knobs:
#        FROM_SOURCE=1          agents root from build/build-agents-from-source.sh: libxenvchan verified against
#                               BUILD-XENVCHAN.sha256, FreeBSD deps from the build host's pkg database when AGENTS_ROOT has none
#        ALLOW_UNPINNED_XENVCHAN=1 / XENVCHAN_PIN_MODE=source|pinned|unpinned   the libxenvchan pin policy (pinned: 1c8c2527)
#        QVHCI_SYSDIR=DIR       the target kernel's sys tree for qvhci.ko; QVHCI=0 leaves USB attach out
#        PREVPKG=none           no previous package: the file-list and mode guards are skipped (said so in the output)
#        LAB_REPO=0 (INCLUDE_LAB_REPO=0)  no extra repository key / repo config in the package
#        F3TAR=none, AUDIO unset (as before)
set -u
FL=${1:?usage: build-pkg.sh FLAVOR AGENTS_ROOT OUTDIR [OPN_GUEST]}; AR=${2:?agents root}; OUT=${3:?outdir}; OG=${4:-}
H=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$H/../.." && pwd)
case $FL in
opnsense) VER=${PKGVER:-0.1.3.21} ;;
*) echo "unsupported flavor: $FL" >&2; exit 1 ;;
esac
die() { echo "BUILD-PKG FAIL: $*"; exit 1; }
. "$H/lib/build-lib.sh" || die "lib/build-lib.sh"
W=$(mktemp -d "${TMPDIR:-/tmp}/qva-work.XXXXXX") || die mktemp
stageout=
trap 'rm -rf "$W"; [ -z "$stageout" ] || rm -rf "$stageout"' EXIT
trap 'exit 1' HUP INT TERM
S=$W/stage
mkdir "$S" || die stage
mkdir -p "$OUT" || die outdir
destination=$OUT
stageout=$(mktemp -d "$OUT/.agent.XXXXXXXX") || die "output staging"
OUT=$stageout
publish() {
	bl_release_guard "$S" || die "package content guard"
	digest=$(sha256 -q "$P") || die "package digest"
	[ "${#digest}" = 64 ] || die "empty package digest"
	for sidecar in "$OUT"/*.MANIFEST "$OUT"/*.plist "$OUT"/*.files.sha256; do
		[ -s "$sidecar" ] && mv -f "$sidecar" "$destination/" || die "publish metadata"
	done
	mv -f "$P" "$destination/" || die "publish package"
	echo "BUILD-PKG OK $destination/${P##*/} $digest"
}

# 1. our files
( cd "$H/files" && find . -type f -o -type l ) | sed 's|^\.||' > $W/ours
( cd "$H/files" && tar cf - . ) | ( cd $S && tar xpf - ) || die "copy files"
case $FL in
opnsense)
	NAME=qubes-vm-agent-opnsense; ABI=FreeBSD:15:amd64; ARCH=freebsd:15:x86:64
	OG=$(bl_opn_guest_dir "$OG" "$REPO") || die "opnsense needs OPN_GUEST (the opnsense repo's guest/)"
	[ -f "$OG/30-qubes" ] && [ -f "$OG/ldconfig-qubes" ] || die "opnsense needs OPN_GUEST ($OG) with 30-qubes and ldconfig-qubes"
	echo "OPN_GUEST: $OG"
	rm -f $S/usr/local/etc/rc.d/qubes_ready $S/usr/local/etc/rc.d/qubes_update_check $S/usr/local/etc/rc.d/qubes_updates_proxy $S/usr/local/etc/rc.d/qubes_meminfo $S/usr/local/etc/rc.d/qubes_readvertise $S/usr/local/etc/rc.d/qubes_user_calls $S/opt/qubes/libexec/qubes-user-calls-setup   # 0.1.4.13: no GUI, no user doas on OPNsense
	( cd "$H/flavor/opnsense" && tar cf - . ) | ( cd $S && tar xpf - ) || die "copy opnsense flavor"
	mkdir -p $S/usr/local/etc/rc.syshook.d/early $S/usr/local/libdata/ldconfig
	sh -n "$OG/30-qubes" && install -m 755 "$OG/30-qubes" $S/usr/local/etc/rc.syshook.d/early/30-qubes || die "30-qubes"
	# The hardened early hook has its own start/stop checks. Do not rewrite it.
	[ "$(sha256 -q "$S/usr/local/etc/rc.syshook.d/early/30-qubes")" = 754ef3d5f8617ac0fadcacda965d15a9f8b03d37c2c78db644c64a7f9e022195 ] || die "30-qubes pin mismatch"
	# 0.1.3.19: from OG when OG's copy is the pinned v5, else opn-guest/ (OPN_START_HOOK=guest: OG's copy, unpinned)
	h50=$(bl_opn_start_hook "$OG" "$H") || die "50-qubes"
	install -m 755 "$h50" $S/usr/local/etc/rc.syshook.d/start/50-qubes || die "install 50-qubes"
	# 0.1.3.19: v5 uses pkill -U 0 on qubesdb-sup.pid; pinned as de975543
	[ "${OPN_START_HOOK:-pinned}" = guest ] || [ "$(sha256 -q $S/usr/local/etc/rc.syshook.d/start/50-qubes)" = de97554302412a67be4174684f63d53f51afd53681f03c603d7ca989c516a736 ] || die "50-qubes pin mismatch"
	# 0.1.3.17+: net-qube script is vif-route-qubes v6 (qubes-opn-netvm also recognizes v4)
	[ "$(sha256 -q $S/usr/local/share/qubes/netvm/vif-route-qubes)" = f3fdac28a4a65ec95c8affdb2c28d96774039ad72daf675da08ac43935e04dae ] || die "netvm/vif-route-qubes pin mismatch"
	install -m 644 "$OG/ldconfig-qubes" $S/usr/local/libdata/ldconfig/qubes || die "ldconfig-qubes"
	install -m 555 "$OG/qubes-opnsense-wan" $S/opt/qubes/bin/qubes-opnsense-wan || die "qubes-opnsense-wan"
	chmod 444 $S/usr/local/share/qubes/usb-policy.default || die "usb-policy.default"
	# 0.1.3.19: stage the net-qube runtime (lib/build-lib.sh bl_opn_stage_netvm)
	bl_opn_stage_netvm $S "$H" "$OG" || die "OPNsense net-qube runtime"
	chmod 444 $S/etc/qubes/rpc-config/qubes.ConnectTCP || die "rpc-config/qubes.ConnectTCP"
	[ "$(readlink $S/etc/qubes-rpc/qubes.ConnectTCP)" = /dev/tcp/127.0.0.1 ] || die "qubes.ConnectTCP is not the link to /dev/tcp/127.0.0.1"
	;;
*) die "flavor $FL" ;;
esac
# 2. the agents and their config from AGENTS_ROOT (opnsense with AGENTS_ROOT 'none': scripts only, laid over
#    the agents an OPNsense qube already has in /opt/qubes; its own VMShell/VMRootShell stay)
if [ "$AR" = none ]; then
	[ $FL = opnsense ] || die "AGENTS_ROOT none is for opnsense only"
	NAME=qubes-vm-agent-opnsense-scripts
	rm -f $S/etc/qubes-rpc/qubes.VMShell $S/etc/qubes-rpc/qubes.VMRootShell
else
[ -x "$AR/opt/qubes/bin/qrexec-agent" ] && [ -x "$AR/opt/qubes/bin/qubesdb-daemon" ] || die "no agents in $AR"
mkdir -p $S/opt/qubes/bin $S/opt/qubes/lib $S/etc/pam.d
# 0.1.3.2: no qrexec-fork-server (model A never starts it; the one binary that
# could serve a user's call as root). Over an image that has it (unowned, or 0.1.3.1's), see forkpost.
for b in qrexec-agent qrexec-client-vm qubesdb-cmd qubesdb-daemon; do
	install -m 755 "$AR/opt/qubes/bin/$b" $S/opt/qubes/bin/$b || die "agent $b"
done
for l in qubesdb-list qubesdb-multiread qubesdb-read qubesdb-read-bool qubesdb-rm qubesdb-watch qubesdb-write; do
	ln -sf qubesdb-cmd $S/opt/qubes/bin/$l
done
for f in libqrexec-utils.so.4 libqubesdb.so libvchan-xen.so.1; do
	install -m 755 "$AR/opt/qubes/lib/$f" $S/opt/qubes/lib/$f || die "lib $f"
done
ln -sf libqrexec-utils.so.4 $S/opt/qubes/lib/libqrexec-utils.so
ln -sf libvchan-xen.so.1 $S/opt/qubes/lib/libvchan-xen.so
ln -sf libxenvchan.so.4.21 $S/opt/qubes/lib/libxenvchan.so
# 0.1.4.1: libxenvchan with the  fix (calloc in libxenvchan_server_init: a refused grant allocation no longer
# frees a garbage pointer, rc 139), built by xenvchan/build-xenvchan.sh from Xen 4.21.0; XENVCHAN=that file
# 0.1.4.12 rebuilt (2026-12-13): XENVCHAN is no longer optional. 0.1.4.12 was built without it and shipped the agents root's
# libxenvchan 413df57e (no calloc, the  bug back; grant allocation error).
# By default, FROM_SOURCE=1 verifies libxenvchan against BUILD-XENVCHAN.sha256 generated by build-agents-from-source.sh.
# External XENVCHAN overrides require XENVCHAN_PIN (1c8c2527) match unless ALLOW_UNPINNED_XENVCHAN=1 is explicitly set.
# Pass XENVCHAN_PIN_MODE=pinned to require 1c8c2527 explicitly regardless of FROM_SOURCE.
xv=$(bl_xenvchan_pick "$AR") || die "XENVCHAN"
XENVCHAN=${xv% *}; XVMODE=${xv##* }
bl_xenvchan_check "$XENVCHAN" "$XVMODE" || die "XENVCHAN pin"
install -m 755 "$XENVCHAN" $S/opt/qubes/lib/libxenvchan.so.4.21 || die "libxenvchan"
cmp -s "$XENVCHAN" "$S/opt/qubes/lib/libxenvchan.so.4.21" || die "staged XENVCHAN differs"
install -m 644 "$AR/etc/pam.d/qrexec" $S/etc/pam.d/qrexec || die "pam.d/qrexec"
# 0.1.4.3: rc.d qubes_agent v8.3 starts qrexec-agent --no-fork-server; the agent must know the option
strings $S/opt/qubes/bin/qrexec-agent | grep -q -- 'no-fork-server' || die "qrexec-agent in $AR has no --no-fork-server (both flavors need it)"
# the agents' ABI must match the flavor's
fabi=$(file -b $S/opt/qubes/bin/qrexec-agent | sed -n 's/.*for FreeBSD \([0-9]*\)\..*/\1/p')
[ "FreeBSD:$fabi:amd64" = "$ABI" ] || die "agents in $AR are for FreeBSD $fabi, flavor $FL wants $ABI"
if [ $FL = opnsense ]; then
	# full OPNsense package: the C qubes-vmexec (same ABI), and private copies of what the agents and bash need
	# from /usr/local/lib (xen-tools 4.21 as the agents were built against, bash's libraries) in /opt/qubes/lib;
	# the agents' RUNPATH already starts with /opt/qubes/lib, and ldconfig-qubes adds it for bash.
	cc -O2 -g0 -Wall -Wextra -Werror -fstack-protector-strong -fPIE -pie -D_FORTIFY_SOURCE=2 \
	    -o $S/opt/qubes/bin/qubes-vmexec "$H/src/qubes-vmexec.c" || die "cc qubes-vmexec"
	strip $S/opt/qubes/bin/qubes-vmexec
	install -m 755 /usr/local/bin/bash $S/opt/qubes/bin/bash || die bash
	# 0.1.3.19: private xl + xenstore tools before the library pass, so their libraries come along
	bl_opn_stage_xl $S "${XL_TOOLS_ROOT:-/usr/local}" || die "private xl"
	# Build before ldd so the private libraries include the writer's dependencies.
	(cd "$REPO/guest/meminfo" && [ -s SHA256SUMS ] &&
	    awk 'NF!=2 || ($2!="meminfo-writer.c" && $2!="qubes_meminfo") || seen[$2]++ {exit 1} END {if(NR!=2) exit 1}' SHA256SUMS &&
	    while read -r want f || [ -n "$want$f" ]; do [ "$(sha256 -q "$f")" = "$want" ] || exit 1; done < SHA256SUMS) || die "guest/meminfo SHA256SUMS"
	cc -O2 -Wall -Wextra -Werror -I/usr/local/include -o $S/opt/qubes/bin/meminfo-writer "$REPO/guest/meminfo/meminfo-writer.c" \
	    -L/usr/local/lib -Wl,-rpath,/opt/qubes/lib:/usr/local/lib -lxenstore -lkvm || die "cc meminfo-writer"
	strip "$S/opt/qubes/bin/meminfo-writer" || die "strip meminfo-writer"
	: > "$W/dependencies"
	for x in "$S"/opt/qubes/bin/* "$S"/opt/qubes/lib/*.so*; do
		[ -L "$x" ] && continue
		case $(file -b "$x") in *ELF*) ;; *) continue ;; esac
		LD_LIBRARY_PATH=$S/opt/qubes/lib ldd -f '%p\n' "$x" >> "$W/dependencies" || die "ldd $x"
	done
	grep '^/usr/local/lib/' "$W/dependencies" > "$W/matches"; grc=$?
	[ "$grc" -lt 2 ] || die "private library search"
	sort -u "$W/matches" > "$W/privlibs" || die "private library list"
	[ -s $W/privlibs ] || die "no private libraries found"
	# Resolve dependencies to a fixed point. Never replace an agent library
	# with a host copy discovered through a different executable.
	while [ -s "$W/privlibs" ]; do
		: > "$W/nextlibs"
		while read -r l; do
			dest=$S/opt/qubes/lib/${l##*/}
			[ ! -e "$dest" ] || continue
			install -m 755 "$(realpath "$l")" "$dest" || die "lib $l"
			LD_LIBRARY_PATH=$S/opt/qubes/lib ldd -f '%p\n' "$dest" >> "$W/nextlibs" || die "ldd $l"
		done < "$W/privlibs"
		grep '^/usr/local/lib/' "$W/nextlibs" > "$W/matches"; grc=$?
		[ "$grc" -lt 2 ] || die "private library search"
		sort -u "$W/matches" > "$W/privlibs" || die "private library list"
	done
	sed -i '' 's#^exec /usr/local/bin/bash$#exec /opt/qubes/bin/bash#' $S/etc/qubes-rpc/qubes.VMShell $S/etc/qubes-rpc/qubes.VMRootShell
	grep -q '^exec /opt/qubes/bin/bash$' $S/etc/qubes-rpc/qubes.VMShell || die "VMShell bash path"
	echo "private libraries: $(ls $S/opt/qubes/lib | grep -vcE '^(libqrexec-utils|libqubesdb|libvchan-xen|libxenvchan)')"
fi
fi

# 2d'. USB attach (0.1.4.5): qvhci.ko (a software USB host controller, /dev/qvhci) built from src/usb against
#     QVHCI_SYSDIR (the target's kernel sources: FreeBSD 15.1 release <opnsense-src>/sys by default; OPNsense:
#     the opnsense/src sys tree), qvhci-import (the USBIP bridge on the qrexec stream) and qubes.USBAttach /
#     USBDetach (files/); loaded at boot by /boot/loader.conf.d/qubes-qvhci.conf; advertised only where it loads
if [ "$AR" != none ]; then
	bl_xenvchan_check "$S/opt/qubes/lib/libxenvchan.so.4.21" "$XVMODE" >/dev/null || die "staged XENVCHAN pin"
	QS=$(bl_qvhci_sysdir) || die "QVHCI_SYSDIR"
fi
if [ "$AR" != none ] && [ "$QS" != none ]; then
	mkdir -p $W/usb && cp $H/src/usb/qvhci.c $H/src/usb/qvhci.h $H/src/usb/Makefile $W/usb/ || die "usb sources"
	( cd $W/usb && make SYSDIR=$QS > $W/usb/kmod.log 2>&1 ) || { tail -5 $W/usb/kmod.log; die "qvhci.ko"; }
	mkdir -p $S/boot/modules && install -m 555 $W/usb/qvhci.ko $S/boot/modules/qvhci.ko || die "install qvhci.ko"
	cc -O2 -Wall -Wextra -fstack-protector-strong -fPIE -pie -D_FORTIFY_SOURCE=2 -I$H/src/usb \
	    -o $S/opt/qubes/libexec/qvhci-import $H/src/usb/qvhci-import.c || die "cc qvhci-import"
	strip $S/opt/qubes/libexec/qvhci-import
	echo "qvhci.ko: $(sha256 -q $S/boot/modules/qvhci.ko | cut -c1-8) for $(sed -n 's/^#define __FreeBSD_version \([0-9]*\).*/\1/p' $QS/sys/param.h) ($QS)"
else
	[ "$AR" = none ] || echo "qvhci.ko: left out (QVHCI=0): no USB attach"
	rm -f $S/etc/qubes-rpc/qubes.USBAttach $S/etc/qubes-rpc/qubes.USBDetach $S/boot/loader.conf.d/qubes-qvhci.conf
fi
# 2c. the audio agent (FreeBSD only; OPNsense, a firewall appliance, gets none): AUDIO=dir of the audio builds
#     (the FreeBSD 15.1 build host <audio-dir>), checked against the hashes of freebsd audio-agent 123c1521;
#     0.1.4: virtual_oss is the sndio build cffb3334 (audio-agent 08c54b9a, -DHAVE_SNDIO in CFLAGS; 480df5fd before
#     could not open /dev/sndio/default)
audiopost=
# 0.1.3.1: the package's own rc.d scripts on by default (only rc.conf variables that are not set yet: an owner's
# NO is kept; including qubes_meminfo, where the writer runs only when dom0 gives the qube maxmem > 0). Without them qubes.WaitForRunningSystem never answers (qubes_ready) and the advertising leaves out
# the update services (their scripts honour the qvm-service switch only when enabled). Not started now.
rcdefaults=
# 0.1.3.4 (OPNsense): OPNsense runs EVERY file in rc.syshook.d/early and start, so a leftover copy of a Qubes hook
# (earlier images left 50-qubes.v1) runs the agent start twice: its pkill can kill the connecting agent
# and prevent qrexec startup cleanly until moved aside. Any *qubes*.* there (a dot: .v1, .orig, .bak, .pkgsave;
# ours have none) is moved to /var/backups/qubes-hooks-<time>/, not deleted.
# 0.1.4.14 (FreeBSD): the dhclient exit hook line (see the flavor copy above)
dhpost=; dhpre=
opnpost=
[ $FL = opnsense ] && opnpost='B="$R/var/backups/qubes-hooks-$(date +%Y%m%d%H%M%S)"
for f in "$R"/usr/local/etc/rc.syshook.d/early/*qubes*.* "$R"/usr/local/etc/rc.syshook.d/start/*qubes*.* "$R"/usr/local/etc/rc.syshook.d/newwanip/*qubes*.* "$R"/etc/qubes-rpc/*.pkgsave "$R"/etc/qubes/rpc-config/*.pkgsave; do
{ [ -f "$f" ] || [ -L "$f" ]; } || continue; mkdir -p "$B/$(basename $(dirname "$f"))" && mv "$f" "$B/$(basename $(dirname "$f"))/" && echo "qubes-vm-agent: moved the stray copy $f to $B (a hook copy runs at boot; an RPC copy is advertised)"
done
# 0.1.3.6: copies of our own agent files the image kept beside them (pkg 2.3.1 leaves NAME.pkgsave when it replaces
# an unowned file; earlier builds left NAME.v1 copies) go to the same backup; copies of files that are not ours stay
for f in "$R"/opt/qubes/bin/*.v1 "$R"/opt/qubes/bin/*.pkgsave "$R"/opt/qubes/lib/*.v1 "$R"/opt/qubes/lib/*.pkgsave "$R"/usr/local/bin/*.v1; do
[ -f "$f" ] || continue; b=${f%.v1}; b=${b%.pkgsave}; b=${b#"$R"}; b="/${b#/}"
case " OURS_AGENT_FILES " in *" $b "*) d="$B/$(dirname $b | tr / -)"; mkdir -p "$d" && mv "$f" "$d/" && echo "qubes-vm-agent: moved $f to $d (a copy of a file this package now owns)" ;; esac
done; true
'
if [ "$AR" = none ]; then
	rm -f $S/usr/local/etc/rc.d/qubes_meminfo $S/usr/local/etc/rc.syshook.d/start/55-qubes-meminfo
fi

# 2d. 0.1.3.2: an image's own qrexec-fork-server (unowned, from the image build) is removed; pkg removes 0.1.3.1's
#     itself. A running one (none should: qubes_agent stops it at start) is stopped when installing into the live system
#     (pkg add sets PKG_ROOTDIR=/ there; only pkg -r ROOT points elsewhere).
# 0.1.4.6: over an image, pkg leaves NAME.pkgsave beside the RPC files it replaces (VMShell, VMRootShell, VMExec):
# moved to /var/backups/qubes-rpc-<time>/, as the OPNsense flavor does with its hooks (10-qubes-agent-rpc.sh also
# skips such names now)
rpcpost='B="$R/var/backups/qubes-rpc-$(date +%Y%m%d%H%M%S)"
for f in "$R"/etc/qubes-rpc/*.pkgsave "$R"/etc/qubes/rpc-config/*.pkgsave "$R"/usr/local/etc/rc.d/qubes*.pkgsave "$R"/opt/qubes/bin/*.pkgsave "$R"/opt/qubes/sbin/*.pkgsave "$R"/opt/qubes/lib/python/*.pkgsave "$R"/opt/qubes/lib/python/qubesagent/*.pkgsave "$R"/etc/xen/scripts/vif-route-qubes.pkgsave "$R"/etc/inetd.conf.qubes-updates.pkgsave "$R"/usr/local/etc/pkg/repos/qubes-proxy.conf.pkgsave; do
{ [ -f "$f" ] || [ -L "$f" ]; } || continue; mkdir -p "$B/$(basename $(dirname "$f"))" && mv "$f" "$B/$(basename $(dirname "$f"))/" && echo "qubes-vm-agent: moved $f to $B (a copy pkg kept)"
done; true
'
forkpost=
[ "$AR" != none ] && forkpost='f="${R%/}/opt/qubes/bin/qrexec-fork-server"
if [ -e "$f" ] || [ -L "$f" ]; then rm -f "$f"; echo "qubes-vm-agent: removed $f (model A: no fork server)"; fi
case "$R" in ""|/) pkill -U 0 -x qrexec-fork-server 2>/dev/null && echo "qubes-vm-agent: stopped a running qrexec-fork-server" ;; esac; true
'
# 0.1.4.7 / OPNsense 0.1.3.10: the advertising after every install or upgrade, by the package itself (on the live
# system only; in the background, qubes-readvertise waits for the qrexec agent at most 60 s; also once per boot:
# rc.d qubes_readvertise / start hook 61-qubes-readvertise)
readvpost='case "$R" in ""|/) [ -x /opt/qubes/libexec/qubes-readvertise ] && daemon -f /opt/qubes/libexec/qubes-readvertise 60 && echo "qubes-vm-agent: advertising to dom0 in the background (/var/log/qubes/qubes-readvertise.log)";; esac; true
'
# FreeBSD pkg 2.9 reaps background processes started by post-install, so qubes-update-run runs qubes-readvertise after pkg
# exits, and rc.d qubes_readvertise runs at boot. OPNsense (pkg 2.3.1) keeps install-time readvertise.
[ $FL = opnsense ] || readvpost=
# 3. deps: versions as registered in AGENTS_ROOT (the agents were built and tested against them)
deps=; pre=
[ "$AR" = none ] && pre='  pre-install: <<EOS
[ -x "${PKG_ROOTDIR:-}/opt/qubes/bin/qrexec-agent" ] || { echo "needs the Qubes agents in /opt/qubes"; exit 1; }
EOS
'
ours_agent=$(cd $S && find opt/qubes/bin opt/qubes/lib usr/local/bin \( -type f -o -type l \) 2>/dev/null | sed 's|^|/|' | sort | tr '\n' ' ')
opnpost=$(printf '%s' "$opnpost" | sed "s|OURS_AGENT_FILES|$ours_agent|")
# 4. manifest and plist
cat > $W/+MANIFEST <<EOM
name: "$NAME"
version: "$VER"
origin: "sysutils/qubes-vm-agent"
comment: "Qubes OS VM agents and scripts for BSD qubes"
desc: <<EOD
Qubes OS guest side for $FL qubes: qrexec agent and client, qubesdb daemon and tools (vchan over libxenvchan),
the RPC services (VMShell, VMRootShell, VMExec, VMRootExec, WaitForRunningSystem, WaitForNetworkUplink,
PostInstall, InstallUpdatesGUI), feature advertising (qvm-features-request, /etc/qubes/post-install.d) and the
update path (update check, updates proxy forwarder, native update runner for qubes-vm-update).
Built from source with qubes-bsd-guests (pkg/qubes-vm-agent); not an upstream Qubes package.
EOD
maintainer: "qubes-bsd-guests@users.noreply.invalid"
www: "https://www.qubes-os.org/"
abi: "$ABI"
arch: "$ARCH"
prefix: "/"
licenselogic: "single"
licenses: [ "GPLv2+" ]
deps: {
$deps}
scripts: {
$pre  post-install: <<EOS
R="\${PKG_ROOTDIR:-}"
mkdir -p "\$R/var/log/qubes" "\$R/var/run/qubes"
grep -qE '^qubes-updates-proxy[[:space:]]+8082/tcp' "\$R/etc/services" || printf 'qubes-updates-proxy\t8082/tcp\t\t\t# Qubes updates proxy forwarder (template model)\n' >> "\$R/etc/services"
[ -e "\$R/usr/bin/python3" ] || [ -L "\$R/usr/bin/python3" ] || ln -s /opt/qubes/libexec/vmupdate-python3 "\$R/usr/bin/python3"
${audiopost}${rcdefaults}${forkpost}${opnpost}${rpcpost}${readvpost}${dhpost}
EOS
  pre-deinstall: <<EOS
R="\${PKG_ROOTDIR:-}"
[ "\$(readlink "\$R/usr/bin/python3" 2>/dev/null)" = /opt/qubes/libexec/vmupdate-python3 ] && rm -f "\$R/usr/bin/python3"
${dhpre}exit 0
EOS
}
EOM
# 0.1.4.3: no file group or world writable (the builder checkout's umask 002 gave 0664, so a wheel user could swap
# the repo key); the repo key and the repo config are 0444 root:wheel (plist owner is root,wheel for every file)
chmod -R go-w $S || die "chmod go-w"
# 0.1.4.16: LAB_REPO=0 / INCLUDE_LAB_REPO=0 leaves any extra repository key and repo config out of the package
# (the file-list guard is told via KEEP_OUT)
if ! bl_lab_repo_on; then
	for f in $(bl_lab_repo_files); do rm -f "$S$f" || die "remove $f"; KEEP_OUT="${KEEP_OUT:-} $f"; done
	echo "extra repository: left out (LAB_REPO=0)"
else
	for f in $(bl_lab_repo_files); do [ -s "$S$f" ] || die "missing $f"; done
fi
# 0.1.4.4 / OPNsense 0.1.3.8 (MODES555=1): set files read-only (execute bit -> 0555, else 0444)
if [ "${MODES555:-0}" = 1 ]; then
	find $S -type f \( -perm -100 -o -perm -010 -o -perm -001 \) -exec chmod 555 {} + || die "chmod 555"
	find $S -type f ! \( -perm -100 -o -perm -010 -o -perm -001 \) -exec chmod 444 {} + || die "chmod 444"
fi
[ -f $S/usr/local/share/qubes/doas.conf.qubes ] && { chmod 644 $S/usr/local/share/qubes/doas.conf.qubes || die "doas.conf.qubes 0644"; }   # 0.1.4.7: reference copy 0644
for f in usr/local/etc/pkg/keys/qubes-extra-repo.pub usr/local/etc/pkg/repos/qubes.conf; do
	[ -f $S/$f ] || continue; chmod 444 $S/$f || die "chmod 444 $f"
done
bad=$(find $S \( -type f -o -type d \) \( -perm -002 -o -perm -020 \) | sed "s|^$S||"); [ -z "$bad" ] || die "group/world writable: $bad"
[ ! -f $S/usr/local/etc/pkg/repos/qubes.conf ] || [ "$(stat -f %Lp $S/usr/local/etc/pkg/repos/qubes.conf)" = 444 ] || die "repos/qubes.conf not 0444"
[ ! -f $S/usr/local/etc/pkg/keys/qubes-extra-repo.pub ] || [ "$(stat -f %Lp $S/usr/local/etc/pkg/keys/qubes-extra-repo.pub)" = 444 ] || die "repo key not 0444"
( cd $S && find . \( -type f -o -type l \) | sed 's|^\.||' | sort ) > $W/files
: > $W/plist
while read -r f; do
	if [ -L "$S$f" ]; then echo "$f"
	else m=$(stat -f %Lp "$S$f"); echo "@(root,wheel,$m) $f"; fi
done < $W/files > $W/plist
echo "@dir(root,wheel,0755) /etc/qubes/post-install.d" >> $W/plist
mkdir -p $S/etc/qubes/vmshell.d && chmod 755 $S/etc/qubes/vmshell.d; echo "@dir(root,wheel,0755) /etc/qubes/vmshell.d" >> $W/plist   # 0.1.4.5: drop-ins for VMShell/VMExec (empty here)
pkg create -M $W/+MANIFEST -p $W/plist -r $S -o "$OUT" || die "pkg create"
P=$OUT/$NAME-$VER.pkg
[ -f "$P" ] || die "no $P"
# OPNsense 26.7's pkg is 2.3.1: it cannot read pkg 2.9's per-file manifest objects and segfaults after extracting;
# the OPNsense package gets the plain manifest form (repo/legacy-manifest.sh)
if [ $FL = opnsense ] && [ "${LEGACY:-1}" = 1 ]; then lo=$(sh "$H/repo/legacy-manifest.sh" "$P") || { echo "$lo"; die legacy-manifest; }; echo "$lo" | tail -2; fi
cp "$W/+MANIFEST" "$OUT/$NAME-$VER.MANIFEST" && cp "$W/plist" "$OUT/$NAME-$VER.plist" || die metadata
(cd "$S" && find . -type f > "$W/check.raw" &&
    sort "$W/check.raw" > "$W/check.list" && [ -s "$W/check.list" ] &&
    while IFS= read -r path; do sha256 -r "$path" || exit 1; done < "$W/check.list") > "$OUT/$NAME-$VER.files.sha256" || die checksums
echo "files: $(wc -l < $W/files | tr -d ' '), ours: $(wc -l < $W/ours | tr -d ' ')"
# 2026-12-13: no file of the previous released package may go missing unnoticed (OpenBSD 0.1.6.12/0.1.6.13 lost the audio
# agent when AUDIO= was not set). Compare the file list against PREVPKG unless explicitly set to none
# (pkg query -F %Fp); an intended removal must be named in KEEP_OUT (absolute paths, space separated). A file swapped for
# another one with the same name (the 0.1.4.12 libxenvchan) is the pins' job (XENVCHAN, audio, F3 tree hashes above).
PREVPKG=${PREVPKG:?set PREVPKG or explicitly use none}; KEEP_OUT=${KEEP_OUT:-}
if [ "$PREVPKG" = none ]; then
	echo "file-list guard: skipped (PREVPKG=none)"; echo "mode guard: skipped (PREVPKG=none)"
	publish; exit 0
fi
[ -f "$PREVPKG" ] || die "PREVPKG $PREVPKG missing (the previous released package, for the file-list guard)"
pkg query -F "$PREVPKG" '%Fp' > $W/prev.raw || die "pkg query failed on $PREVPKG"
sort -u $W/prev.raw > $W/prev.list || die "sort $PREVPKG list"
pkg query -F "$P" '%Fp' > $W/new.raw || die "pkg query failed on $P"
sort -u $W/new.raw > $W/new.list || die "sort $P list"
[ -s "$W/prev.list" ] && [ -s "$W/new.list" ] || die "empty file list in file-list guard"
gone=$(comm -23 $W/prev.list $W/new.list | while read -r f; do case " $KEEP_OUT " in (*" $f "*) ;; (*) echo "$f" ;; esac; done)
[ -z "$gone" ] || die "files of $(basename $PREVPKG) missing from $(basename $P) (not in KEEP_OUT): $(echo $gone)"
echo "file-list guard: every file of $(basename $PREVPKG) is in $(basename $P) (added: $(comm -13 $W/prev.list $W/new.list | wc -l | tr -d ' '))"
# 2026-12-14: the same for modes (OPNsense 0.1.3.17 first build: two scripts copied to the builder without their exec bit
# went in as 644 where 0.1.3.15 had 555; the name list could not see it). Every file in both packages keeps its mode; an
# intended change is named in MODE_OK (absolute paths, space separated).
tar tvf "$PREVPKG" > $W/prev.tar 2>/dev/null || die "tar listing failed on $PREVPKG"
awk '$1 ~ /^-/ && $NF ~ /^\// {print $NF, $1}' $W/prev.tar | LC_ALL=C sort > $W/prev.modes
tar tvf "$P" > $W/new.tar 2>/dev/null || die "tar listing failed on $P"
awk '$1 ~ /^-/ && $NF ~ /^\// {print $NF, $1}' $W/new.tar | LC_ALL=C sort > $W/new.modes
[ -s "$W/prev.modes" ] && [ -s "$W/new.modes" ] || die "empty mode list in mode guard"
MODE_OK=${MODE_OK:-}
mchg=$(LC_ALL=C join $W/prev.modes $W/new.modes | awk '$2 != $3 {print $1 ":" $2 "->" $3}' | while read -r l; do case " $MODE_OK " in (*" ${l%%:*} "*) ;; (*) echo "$l" ;; esac; done)
[ -z "$mchg" ] || die "modes changed against $(basename $PREVPKG) (not in MODE_OK): $(echo $mchg)"
echo "mode guard: $(LC_ALL=C join $W/prev.modes $W/new.modes | wc -l | tr -d ' ') files of both packages keep their modes"
publish
