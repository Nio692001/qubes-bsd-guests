#!/bin/ksh
# build-pkg.sh OUTDIR [CODE_GUEST] [VMEXEC_PY]: build the OpenBSD qubes-vm-agent package with pkg_create (LAB,
# 2026-12-11). Runs in the OpenBSD build machine as root. The package holds what mkimg5.sh puts in the templates as the
# Qubes agent layer, plus the advertising and update-path pieces of this branch:
#   agents from this builder's base (as mkimg5.sh takes them): qubesdb-daemon, qubes-sync-time,
#     qrexec-agent, qrexec-client-vm, qubesdb-cmd (+6 links), qubes.SetDateTime (0.1.6.9, r18 M2: qubes-supervise is
#     ours in files/, v1.3 with --no-fork-server; qrexec-fork-server is no longer shipped: nothing started it);
#   CODE_GUEST/svc (openbsd/agent/svc in this tree, checked against svc/SHA256SUMS): VMExec, VMRootExec (+ rpc-config),
#     WaitForRunningSystem, WaitForNetworkUplink, qubes-vmexec; vmexec.py (upstream v4.3.48, pinned by hash);
#   files/: qubes.PostInstall, post-install.d, qvm-features-request, qubes.InstallUpdatesGUI, the update scripts,
#     rc.d qubes_update_check, marker-vm.
# Not in the package (left to the image script): rc.local, root's crontab, /rw scripts, the netvm side, qfile-unpacker.
# 0.1.6.10: the Salt state's copies of these files, byte-identical: qubes-set-timezone b1de78f2
# (root:bin 555), /etc/inetd.conf.qubes-updates 4c08c6ee (644; rc.local still starts inetd with it: no inetd.conf edit),
# qubes.Filecopy 44b60d1d and qubes.ResizeDisk 1cfa3670 (755). A separate version after 0.1.6.9 because the runner that
# upgrades is the installed one: 0.1.6.9's pre-adopt moves Salt's unowned copies aside; 0.1.6.8's would stop on them.
# 0.1.6.12 (2026-12-13): 0.1.6.11 + r06 F3 tree v3 (qubes-user-iconupdater, dom0 qubes.WindowIconUpdater, and its
# doas.conf.qubes line), after bench dev-or-r06f3-icon passed 12/0.
# 0.1.6.13: qubes-user-calls-setup (doas for user calls in GUI app qubes with the
# qubes-user-doas service on, never netvms or templates), run by qubes-late-start; doas.conf.qubes v3 unchanged.
# 0.1.6.14 (2026-12-13): the 0.1.6.13 tree with the audio agent back (AUDIO mandatory) and the file-list guard against
# the previous release. 0.1.6.13 stays a test-only scratch name (two scratch builds without the audio agent); never released.
# Last line: BUILD-PKG OK <file> <sha256> or BUILD-PKG FAIL <why>.
set -u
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
# release build (2026-12-13): comment-only scrub of two files taken from this builder's base (line 2 of each)
perl -i -pe 's/\(project \d+, [a-z]{2}-\d{1,3}, /(/ if $. == 2' $S/usr/local/sbin/qubes-sync-time && grep -q '^# qubes-sync-time for OpenBSD qubes (2026-11-25; LAB)' $S/usr/local/sbin/qubes-sync-time || die "scrub qubes-sync-time"
perl -i -pe 's/\([a-z]{2}-\d{1,3}, LAB\)/(LAB)/ if $. == 2' $S/etc/qubes-rpc/qubes.SetDateTime && grep -q '^# qubes.SetDateTime for OpenBSD qubes (LAB)' $S/etc/qubes-rpc/qubes.SetDateTime || die "scrub qubes.SetDateTime"
# 0.1.6.5: qubes.VMExec/VMRootExec are ours (files/: the vmshell.d drop-ins, QREXEC_SERVICE_ARGUMENT), the decoder stays
# svc's qubes-vmexec (upstream vmexec.py)
install -m 755 $CG/svc/qubes.WaitForRunningSystem $CG/svc/qubes.WaitForNetworkUplink $S/etc/qubes-rpc/ || die svc
# 0.1.6.5: USB attach (r13c): qvhci-import, the bridge between qrexec and /dev/qvhci (qvhci(4) is in the kernel
# package qubes-vm-kernel-xen 8.0.35.2+, which this package depends on); the services are in files/
cc -O2 -Wall -Wextra -pthread -I$H/src/usb -o $S/usr/local/libexec/qubes/qvhci-import $H/src/usb/qvhci-import.c || die "cc qvhci-import"
strip $S/usr/local/libexec/qubes/qvhci-import
mkdir -p $S/etc/qubes/vmshell.d && chmod 755 $S/etc/qubes/vmshell.d
chmod 555 $S/usr/local/sbin/qubes-rw-setup || die "qubes-rw-setup mode"
chmod 755 $S/usr/local/libexec/qubes/qubes-preadopt $S/usr/local/sbin/qubes-supervise || die "qubes-preadopt/supervise mode"
chmod 555 $S/usr/local/libexec/qubes/qubes-user-calls-setup || die "qubes-user-calls-setup mode"   # 0.1.6.13
# 0.1.6.10: Salt's files, byte-identical and in Salt's modes (Salt then only checks them)
chmod 555 $S/usr/local/sbin/qubes-set-timezone && chmod 755 $S/etc/qubes-rpc/qubes.Filecopy $S/etc/qubes-rpc/qubes.ResizeDisk && chmod 644 $S/etc/inetd.conf.qubes-updates || die "Salt files modes"
# release build: the three files below differ from Salt's copies by comment lines only (scrub-comments.py)
for x in usr/local/sbin/qubes-set-timezone:7efb38ed etc/inetd.conf.qubes-updates:97b01bdc etc/qubes-rpc/qubes.Filecopy:d5d83c0f etc/qubes-rpc/qubes.ResizeDisk:1cfa3670; do
	[ "$(sha256 -q $S/${x%:*} | cut -c1-8)" = ${x#*:} ] || die "Salt file ${x%:*} not ${x#*:}"
done   # 0.1.6.9: the runner's pre-adopt step
chmod 555 $S/usr/local/sbin/qubes-sync-time || die "qubes-sync-time mode"   # 0.1.6.6: 0555 as the image has it (r12 clock)   # 0.1.6.5: as gui10c and the image (root:bin 0555)
install -m 644 $CG/svc/qubes.VMRootExec.config $S/etc/qubes/rpc-config/qubes.VMRootExec || die rpc-config
install -m 555 $CG/svc/qubes-vmexec $S/usr/local/bin/qubes-vmexec || die qubes-vmexec
install -m 444 $VP $S/usr/local/libexec/qubes/vmexec.py || die vmexec.py
# the audio agent (AUDIO=dir of the build machine's audio builds, /build/audio), checked against the openbsd repo's
# audio-agent 4b5336fe: agent v3.4 (static libvchan-xen/libqubesdb) and rc.d qubes_audio (-f qubes/mic)
# 0.1.6.13 release (2026-12-13): AUDIO is no longer optional. 0.1.6.12 and the 0.1.6.13 scratch builds ran without it and
# left out qubes-audio-agent and rc.d qubes_audio (0.1.6.1-0.1.6.11 carried them); default /build/audio, checked below.
AUDIO=${AUDIO:-/build/audio}
[ -f $AUDIO/v34/out/obsd-qubes-audio-agent-v34 ] || die "AUDIO $AUDIO has no v34/out/obsd-qubes-audio-agent-v34"
if [ -n "${AUDIO:-}" ]; then
	[ "$(sha256 -q $AUDIO/v34/out/obsd-qubes-audio-agent-v34)" = e6d5ad81bc17ed6140aefc6a4111871361a1770d35c9594d033d664beedeaf1e ] || die "audio agent hash"
	[ "$(sha256 -q $AUDIO/v3/rc/openbsd/qubes_audio)" = cab3e68cb9f622d1b9cf3216958c572674051c4b19907e688ca40186c96b76a0 ] || die "audio rc hash"
	install -m 755 $AUDIO/v34/out/obsd-qubes-audio-agent-v34 $S/usr/local/libexec/qubes/qubes-audio-agent || die "audio agent"
	mkdir -p $S/etc/rc.d && install -m 555 $AUDIO/v3/rc/openbsd/qubes_audio $S/etc/rc.d/qubes_audio || die "audio rc"
fi
[ -x $S/usr/local/libexec/qubes/qubes-audio-agent ] && [ -x $S/etc/rc.d/qubes_audio ] || die "audio agent or rc.d qubes_audio missing from the package"
# 0.1.6.6: r06 F3/V1 user tools from the user-level qrexec work (openbsd/user-qrexec in this tree): the staged
# tree F3TAR (default /build/r06-f3/o/r06-f3-openbsd.tar, pinned): qvm-copy (+ qvm-move, a hard link), qvm-open-in-vm
# (+ qvm-open-in-dvm, a hard link), qfile-agent, qopen-in-vm, qubes-fs-tree-check and the doas root wrappers
# qubes-user-filecopy/openinvm/openurl, 0555; doas.conf.qubes a 0644 reference copy only: the package never writes
# /etc/doas.conf (model A's doas rules stay the image's/owner's decision). F3TAR=none leaves them out.
F3TAR=${F3TAR:-/build/r06-f3/o/r06-f3-openbsd.tar}
if [ "$F3TAR" != none ]; then
	# tree v3 (2026-12-13, write-ahead, no VERSION bump): adds the fixed wrapper qubes-user-iconupdater (dom0
	# qubes.WindowIconUpdater, no arguments) and its doas.conf.qubes line, for the BSD GUI keeper's window icons
	# release build: tree v3 with comment-only scrub (7 comment lines incl. doas.conf.qubes line 3, release/obsd-drop1), 886a6dc3
	[ "$(sha256 -q $F3TAR)" = 886a6dc311c205a6d9512bd6579b834a2517a0669deeb7174e6bb96828c9e537 ] || die "r06-f3 tree pin (886a6dc3: v3 release scrub)"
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
	[ "$(sha256 -q $S/usr/local/share/qubes/doas.conf.qubes)" = 1d3afef2e7f286f19f1b9dd7aae4cb941419088ea541346049a1486ddd45d362 ] || die "doas.conf.qubes is not v3 release scrub 1d3afef2"   # release: 412579d0 with comment line 3 scrubbed
	[ "$(stat -f %i $S/usr/local/bin/qvm-copy)" = "$(stat -f %i $S/usr/local/bin/qvm-move)" ] && [ "$(stat -f %i $S/usr/local/bin/qvm-open-in-vm)" = "$(stat -f %i $S/usr/local/bin/qvm-open-in-dvm)" ] || die "r06-f3 hard links"
	[ ! -e $S/etc/doas.conf ] && [ ! -e $S/usr/local/etc/doas.conf ] || die "a doas.conf in the package"
fi
# 0.1.6.3: no file in the package is group or world writable (a checkout with umask 002 gave 0664), and the lab repo
# key and the repo config example are 0444 root:wheel: a wheel user must not swap the key the updates are checked with
chmod -R go-w $S || die "chmod go-w"
chmod 444 $S/usr/local/share/examples/qubes/pkg-repo.conf || die "chmod 444 conf"   # release build: no repo key in the package
bad=$(find $S \( -type f -o -type d \) -perm -002 -o \( -type f -o -type d \) -perm -020 | sed "s|^$S||"); [ -z "$bad" ] || die "group/world writable: $bad"
for f in usr/local/share/examples/qubes/pkg-repo.conf; do
	[ "$(stat -f %Lp $S/$f)" = 444 ] || die "$f not 0444"
done
# packing list: /usr/local relative to the prefix, then the files under /etc
{
	echo "@comment $NAME (LAB): Qubes OS VM agents and scripts for OpenBSD qubes"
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
	# release build (2026-12-13): no repo key ships; the repo config example stays root:wheel and not group/world writable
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
Lab build from code-git openbsd pkg/qubes-vm-agent; not an upstream package.
EOD
# 0.1.6.5: depends on our kernel with qvhci(4) (USB attach), qubes-vm-kernel-xen 8.0.35.2 or later
# 0.1.6.6: 8.0.35.3 or later (series 0032: the xengnt caps the GUI agent needs; 8.0.35.2 broke large GUI windows)
pyv=$(pkg_info -q 2>/dev/null | grep '^python-3' | head -1); [ -n "$pyv" ] || pyv=python-3.14.7p0
pkg_create -D COMMENT="Qubes OS VM agents and scripts for OpenBSD qubes (lab)" -D FULLPKGPATH=sysutils/qubes-vm-agent \
    -D HOMEPAGE=https://www.qubes-os.org/ -D MAINTAINER="qubes-bsd-redox-guests <noreply@example.org>" -D FTP=no -D CDROM=no \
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
KEEP_OUT=${KEEP_OUT:-}
[ -f "$PREVPKG" ] || die "PREVPKG $PREVPKG missing (the previous released package, for the file-list guard)"
tar tzf "$PREVPKG" | grep -v '^+' | sort -u > $W/prev.list
tar tzf $OUT/$NAME.tgz | grep -v '^+' | sort -u > $W/new.list
gone=$(comm -23 $W/prev.list $W/new.list | while read -r f; do case " $KEEP_OUT " in (*" $f "*) ;; (*) echo "$f" ;; esac; done)
[ -z "$gone" ] || die "files of $(basename $PREVPKG) missing from $NAME (not in KEEP_OUT): $(echo $gone)"
echo "file-list guard: every file of $(basename $PREVPKG) is in $NAME (added: $(comm -13 $W/prev.list $W/new.list | wc -l | tr -d ' '))"
echo "BUILD-PKG OK $OUT/$NAME.tgz $(sha256 -q $OUT/$NAME.tgz)"
