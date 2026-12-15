#!/bin/ksh
# build-pkg.sh OUTDIR [CODE_GUEST] [VMEXEC_PY]: build the OpenBSD qubes-vm-agent package with pkg_create (LAB,
# 2026-12-11). Runs in the OpenBSD build machine as root. The package holds what mkimg5.sh puts in the templates as the
# Qubes agent layer, plus the advertising and update-path pieces of this branch:
#   agents from this builder's base (as mkimg5.sh takes them): qubesdb-daemon, qubes-sync-time,
#     qrexec-agent, qrexec-client-vm, qubesdb-cmd (+6 links), qubes.SetDateTime (0.1.6.9, r18 M2: qubes-supervise is
#     ours in files/, v1.3 with --no-fork-server; qrexec-fork-server is no longer shipped: nothing started it);
#   CODE_GUEST/svc (code-git openbsd a70d341, checked against svc/SHA256SUMS): VMExec, VMRootExec (+ rpc-config),
#     WaitForRunningSystem, WaitForNetworkUplink, qubes-vmexec; vmexec.py (upstream v4.3.48, pinned by hash);
#   files/: qubes.PostInstall, post-install.d, qvm-features-request, qubes.InstallUpdatesGUI, the update scripts,
#     rc.d qubes_update_check, marker-vm.
# Not in the package (left to the image script): rc.local, root's crontab, /rw scripts, the netvm side, qfile-unpacker.
# 0.1.6.10: Salt's openbsd-qube files byte-identical (user_salt v4.650 openbsd-qube/files/rw): qubes-set-timezone b1de78f2
# (root:bin 555), /etc/inetd.conf.qubes-updates 4c08c6ee (644; rc.local still starts inetd with it: no inetd.conf edit),
# qubes.Filecopy 44b60d1d and qubes.ResizeDisk 1cfa3670 (755). A separate version after 0.1.6.9 because the runner that
# upgrades is the installed one: 0.1.6.9's pre-adopt moves Salt's unowned copies aside; 0.1.6.8's would stop on them.
# 0.1.6.12 (2026-12-13): 0.1.6.11 + r06 F3 tree v3 (qubes-user-iconupdater, dom0 qubes.WindowIconUpdater, and its
# doas.conf.qubes line), after bench dev-or-r06f3-icon passed 12/0.
# 0.1.6.13: qubes-user-calls-setup (doas for user calls in GUI app qubes with the
# qubes-user-doas service on, never netvms or templates), run by qubes-late-start; doas.conf.qubes v3 unchanged.
# 0.1.6.14 (2026-12-13): the 0.1.6.13 tree with the audio agent back (AUDIO mandatory) and the file-list guard against
# the previous release. 0.1.6.13 stays a test-only scratch name (two scratch builds without the audio agent); never released.
# 0.1.6.15 (write-ahead, no cut): + the networking thread's net-qube and disk files (see the modes block), qubes-rw-setup
# 48283a9f (networking 17b35f9: v3 + root-trim flag + boot-time /rw fstrim), guards on qubes.UpdatesProxy and the firewall agent start.
# 0.1.6.17 (release scrub, 2026-12-14): no signing key and no repo config naming one in the package (PKG_KEY switch
# below), a neutral COMMENT, DESCR and MAINTAINER, build-lab names out of the shipped comments, qubes-setup-network v9,
# and the leak guard (../release/leak-guard.sh) on the built package.
# 0.1.6.18 (2026-12-14): 0.1.6.17 with COMMENTS ONLY scrubbed (../release/scrub-comments.py on files/; the base agents'
# scripts and the r06-f3 tree through overlay-0618/), one log message (qubes-xnb-net: no tracker
# id); no code change. The pins above follow the scrubbed files. REUSE_BIN=<0.1.6.17 package>: every ELF file in the stage is
# taken byte for byte from that package (the compiled helpers differ per build: retguard), after the same sources were pinned.
# 0.1.6.19 (2026-12-14): 0.1.6.18 + doas.conf.qubes v4 (af6605b4: line 3's comment without its review/tracker reference;
# line 1, the marker, unchanged) through overlay-0618/, and its v3 (412579d0) added to qubes-user-calls-setup's KNOWN list
# (a hash constant), so a doas.conf a 0.1.6.13-0.1.6.18 package installed stays "ours" by hash as well as by the marker.
# 0.1.6.20 (2026-12-14, tester feedback): user-level doas ON by default in GUI app qubes: qubes-user-calls-setup treats an
# absent qubes-user-doas service as on (explicit off still off; templates, net qubes and GUI-off qubes stay off).
# Last line: BUILD-PKG OK <file> <sha256> or BUILD-PKG FAIL <why>.
set -u
export TZ=UTC   # 0.1.6.17: any time stamp a build step writes is UTC
OUT=${1:?usage: build-pkg.sh OUTDIR [CODE_GUEST] [VMEXEC_PY]}
CG=${2:-/build/code/openbsd@a70d341/guest}; VP=${3:-/build/k5/in/vmexec.py}
H=$(cd "$(dirname "$0")" && pwd); VER=$(cat $H/VERSION); NAME=qubes-vm-agent-$VER
die() { echo "BUILD-PKG FAIL: $*"; exit 1; }
[ "$(sha256 -q $VP)" = de491f0173b977ff63d612c5035e352de01c06e2a96b39336f71f39f0a5ee544 ] || die "vmexec.py pin"
(cd $CG/svc && while read h f; do [ -f $f ] || continue; [ "$(sha256 -q $f)" = "$h" ] || exit 1; done < SHA256SUMS) || die "svc SHA256SUMS"
S=$(mktemp -d /tmp/qva-stage.XXXXXX) || die mktemp; W=$(mktemp -d /tmp/qva-work.XXXXXX) || die mktemp
trap 'rm -rf $S $W' EXIT
mkdir -p $OUT || die outdir
(cd $H/files && tar cf - .) | (cd $S && tar xpf -) || die "copy files"
mkdir -p $S/usr/local/sbin $S/usr/local/libexec/qubes $S/usr/local/bin $S/etc/qubes-rpc $S/etc/qubes/rpc-config
for f in /usr/local/sbin/qubesdb-daemon /usr/local/sbin/qubes-sync-time \
         /usr/local/libexec/qubes/qrexec-agent \
         /usr/local/bin/qrexec-client-vm /usr/local/bin/qubesdb-cmd /etc/qubes-rpc/qubes.SetDateTime; do   # 0.1.6.5: qubes.VMShell is ours (files/, vmshell.d)
	install -m 755 $f $S$f || die "agent $f"
done
for t in read write rm multiread list watch; do ln -sf qubesdb-cmd $S/usr/local/bin/qubesdb-$t; done
# 0.1.6.5: qubes.VMExec/VMRootExec are ours (files/: the vmshell.d drop-ins, QREXEC_SERVICE_ARGUMENT), the decoder stays
# svc's qubes-vmexec (upstream vmexec.py)
install -m 755 $CG/svc/qubes.WaitForRunningSystem $CG/svc/qubes.WaitForNetworkUplink $S/etc/qubes-rpc/ || die svc
# 0.1.6.5: USB attach (r13c): qvhci-import, the bridge between qrexec and /dev/qvhci (qvhci(4) is in the kernel
# package qubes-vm-kernel-xen 8.0.35.2+, which this package depends on); the services are in files/
cc -O2 -Wall -Wextra -pthread -I$H/src/usb -o $S/usr/local/libexec/qubes/qvhci-import $H/src/usb/qvhci-import.c || die "cc qvhci-import"
strip $S/usr/local/libexec/qubes/qvhci-import
mkdir -p $S/etc/qubes/vmshell.d && chmod 755 $S/etc/qubes/vmshell.d
chmod 555 $S/usr/local/sbin/qubes-rw-setup || die "qubes-rw-setup mode"
[ "$(sha256 -q $S/usr/local/sbin/qubes-rw-setup)" = 6322b907686b4a3cbbd302915de8137e3e4a5c565d68fadf9acf484d79ec7b4a ] || die "qubes-rw-setup is not 6322b907"   # 0.1.6.15 pin: networking net/obsd-pvh-next 17b35f9 guest/rw/qubes-rw-setup = v3 d41bb6fa + 5 lines (template root-trim flag, /rw fstrim)
chmod 755 $S/usr/local/libexec/qubes/qubes-preadopt $S/usr/local/sbin/qubes-supervise || die "qubes-preadopt/supervise mode"
chmod 555 $S/usr/local/libexec/qubes/qubes-user-calls-setup || die "qubes-user-calls-setup mode"   # 0.1.6.13
# 0.1.6.15: the networking thread's OpenBSD files (net/obsd-pvh-next 7ad20c7), each acting only in its role:
#   qubes-xnb-net (netvm: exits without /qubes-netvm-gateway; starts the firewall agent only when upstream's
#   qubesagent/firewall.py is there, and the updates proxy only with the service qubes-updates-proxy on),
#   qubes-uplink (sys-net: exits when the qube has a netvm or no card), qubes-ipv6-privacy and qubes-wifi-mac (called by
#   qubes-uplink), qubes-setup-network (client networking: exits without xnf0 or /qubes-ip), qubes-firewall-pf (run by
#   qubes-xnb-net), qubes-updates-proxy + qubes.UpdatesProxy (refuses unless the service is on), qubes-fstrim (run by
#   qubes-rw-setup on the unmounted /rw). The rc.local / /etc/rc hooks that start them stay image steps.
cc -O2 -Wall -o $S/usr/local/sbin/qubes-fstrim $H/src/fstrim/qubes-fstrim.c || die "cc qubes-fstrim"
strip $S/usr/local/sbin/qubes-fstrim
chmod 755 $S/usr/local/lib/qubes-agent/qubes-firewall-pf || die "firewall-pf mode"
chmod 555 $S/usr/local/sbin/qubes-fstrim $S/usr/local/sbin/qubes-ipv6-privacy $S/usr/local/sbin/qubes-wifi-mac \
    $S/usr/local/sbin/qubes-xnb-net $S/usr/local/sbin/qubes-uplink $S/usr/local/sbin/qubes-setup-network \
    $S/usr/local/libexec/qubes/qubes-updates-proxy $S/etc/qubes-rpc/qubes.UpdatesProxy || die "networking modes"
chmod 444 $S/etc/qubes/rpc-config/qubes.UpdatesProxy || die "UpdatesProxy rpc-config mode"
# 0.1.6.15b (networking 2026-12-14): the firewall agent itself, so the packaged path is the one the bench firewall rows
# passed with: upstream qubes-core-agent-linux release4.3 e1cf5585 qubesagent/firewall.py unmodified (1c7f00bc, as the
# FreeBSD package ships it), an empty qubesagent/__init__.py, and the qubesdb stand-in (17b35f9 guest/qubesdb.py with
# /root/qa/bin -> /usr/local/bin, as the image builder does). qubes-xnb-net starts qubes-firewall-pf in the net-qube role
# only, and stays on its v2 rules if these are missing. All four pinned (networking, 2026-12-14); the .py files 644
# root:wheel, qubes-firewall-pf 755 (networking's choice for a library-dir executable). qubes-wifi-join is NOT in
# 0.1.6.15 (networking moves its passphrase off the ifconfig command line first).
# 0.1.6.15 c (networking security fix, net/obsd-pvh-next f74afba): qubes-wifi-mac v3 takes the network name on stdin and
# hashes with ksh's print (v2 had the name as an argument and ran /usr/bin/printf with the MAC secret), and the matching
# qubes-uplink that pipes the name to it
# 0.1.6.15 (networking net/obsd-pvh-next 97c5903, the 0615a gate v3.1 chain fault): qubes-setup-network v8 (e60f61fe there;
# here with /root/qa/bin -> /usr/local/bin as the image builder does: d55573d3) makes the gateway a permanent ARP entry
# with qubes-gw-arp (one routing-socket call; v1-v7's "arp -s ... permanent" after "route add -link" failed with "File
# exists"), falling back to the old way with a log line. The helper is pinned by its source (retguard changes the binary).
# 0.1.6.16 (networking net/obsd-pvh-next c965b36): qubes-setup-network v8.1 (31ae8b77 there; here with /usr/local/bin: 93ddb3de)
# 0.1.6.17 (networking net/obsd-pvh-next b7d5a01): v9 (3437bbc8 there: ra6_pf leaves a net qube's pf to qubes-xnb-net; an
# uplink re-attach no longer replaces its ruleset); here with /usr/local/bin and build-lab names out of the comments: 847cfcd2
[ "$(sha256 -q $S/usr/local/sbin/qubes-setup-network)" = 61658b187ca49a628965296bf321fc443cce72923da1b953e742d802fc3759d9 ] || die "qubes-setup-network is not v9 61658b18"
[ "$(sha256 -q $H/src/net/qubes-gw-arp.c)" = abb78c94de882de513898312d83d384f92b385140d240e7a232d7be7037bfd9e ] || die "qubes-gw-arp.c is not abb78c94"
cc -O2 -o $S/usr/local/sbin/qubes-gw-arp $H/src/net/qubes-gw-arp.c || die "cc qubes-gw-arp"
# 0.1.6.15 (networking net/obsd-pvh-next a263ac4, proxy-ARP v2): xnb-proxyarp v2 (source ee2fe87d, here 536d0778: its first comment line without the lab reference; permanent entry, the
# caller's routing table, a stale entry replaced; the image's unowned v1 copy is moved aside by pre-adopt) and qubes-xnb-net
# v6.10 (d566b373 there, + our firewall.py guard here: 111d72fa; logs each failed proxy-ARP add once)
[ "$(sha256 -q $H/src/net/xnb-proxyarp.c)" = 536d07786c5ade861a8f18e5348e327dc0485b8b6953fdcdf921fdde62a0c43d ] || die "xnb-proxyarp.c is not v2 536d0778"
cc -O2 -o $S/usr/local/sbin/xnb-proxyarp $H/src/net/xnb-proxyarp.c || die "cc xnb-proxyarp"
strip $S/usr/local/sbin/xnb-proxyarp; chmod 555 $S/usr/local/sbin/xnb-proxyarp || die "xnb-proxyarp mode"
# 0.1.6.16 (c965b36): qubes-xnb-net v6.11 (8abc935f there: the gateway on vether127 when this qube has no netvm of its own,
# not lo1: proxy ARP never reached a loopback-held gateway) + our firewall.py guard: b2febfa9
# 0.1.6.17: the same code, build-lab names out of two comments: 229470ac
[ "$(sha256 -q $S/usr/local/sbin/qubes-xnb-net)" = b1e5d1de34894edc912638cde7277c78ccd25a37fbb99db8ea86d9336a03b34a ] || die "qubes-xnb-net is not v6.11+guard b1e5d1de"
strip $S/usr/local/sbin/qubes-gw-arp; chmod 555 $S/usr/local/sbin/qubes-gw-arp || die "qubes-gw-arp mode"
[ "$(sha256 -q $S/usr/local/sbin/qubes-wifi-mac)" = 2cf19ed019ca761ff496251f1b20ecc7cb617caf6ef3cd638c295e08b0b0f556 ] || die "qubes-wifi-mac is not v3 2cf19ed0"
# 0.1.6.15 (2026-12-14, networking a92573f): qubes-uplink v2: a Wi-Fi card's hostname.<card> is read with ksh builtins and
# its name and wpakey go to qubes-wifi-key on stdin (netstart put wpakey on ifconfig's command line); without the helper
# it refuses Wi-Fi. Two scratch variants, neither cut: QUBES_WIFI_KEY=yes (A) builds the helper in (lab/wifi-key-reserve
# 7dc8fea, source 9295b051), for when the real-card test passes; anything else (B, the default) leaves it out.
[ "$(sha256 -q $S/usr/local/sbin/qubes-uplink)" = 9f991fa9be2ed6042941a0469f3ecfc89798314c877671381247e1dd1d263642 ] || die "qubes-uplink is not v2 a92573f 9f991fa9"
if [ "${QUBES_WIFI_KEY:-no}" = yes ]; then
	[ "$(sha256 -q $H/src/wifi/qubes-wifi-key.c)" = 9295b0515b77d5478046cd2d2e53e244e0649632c8258f6d828d5dee85535c54 ] || die "qubes-wifi-key.c is not 9295b051"
	cc -O2 -Wall -Wextra -o $S/usr/local/sbin/qubes-wifi-key $H/src/wifi/qubes-wifi-key.c -lutil || die "cc qubes-wifi-key"
	strip $S/usr/local/sbin/qubes-wifi-key; chmod 555 $S/usr/local/sbin/qubes-wifi-key || die "qubes-wifi-key mode"
	# qubes-wifi-join (networking 5b79685 = lab/wifi-key-reserve fixture 2b6b241b): sys-net only, name and key on stdin to
	# qubes-wifi-key; covered with the helper by the real-card test dev-or-nxwifi-obsd-1 (5/0)
	[ "$(sha256 -q $S/usr/local/sbin/qubes-wifi-join)" = 2b6b241b2d313073881584a63c77c9ce2a96edcdbe224db8a53ae49bdb93a321 ] || die "qubes-wifi-join is not 2b6b241b"
	chmod 555 $S/usr/local/sbin/qubes-wifi-join || die "qubes-wifi-join mode"
	echo "variant A: qubes-wifi-key and qubes-wifi-join built in"
else rm -f $S/usr/local/sbin/qubes-wifi-join; echo "variant B: no qubes-wifi-key, no qubes-wifi-join (qubes-uplink refuses Wi-Fi)"; fi
[ "$(sha256 -q $S/usr/local/lib/qubes-agent/qubes-firewall-pf)" = 91d148365c457452364c9b3eddc38962d006d9a093cd2302d229c99db3e7afec ] || die "qubes-firewall-pf is not v2 91d14836"
[ "$(sha256 -q $S/usr/local/lib/qubes-agent/qubesagent/firewall.py)" = 1c7f00bc60cbb5b6d240e46fa70815665607ccc0cb4e8f8f96eb90005c75396d ] || die "firewall.py is not upstream e1cf5585 1c7f00bc"
[ "$(sha256 -q $S/usr/local/lib/qubes-agent/qubesdb.py)" = 85af6dd846eb08a32f648bb5d8be4b713f7911db8733b888b8b34c4dfe10834c ] || die "qubesdb.py is not 85af6dd8"
[ -f $S/usr/local/lib/qubes-agent/qubesagent/__init__.py ] && [ ! -s $S/usr/local/lib/qubes-agent/qubesagent/__init__.py ] || die "qubesagent/__init__.py"
chmod 644 $S/usr/local/lib/qubes-agent/qubesagent/firewall.py $S/usr/local/lib/qubes-agent/qubesagent/__init__.py $S/usr/local/lib/qubes-agent/qubesdb.py || die "firewall agent modes"
chmod 755 $S/usr/local/lib/qubes-agent $S/usr/local/lib/qubes-agent/qubesagent || die "qubes-agent dir modes"
# 0.1.6.10: Salt's files, byte-identical and in Salt's modes (Salt then only checks them)
chmod 555 $S/usr/local/sbin/qubes-set-timezone && chmod 755 $S/etc/qubes-rpc/qubes.Filecopy $S/etc/qubes-rpc/qubes.ResizeDisk && chmod 644 $S/etc/inetd.conf.qubes-updates || die "Salt files modes"
for x in usr/local/sbin/qubes-set-timezone:3ff2a7d1 etc/inetd.conf.qubes-updates:a903fb81 etc/qubes-rpc/qubes.Filecopy:d5d83c0f etc/qubes-rpc/qubes.ResizeDisk:3cb207a3; do
	[ "$(sha256 -q $S/${x%:*} | cut -c1-8)" = ${x#*:} ] || die "Salt file ${x%:*} not ${x#*:}"
done   # 0.1.6.9: the runner's pre-adopt step
chmod 555 $S/usr/local/sbin/qubes-sync-time || die "qubes-sync-time mode"   # 0.1.6.6: 0555 as the image has it (r12 clock)   # 0.1.6.5: as gui10c and the image (root:bin 0555)
install -m 644 $CG/svc/qubes.VMRootExec.config $S/etc/qubes/rpc-config/qubes.VMRootExec || die rpc-config
install -m 555 $CG/svc/qubes-vmexec $S/usr/local/bin/qubes-vmexec || die qubes-vmexec
install -m 444 $VP $S/usr/local/libexec/qubes/vmexec.py || die vmexec.py
# the audio agent (AUDIO=dir of the build machine's audio builds, /build/audio), checked against code-git openbsd
# audio-agent 4b5336fe: agent v3.4 (static libvchan-xen/libqubesdb) and rc.d qubes_audio (-f qubes/mic)
# 0.1.6.13 release (2026-12-13): AUDIO is no longer optional. 0.1.6.12 and the 0.1.6.13 scratch builds ran without it and
# left out qubes-audio-agent and rc.d qubes_audio (0.1.6.1-0.1.6.11 carried them); default /build/audio, checked below.
AUDIO=${AUDIO:-/build/audio}
[ -f $AUDIO/v34/out/obsd-qubes-audio-agent-v34 ] || die "AUDIO $AUDIO has no v34/out/obsd-qubes-audio-agent-v34"
if [ -n "${AUDIO:-}" ]; then
	[ "$(sha256 -q $AUDIO/v34/out/obsd-qubes-audio-agent-v34)" = e6d5ad81bc17ed6140aefc6a4111871361a1770d35c9594d033d664beedeaf1e ] || die "audio agent hash"
	[ "$(sha256 -q $AUDIO/v3/rc/openbsd/qubes_audio)" = cab3e68cb9f622d1b9cf3216958c572674051c4b19907e688ca40186c96b76a0 ] || die "audio rc hash"
	install -m 755 $AUDIO/v34/out/obsd-qubes-audio-agent-v34 $S/usr/local/libexec/qubes/qubes-audio-agent || die "audio agent"
	# next version (r18 L6): rc.d qubes_audio is ours (files/etc/rc.d, staged above): audio-agent's v3 cab3e68c with
	# the sndiod check limited to _sndio/root (pgrep -U _sndio,0); the AUDIO copy is still checked as its source
	chmod 555 $S/etc/rc.d/qubes_audio || die "audio rc mode"
	[ "$(sha256 -q $S/etc/rc.d/qubes_audio)" = b0974a59e273d80951dae93160d30e49858196fdad711e858f635351839d26be ] || die "audio rc (files/) hash"
fi
[ -x $S/usr/local/libexec/qubes/qubes-audio-agent ] && [ -x $S/etc/rc.d/qubes_audio ] || die "audio agent or rc.d qubes_audio missing from the package"
# 0.1.6.6: r06 F3/V1 user tools from the user-level qrexec thread (brain guest-bsd-r06-f3-build, 0d876b0): the staged
# tree F3TAR (default /build/r06-f3/o/r06-f3-openbsd.tar, pinned): qvm-copy (+ qvm-move, a hard link), qvm-open-in-vm
# (+ qvm-open-in-dvm, a hard link), qfile-agent, qopen-in-vm, qubes-fs-tree-check and the doas root wrappers
# qubes-user-filecopy/openinvm/openurl, 0555; doas.conf.qubes a 0644 reference copy only: the package never writes
# /etc/doas.conf (model A's doas rules stay the image's/owner's decision). F3TAR=none leaves them out.
F3TAR=${F3TAR:-/build/r06-f3/o/r06-f3-openbsd.tar}
if [ "$F3TAR" != none ]; then
	# tree v3 (2026-12-13, write-ahead, no VERSION bump): adds the fixed wrapper qubes-user-iconupdater (dom0
	# qubes.WindowIconUpdater, no arguments) and its doas.conf.qubes line, for the BSD GUI keeper's window icons
	[ "$(sha256 -q $F3TAR)" = 93b2ea75ac0b510f53aec352d2a7efdfa64708a9509cb3f13431e4347ff3544c ] || die "r06-f3 tree pin (93b2ea75: v3, inputs c362dc7d, iconupdater)"
	tar -xpf $F3TAR -C $S ./usr/local || die "r06-f3 tree"
	for f in bin/qvm-copy bin/qvm-move bin/qvm-open-in-vm bin/qvm-open-in-dvm libexec/qubes/qfile-agent libexec/qubes/qopen-in-vm \
	    libexec/qubes/qubes-fs-tree-check libexec/qubes/qubes-user-filecopy libexec/qubes/qubes-user-openinvm libexec/qubes/qubes-user-openurl libexec/qubes/qubes-user-iconupdater; do
		chmod 555 $S/usr/local/$f || die "r06-f3 $f"
	done
	chmod 644 $S/usr/local/share/qubes/doas.conf.qubes || die "doas.conf.qubes"
	# 0.1.6.9 (r18 L5, packaging's part; the tree stays pinned): the net-qube refusal also on the user path of qvm-copy
	# and qvm-open-in-vm, before qfile-agent or doas runs (the root wrappers still refuse on their own, fail-closed);
	# written in place (cat >), so the qvm-move / qvm-open-in-dvm hard links stay; and the doas reference says that
	# the package installs no doas.conf
	for f in bin/qvm-copy bin/qvm-open-in-vm; do
		awk 'done == 0 && /^set -u$/ { print; print "# qubes-vm-agent 0.1.6.9 (r18 L5): a normal user is refused here in a qube that provides network, as the"; print "# root wrappers refuse (they still check on their own, fail-closed)"; print "if [ \"$(id -u)\" -ne 0 ] && /usr/bin/timeout 3 /usr/local/bin/qubesdb-read /qubes-netvm-gateway >/dev/null 2>&1; then"; print "    echo \"${0##*/}: refused: this qube provides network (model A: no user calls on a netvm)\" >&2; exit 77"; print "fi"; done = 1; next } { print }' $S/usr/local/$f > $W/l5 && grep -q 'r18 L5' $W/l5 && cat $W/l5 > $S/usr/local/$f || die "L5 $f"
	done
	# 0.1.6.13: doas.conf.qubes ships as the tree's v3, unchanged (412579d0): qubes-user-calls-setup installs it as the
	# whole /etc/doas.conf, and the wrappers and the self-check compare against it (0.1.6.9-0.1.6.12 appended an L5 note)
	[ "$(sha256 -q $S/usr/local/share/qubes/doas.conf.qubes)" = 412579d0c67c00a4ae70ef2aca7ce24f8780dbebf9ee56d7a64d61716aed9dc1 ] || die "doas.conf.qubes is not v3 412579d0"
	[ "$(stat -f %i $S/usr/local/bin/qvm-copy)" = "$(stat -f %i $S/usr/local/bin/qvm-move)" ] && [ "$(stat -f %i $S/usr/local/bin/qvm-open-in-vm)" = "$(stat -f %i $S/usr/local/bin/qvm-open-in-dvm)" ] || die "r06-f3 hard links"
	[ ! -e $S/etc/doas.conf ] && [ ! -e $S/usr/local/etc/doas.conf ] || die "a doas.conf in the package"
fi
# 0.1.6.17 (release scrub): compiled agents taken from the builder carried their build directories (/build/agents,
# /build/audio, /build/r06-f3): debug info (gone with strip) and the source file names the code logs and asserts with
# (__FILE__). Every ELF file holding "/build/" is stripped and that prefix rewritten in place to "/qubes/" (same length:
# only those message strings change; no code, no offsets). Written back with cat so hard links and the inode stay.
for f in $(cd $S && grep -rlaF /build/ . | sed 's|^\./||'); do
	[ -L $S/$f ] && continue
	file -b $S/$f | grep -q '^ELF' || die "/build/ in non-ELF $f"
	cp -p $S/$f $W/el && strip $W/el && perl -0777 -pi -e 's{/build/}{/qubes/}g' $W/el && cat $W/el > $S/$f || die "path scrub $f"
	[ "$(grep -caF /build/ $S/$f)" = 0 ] || die "path scrub $f: /build/ left"
	echo "path scrub: $f"
done
rm -f $W/el
# 0.1.6.18: comments only, also in the files that come from outside files/ (the base agents' scripts, the r06-f3 tree):
# overlay-0618/ holds their scrubbed copies (made with ../release/scrub-comments.py on a workstation; the builder has no python),
# MANIFEST "<staged sha> <scrubbed sha> <path>": each staged file must be the pinned input, and is rewritten in place
OV=$H/overlay-0618; no=0
while read -r o n p; do
	[ "$(sha256 -q $S/$p)" = "$o" ] || die "overlay: staged $p is not the pinned input $(echo $o | cut -c1-8)"
	[ "$(sha256 -q $OV/$p)" = "$n" ] || die "overlay: $OV/$p is not $(echo $n | cut -c1-8)"
	cat $OV/$p > $S/$p || die "overlay $p"; no=$((no + 1))
done < $OV/MANIFEST
echo "comment overlay: $no files"
[ "$(sha256 -q $S/usr/local/share/qubes/doas.conf.qubes)" = af6605b42228035ac08f92cf24ee7cd3cf7f840964e0069b434e2ba36e5e86da ] || die "doas.conf.qubes is not v4 af6605b4"   # 0.1.6.19
[ "$(stat -f %i $S/usr/local/bin/qvm-copy)" = "$(stat -f %i $S/usr/local/bin/qvm-move)" ] || die "comment scrub broke the qvm-copy/qvm-move hard link"
# 0.1.6.18: REUSE_BIN=<the previous package>: its ELF files byte for byte (no new compile output in a comments-only release)
if [ -n "${REUSE_BIN:-}" ]; then
	[ -f "$REUSE_BIN" ] || die "REUSE_BIN $REUSE_BIN missing"
	mkdir -p $W/rb && tar xzf "$REUSE_BIN" -C $W/rb || die "REUSE_BIN unpack"
	nb=0; for f in $(cd $S && find . -type f | sed 's|^\./||'); do
		file -b $S/$f | grep -q '^ELF' || continue
		r=${f#usr/local/}; [ -f $W/rb/$r ] || die "REUSE_BIN has no $r"
		cat $W/rb/$r > $S/$f || die "REUSE_BIN $r"; nb=$((nb + 1))
	done
	echo "reuse-bin: $nb ELF files from $(basename $REUSE_BIN)"
fi
# 0.1.6.17 (release option a): the package ships no package-signing key; the tester installs the release key as
# /etc/signify/<name>-pkg.pub. Option b stays one switch away: PKG_KEY=/path/<name>-pkg.pub ships that public key in
# share/qubes/signify, and the install copies it into /etc/signify when absent (removed with the package if unchanged).
PKG_KEY=${PKG_KEY:-}; KN=
rm -rf $S/usr/local/share/qubes/signify
if [ -n "$PKG_KEY" ]; then
	KN=$(basename "$PKG_KEY"); case $KN in *-pkg.pub) ;; *) die "PKG_KEY $PKG_KEY: pkg_add only trusts keys named *-pkg.pub" ;; esac
	head -1 "$PKG_KEY" | grep -q '^untrusted comment: ' || die "PKG_KEY $PKG_KEY is not a signify public key"
	mkdir -p $S/usr/local/share/qubes/signify && cp "$PKG_KEY" $S/usr/local/share/qubes/signify/$KN || die "PKG_KEY copy"
fi
# 0.1.6.3: no file in the package is group or world writable (a checkout with umask 002 gave 0664), and a shipped repo
# key and the repo config example are 0444 root:wheel: a wheel user must not swap the key the updates are checked with
chmod -R go-w $S || die "chmod go-w"
chmod 444 $S/usr/local/share/examples/qubes/pkg-repo.conf ${KN:+$S/usr/local/share/qubes/signify/$KN} || die "chmod 444 key/conf"
bad=$(find $S \( -type f -o -type d \) -perm -002 -o \( -type f -o -type d \) -perm -020 | sed "s|^$S||"); [ -z "$bad" ] || die "group/world writable: $bad"
for f in usr/local/share/examples/qubes/pkg-repo.conf ${KN:+usr/local/share/qubes/signify/$KN}; do
	[ "$(stat -f %Lp $S/$f)" = 444 ] || die "$f not 0444"
done
# packing list: /usr/local relative to the prefix, then the files under /etc
{
	echo "@comment $NAME: Qubes OS VM agents and scripts for OpenBSD qubes"
	echo "@owner root"; echo "@group wheel"
	# 0.1.6.6 (r12 clock): pkg_delete runs @unexec in packing-list order as it deletes, so this one comes before the
	# files (qubes-time-cron is still there): the marked cron line out
	echo "@unexec [ -x /usr/local/libexec/qubes/qubes-time-cron ] && /usr/local/libexec/qubes/qubes-time-cron remove; true"
	(cd $S/usr/local && find . \( -type f -o -type l \) | sed 's|^\./||' | sort) | while read -r f; do
		# 0.1.6.4: group bin where the image (mkimg5.sh) and Salt (openbsd-qube/template.sls) have it: qubes-vmexec 555,
		# vmexec.py 444, root:bin; every other file root:wheel as in the image (test-0164 checks the whole table)
		case $f in bin/qubes-vmexec|libexec/qubes/vmexec.py|sbin/qubes-rw-setup|sbin/qubes-set-timezone) echo "@group bin"; g=1 ;; *) g= ;; esac   # 0.1.6.5: qubes-rw-setup root:bin as gui10c/the image install it
		if [ -L $S/usr/local/$f ]; then echo "$f"; else echo "@mode $(stat -f %Lp $S/usr/local/$f)"; echo "$f"; fi
		[ -n "$g" ] && echo "@group wheel"
		# the repo config: an example, installed once as /etc/qubes/pkg-repo.conf and kept when edited
		[ "$f" = share/examples/qubes/pkg-repo.conf ] && { echo "@mode"; echo "@sample /etc/qubes/"; echo "@mode 644"; echo "@sample /etc/qubes/pkg-repo.conf"; echo "@mode"; }
	done
	echo "@cwd /"
	(cd $S && find etc \( -type f -o -type l \) | sort) | while read -r f; do
		echo "@mode $(stat -f %Lp $S/$f)"; echo "$f"
	done
	# 0.1.6.5: /etc/qubes/vmshell.d, root 0755, empty (drop-ins of other packages, e.g. the GUI agent)
	echo "@mode 755"; echo "etc/qubes/vmshell.d/"
	echo "@mode"
	echo "@exec [ -e /usr/bin/python3 ] || ln -s /usr/local/libexec/qubes/vmupdate-python3 /usr/bin/python3"
	echo "@unexec [ \"\$(readlink /usr/bin/python3)\" = /usr/local/libexec/qubes/vmupdate-python3 ] && rm -f /usr/bin/python3; true"
	echo "@exec mkdir -p /var/log/qubes /var/run/qubes"
	# PKG_KEY only (option b): the shipped key copied into /etc/signify only when absent (a key put there first, as the
	# step to the signed repo needs it, is not a collision), made 0444 root:wheel; removed with the package only if unchanged
	if [ -n "$KN" ]; then
		echo "@exec [ -e /etc/signify/$KN ] || install -o root -g wheel -m 444 /usr/local/share/qubes/signify/$KN /etc/signify/"
		echo "@exec cmp -s /usr/local/share/qubes/signify/$KN /etc/signify/$KN && chown root:wheel /etc/signify/$KN && chmod 444 /etc/signify/$KN; true"
		echo "@unexec-delete cmp -s /usr/local/share/qubes/signify/$KN /etc/signify/$KN && rm -f /etc/signify/$KN; true"
	fi
	# 0.1.6.3: the repo config (an edited copy is kept) root:wheel, not group/world writable
	echo "@exec [ -e /etc/qubes/pkg-repo.conf ] && chown root:wheel /etc/qubes/pkg-repo.conf && chmod go-w /etc/qubes/pkg-repo.conf; true"
	# 0.1.6: services that need qubesdb start after it (rc.d qubes_late, qubes-late-setup); audio defaults move there
	echo "@exec /usr/local/libexec/qubes/qubes-late-setup"
	# 0.1.6.6 (r12 clock): root's cron line for qubes-sync-time, marked, added once; removed with the package (qubes-time-cron)
	echo "@exec /usr/local/libexec/qubes/qubes-time-cron add"
	# 0.1.6.7: the advertising after every install or upgrade, by the package itself, in the background (qubes-readvertise
	# waits at most 60 s for the qrexec agent; at boot qubes-late-start runs it again)
	echo "@exec (/usr/local/libexec/qubes/qubes-readvertise 60 >/dev/null 2>&1 &); true"
	echo "@unexec-delete rcctl disable qubes_late >/dev/null 2>&1; rm -f /var/db/qubes/audio-defaults /var/db/qubes/late-defaults; true"
} > $W/PLIST
cat > $W/DESCR <<EOD
Qubes OS guest side for OpenBSD qubes: qrexec agent and client, qubesdb daemon and tools, the RPC services
(VMShell, VMExec, VMRootExec, WaitForRunningSystem, WaitForNetworkUplink, SetDateTime, PostInstall,
InstallUpdatesGUI), feature advertising (qvm-features-request, /etc/qubes/post-install.d) and the update path
(syspatch + pkg_add -u runner for qubes-vm-update, update check through qubes.NotifyUpdates).
Built from the Qubes OpenBSD guest sources; not an official Qubes OS or OpenBSD package.
EOD
# 0.1.6.5: depends on our kernel with qvhci(4) (USB attach), qubes-vm-kernel-xen 8.0.35.2 or later
# 0.1.6.6: 8.0.35.3 or later (series 0032: the xengnt caps the GUI agent needs; 8.0.35.2 broke large GUI windows)
pyv=$(pkg_info -q 2>/dev/null | grep '^python-3' | head -1); [ -n "$pyv" ] || pyv=python-3.14.7p0
pkg_create -D COMMENT="Qubes OS VM agents and scripts for OpenBSD qubes" -D FULLPKGPATH=sysutils/qubes-vm-agent \
    -D HOMEPAGE=https://www.qubes-os.org/ -D MAINTAINER="qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>" -D FTP=no -D CDROM=no \
    -A amd64 -d $W/DESCR -f $W/PLIST -B $S -p /usr/local -P "lang/python/3.14:python->=3.14:$pyv" \
    -P "sysutils/qubes-vm-kernel-xen:qubes-vm-kernel-xen->=8.0.35.3:qubes-vm-kernel-xen-8.0.35.3" \
    $OUT/$NAME.tgz > $W/create.log 2>&1 || { cat $W/create.log; die pkg_create; }
cp $W/PLIST $OUT/$NAME.PLIST
(cd $S && find . -type f | sort | xargs sha256 -r) > $OUT/$NAME.files.sha256
echo "files: $(grep -vc '^@' $W/PLIST)"
# 0.1.6.14: no file of the previous released package may go missing unnoticed (0.1.6.12/0.1.6.13 lost the audio agent
# because AUDIO= was not set). PREVPKG (default: 0.1.6.11, the last release templates run) is compared by file list;
# an intended removal must be named in KEEP_OUT (paths relative to the package root, space separated).
PREVPKG=${PREVPKG:?set PREVPKG to the previous released qubes-vm-agent package}
# 0.1.6.17: without PKG_KEY a signing key an older package shipped is gone on purpose
KEEP_OUT=${KEEP_OUT:-}; [ -n "$KN" ] || KEEP_OUT="$KEEP_OUT $(tar tzf "$PREVPKG" 2>/dev/null | grep '^share/qubes/signify/.*\.pub$' | tr '\n' ' ')"
[ -f "$PREVPKG" ] || die "PREVPKG $PREVPKG missing (the previous released package, for the file-list guard)"
tar tzf "$PREVPKG" | grep -v '^+' | sort -u > $W/prev.list
tar tzf $OUT/$NAME.tgz | grep -v '^+' | sort -u > $W/new.list
gone=$(comm -23 $W/prev.list $W/new.list | while read -r f; do case " $KEEP_OUT " in (*" $f "*) ;; (*) echo "$f" ;; esac; done)
[ -z "$gone" ] || die "files of $(basename $PREVPKG) missing from $NAME (not in KEEP_OUT): $(echo $gone)"
echo "file-list guard: every file of $(basename $PREVPKG) is in $NAME (added: $(comm -13 $W/prev.list $W/new.list | wc -l | tr -d ' '))"
# 0.1.6.17: the release leak guard on the built package (build-lab names and paths, the lab key, "lab" in the metadata)
LG=$H/../release/leak-guard.sh; [ -f $LG ] || die "leak guard $LG missing"
ksh $LG $OUT/$NAME.tgz > $W/leak.log 2>&1 || { cat $W/leak.log; die "leak guard"; }
tail -1 $W/leak.log
echo "BUILD-PKG OK $OUT/$NAME.tgz $(sha256 -q $OUT/$NAME.tgz)"
