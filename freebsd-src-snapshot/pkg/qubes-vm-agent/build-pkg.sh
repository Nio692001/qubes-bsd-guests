#!/bin/sh
# build-pkg.sh FLAVOR AGENTS_ROOT OUTDIR: build the qubes-vm-agent package for FreeBSD 15.1 (2026-12-16).
# Run in the FreeBSD 15.1 build host as root.
#   FLAVOR freebsd   qubes-vm-agent-<ver>.pkg for FreeBSD 15 (ABI FreeBSD:15:amd64)
#   AGENTS_ROOT      staging root from build/build-agents-from-source.sh (/opt/qubes/bin, /opt/qubes/lib, etc/pam.d/qrexec)
# Paths stay under /opt/qubes so rc.d scripts and existing tooling keep working.
# Last line: BUILD-PKG OK <file> <sha256> or BUILD-PKG FAIL.
# Clean-room build knobs (safe defaults):
#   FROM_SOURCE=1          agents root from build/build-agents-from-source.sh: libxenvchan verified against
#                          BUILD-XENVCHAN.sha256, FreeBSD deps read from the build host pkg database when AGENTS_ROOT has none
#   ALLOW_UNPINNED_XENVCHAN=1 / XENVCHAN_PIN_MODE=source|pinned|unpinned   libxenvchan provenance policy (pinned: 1c8c2527)
#   QVHCI_SYSDIR=DIR       target kernel's sys tree for qvhci.ko; QVHCI=0 leaves USB attach out
#   PREVPKG=none           no previous package: skip file-list and mode comparison guards
#   LAB_REPO=0 (INCLUDE_LAB_REPO=0)  omit extra repository key and repo config from the package
#   F3TAR=none, AUDIO unset
set -u
FL=${1:?usage: build-pkg.sh freebsd AGENTS_ROOT OUTDIR}; AR=${2:?agents root}; OUT=${3:?outdir}
H=$(cd "$(dirname "$0")" && pwd); REPO=$(cd "$H/../.." && pwd)
case $FL in
freebsd) VER=${PKGVER:-$(cat "$H/VERSION")} ;;
*) echo "BUILD-PKG FAIL: unsupported flavor $FL (this snapshot builds freebsd)" >&2; exit 1 ;;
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
freebsd)
	NAME=qubes-vm-agent; ABI=FreeBSD:15:amd64; ARCH=freebsd:15:x86:64
	cc -O2 -g0 -Wall -Wextra -Werror -fstack-protector-strong -fPIE -pie -D_FORTIFY_SOURCE=2 \
	    -o $S/opt/qubes/bin/qubes-vmexec "$H/src/qubes-vmexec.c" || die "cc qubes-vmexec"
	strip $S/opt/qubes/bin/qubes-vmexec
	# qubes-setup-network (stops dhclient on the Qubes vif, configures IPv4/IPv6) and rc.d qubes_agent v8.3
	install -m 755 "$REPO/guest/qubes-setup-network" $S/opt/qubes/bin/qubes-setup-network || die "qubes-setup-network"
	[ "$(sha256 -q $S/opt/qubes/bin/qubes-setup-network)" = bc41672791b6dede68309ce2ca282b703b64b6568cd3642ee6e91a082755cecc ] || die "qubes-setup-network pin mismatch (want bc416727)"
	# Shared FreeBSD guest scripts and units owned by the package (555 scripts, 444 data, root:wheel).
	( cd "$H/flavor/freebsd" && tar cf - . ) | ( cd $S && tar xpf - ) || die "copy freebsd flavor"
	while read -r h m f; do
		[ -f $S$f ] && [ "$(sha256 -q $S$f)" = "$h" ] || die "shared file $f is not $(echo $h | cut -c1-8)"
		chmod $m $S$f || die "mode $f"
	done <<'EOSHARE'
934616b6e57ac87e4cfe13a0278ffad271aa1fa45e9026bd189e2a8e3e1a7694 555 /etc/qubes-rpc/qubes.SetDateTime
83a52a33fa1024898ae85d27b565b7dd2a14b41bfc18a59dfdc2f82a41d317d7 444 /etc/qubes/rpc-config/qubes.SetDateTime
f52b39b243454d0e6713496072d3623cf38c5a92f100ac1ed1a8e1cdea585b68 555 /opt/qubes/bin/qubes-sync-time
efee651e25482a7bdab21d003e1045dbfdb2eca073e04e40e5b81623ce5d93c4 555 /usr/local/etc/rc.d/qubes_sync_time
0039701544fcd0fba1ceaf9d5dada5ff4d4e8f0eb64e10ef0e2b1ad42a9cba33 555 /opt/qubes/sbin/qubes-rw-setup
fbfae2bf5f6bd2afbff23f18bdbf2e3ec5e61a2f6e63ce12454c21e6f1b62242 555 /opt/qubes/sbin/qubes-set-timezone
df23d0450972c8b170f195456c742f9dea058310ccfc391c26850ad9db84414e 555 /usr/local/etc/rc.d/qubes_rw
97b9411bc45b7f7b18c8943952c2f3d835089cac0afb44d32ae677fc0adcd5ec 555 /usr/local/etc/rc.d/qubes_rw_late
91d61fb9355fa7e744a8f0bc4c38418273517577876f94c36304e812e947326b 444 /usr/local/etc/pkg/repos/qubes-proxy.conf
d28e117300517e4e4e82d1abb2333ee34d2abc6365bcb63234ca1b63ab92c9a5 555 /opt/qubes/bin/qubes-netvm-setup
17aaeffde14a7f07644d887ff9df734c7882a40cff9365ac3d4f14824c794723 555 /opt/qubes/bin/qubes-firewall-pf
c06ce0b15694ab2bb9898edb0566e150768943709f7f724cc0734db8553207c8 555 /opt/qubes/bin/qubes-uplink
c0f34645b5dd3d551089b26eb3768bdabd49204c1e0289f2b62ec75865420aea 555 /opt/qubes/bin/qubes-dns-watch
72397e5ed9eeb52d704542813018a66ebb258bd58dbcf5961d606d6767671cfb 555 /opt/qubes/bin/qubes-ipv6-privacy
fc031b5be3dd4dc2af4d96d9b26a8cfc05d1138f5b3a958123093d17335bb45a 555 /opt/qubes/bin/qubes-wifi-mac
60f024b65884a0a677844d5269a93ea8b24f827952eb3e857e7ed6e5d5f5887e 555 /opt/qubes/bin/qubes-updates-proxy
5f31ef4b670752d8546883408cb78879059d61e1873200f425915c5d2164ac88 555 /etc/qubes-rpc/qubes.UpdatesProxy
a7c87604a3f99e9b18cedfb4c7aa96f6b69d32f97e76f72b231ef2714833d57a 444 /etc/qubes/rpc-config/qubes.UpdatesProxy
72190c25949c3d618c5619c0bfdecdbc3ee7fb5e6a31b31e201bc286f36f0c8a 444 /opt/qubes/etc/dhclient-exit-hooks.qubes
a9140134302b0ef08b965dcb2831d71f25721ee6da7d2cfc8c3ff62c1f16fea9 444 /opt/qubes/lib/python/qubesdb.py
873ba8018d5ec6bc39d5468094b65c59c05d353716711e779ab7a2eff0e32cf2 444 /opt/qubes/lib/python/qubesagent/firewall.py
478ebb4c3037e6c0d831c0c75fcf5d71197960dfbcce83e2819feb32b43bf6a3 555 /etc/xen/scripts/vif-route-qubes
EOSHARE
	chmod 555 $S/opt/qubes/bin/qubes-setup-network || die "qubes-setup-network 555"
	install -m 555 "$H/rc.d/qubes_agent" $S/usr/local/etc/rc.d/qubes_agent || die "rc.d qubes_agent"
	[ "$(sha256 -q $S/usr/local/etc/rc.d/qubes_agent)" = cf8ba2dcb6cbf806ecf3e5027155db3343739bae51bd75d05e51da993c03d86c ] || die "rc.d qubes_agent pin mismatch (want cf8ba2dc)"
	;;
esac

# 2. the agents and their config from AGENTS_ROOT
[ -x "$AR/opt/qubes/bin/qrexec-agent" ] && [ -x "$AR/opt/qubes/bin/qubesdb-daemon" ] || die "no agents in $AR"
mkdir -p $S/opt/qubes/bin $S/opt/qubes/lib $S/etc/pam.d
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
# Hardened libxenvchan (calloc in server_init/client_init + close-unmap guards).
# By default, FROM_SOURCE=1 verifies libxenvchan against BUILD-XENVCHAN.sha256 generated by build-agents-from-source.sh.
# External XENVCHAN overrides require XENVCHAN_PIN (1c8c2527) match unless ALLOW_UNPINNED_XENVCHAN=1 is explicitly set.
xv=$(bl_xenvchan_pick "$AR") || die "XENVCHAN"
XENVCHAN=${xv% *}; XVMODE=${xv##* }
bl_xenvchan_check "$XENVCHAN" "$XVMODE" || die "XENVCHAN pin"
install -m 755 "$XENVCHAN" $S/opt/qubes/lib/libxenvchan.so.4.21 || die "libxenvchan"
cmp -s "$XENVCHAN" "$S/opt/qubes/lib/libxenvchan.so.4.21" || die "staged XENVCHAN differs"
install -m 644 "$AR/etc/pam.d/qrexec" $S/etc/pam.d/qrexec || die "pam.d/qrexec"
strings $S/opt/qubes/bin/qrexec-agent | grep -q -- 'no-fork-server' || die "qrexec-agent in $AR has no --no-fork-server"
fabi=$(file -b $S/opt/qubes/bin/qrexec-agent | sed -n 's/.*for FreeBSD \([0-9]*\)\..*/\1/p')
[ "FreeBSD:$fabi:amd64" = "$ABI" ] || die "agents in $AR are for FreeBSD $fabi, flavor $FL wants $ABI"

# 2b. meminfo-writer (memory reporting to qmemman)
(cd "$REPO/guest/meminfo" && [ -s SHA256SUMS ] &&
	    awk 'NF!=2 || ($2!="meminfo-writer.c" && $2!="qubes_meminfo") || seen[$2]++ {exit 1} END {if(NR!=2) exit 1}' SHA256SUMS &&
	    while read -r want f || [ -n "$want$f" ]; do [ "$(sha256 -q "$f")" = "$want" ] || exit 1; done < SHA256SUMS) || die "guest/meminfo SHA256SUMS"
cc -O2 -Wall -Wextra -Werror -I/usr/local/include -o $S/opt/qubes/bin/meminfo-writer "$REPO/guest/meminfo/meminfo-writer.c" \
    -L/usr/local/lib -Wl,-rpath,/opt/qubes/lib:/usr/local/lib -lxenstore -lkvm || die "cc meminfo-writer"
strip $S/opt/qubes/bin/meminfo-writer
install -m 555 "$REPO/guest/meminfo/qubes_meminfo" $S/usr/local/etc/rc.d/qubes_meminfo

# 2c. USB attach (qvhci.ko + qvhci-import) against QVHCI_SYSDIR
bl_xenvchan_check "$S/opt/qubes/lib/libxenvchan.so.4.21" "$XVMODE" >/dev/null || die "staged XENVCHAN pin"
QS=$(bl_qvhci_sysdir) || die "QVHCI_SYSDIR"
if [ "$QS" != none ]; then
	mkdir -p $W/usb && cp $H/src/usb/qvhci.c $H/src/usb/qvhci.h $H/src/usb/Makefile $W/usb/ || die "usb sources"
	( cd $W/usb && make SYSDIR=$QS > $W/usb/kmod.log 2>&1 ) || { tail -5 $W/usb/kmod.log; die "qvhci.ko"; }
	mkdir -p $S/boot/modules && install -m 555 $W/usb/qvhci.ko $S/boot/modules/qvhci.ko || die "install qvhci.ko"
	cc -O2 -Wall -Wextra -fstack-protector-strong -fPIE -pie -D_FORTIFY_SOURCE=2 -I$H/src/usb \
	    -o $S/opt/qubes/libexec/qvhci-import $H/src/usb/qvhci-import.c || die "cc qvhci-import"
	strip $S/opt/qubes/libexec/qvhci-import
	echo "qvhci.ko: $(sha256 -q $S/boot/modules/qvhci.ko | cut -c1-8) for $(sed -n 's/^#define __FreeBSD_version \([0-9]*\).*/\1/p' $QS/sys/param.h) ($QS)"
else
	echo "qvhci.ko: left out (QVHCI=0): no USB attach"
	rm -f $S/etc/qubes-rpc/qubes.USBAttach $S/etc/qubes-rpc/qubes.USBDetach $S/boot/loader.conf.d/qubes-qvhci.conf
fi

# 2d. Optional audio binaries when AUDIO dir is supplied
audiopost=
if [ -n "${AUDIO:-}" ]; then
	for x in 70bfe0c400dd971a4aa1197622f67109daea3544bf7725ff82254c9ed7466db2:v34/out/fbsd-qubes-audio-agent-v34:opt-x:usr/local/libexec/qubes/qubes-audio-agent:755 \
	         cffb33344ea908de44f8d1533bccf5629040018637df909d1241dd299a6b3ce4:virtual_oss/virtual_oss:opt-x:usr/local/libexec/qubes/virtual_oss:755 \
	         cf1ec6046a290c4c2f17cbc616d97add5de667a42d27e7526e13d750e2bcb4c1:v31/out/aucat:opt-x:usr/local/bin/aucat:755 \
	         4dd53cfc36610820b01bdb15e038a72ba64954c3ba980cdf651979948af52917:v3/rc/freebsd/qubes_audio:opt-x:usr/local/etc/rc.d/qubes_audio:555; do
		h=${x%%:*}; r=${x#*:}; src=${r%%:opt-x:*}; r=${r#*:opt-x:}; dst=${r%:*}; m=${r##*:}
		[ "$(sha256 -q "$AUDIO/$src")" = "$h" ] || die "audio hash $src"
		mkdir -p $S/$(dirname $dst) && install -m $m "$AUDIO/$src" $S/$dst || die "audio $dst"
	done
	a=$S/usr/local/etc/rc.d/qubes_audio
	install -m 555 "$REPO/guest/audio/rc/freebsd/qubes_audio" "$a" || die "audio rc"
	[ "$(sha256 -q "$a")" = 66b1970c947d45ea33de37b5c8067b42e863c0f64a478267b4984d73caf95c72 ] || die "audio rc pin mismatch"
	audiopost='rc="$R/etc/rc.conf"
for kv in qubes_audio_enable=YES qubes_audio_mic=YES qubes_audio_oss_mic=NO; do grep -q "^${kv%%=*}=" "$rc" || sysrc -f "$rc" "$kv" >/dev/null; done
grep -qE "^kld_list=.*cuse" "$rc" || sysrc -f "$rc" kld_list+=cuse >/dev/null
echo "qubes-vm-agent: the audio agent (qubes_audio) is not started or restarted now: takes effect after the qube restarts"
'
fi

dhpost='H="$R/etc/dhclient-exit-hooks"; Q=/opt/qubes/etc/dhclient-exit-hooks.qubes
[ -f "$H" ] && [ "$(sha256 -q "$H")" = 9830ae645338260c1f818a07d1c583de056bc06d287877e35011ad93d5be6ab6 ] && rm -f "$H"
grep -qF "$Q" "$H" 2>/dev/null || printf "%s\n" "[ -f $Q ] && . $Q   # qubes-vm-agent: Qubes network qube hook (removed with the package)" >> "$H"
'
dhpre='H="$R/etc/dhclient-exit-hooks"; Q=/opt/qubes/etc/dhclient-exit-hooks.qubes
if grep -qF "$Q" "$H" 2>/dev/null; then grep -vF "$Q" "$H" > "$H.qubes-tmp"; if [ -s "$H.qubes-tmp" ]; then cat "$H.qubes-tmp" > "$H"; else rm -f "$H"; fi; rm -f "$H.qubes-tmp"; fi
'
rcdefaults='rc="$R/etc/rc.conf"; on=
for v in qubes_ready_enable qubes_update_check_enable qubes_updates_proxy_enable qubes_readvertise_enable qubes_meminfo_enable; do grep -q "^$v=" "$rc" 2>/dev/null || { sysrc -f "$rc" "$v=YES" >/dev/null; on="$on ${v%_enable}"; }; done
[ -n "$on" ] && echo "qubes-vm-agent: turned on (rc.conf, from the next start):$on"; true
'
rpcpost='B="$R/var/backups/qubes-rpc-$(date +%Y%m%d%H%M%S)"
for f in "$R"/etc/qubes-rpc/*.pkgsave "$R"/etc/qubes/rpc-config/*.pkgsave "$R"/usr/local/etc/rc.d/qubes*.pkgsave "$R"/opt/qubes/bin/*.pkgsave "$R"/opt/qubes/sbin/*.pkgsave "$R"/opt/qubes/lib/python/*.pkgsave "$R"/opt/qubes/lib/python/qubesagent/*.pkgsave "$R"/etc/xen/scripts/vif-route-qubes.pkgsave "$R"/etc/inetd.conf.qubes-updates.pkgsave "$R"/usr/local/etc/pkg/repos/qubes-proxy.conf.pkgsave; do
{ [ -f "$f" ] || [ -L "$f" ]; } || continue; mkdir -p "$B/$(basename $(dirname "$f"))" && mv "$f" "$B/$(basename $(dirname "$f"))/" && echo "qubes-vm-agent: moved $f to $B (a copy pkg kept)"
done; true
'
forkpost='f="${R%/}/opt/qubes/bin/qrexec-fork-server"
if [ -e "$f" ] || [ -L "$f" ]; then rm -f "$f"; echo "qubes-vm-agent: removed $f (strict non-root model: no fork server)"; fi
case "$R" in ""|/) pkill -U 0 -x qrexec-fork-server 2>/dev/null && echo "qubes-vm-agent: stopped a running qrexec-fork-server" ;; esac; true
'

# 3. deps: versions as registered in AGENTS_ROOT or build host pkg database
deps=
for d in bash xen-tools; do
	ov=$(pkg -r "$AR" query '%o %v' $d 2>/dev/null) || {
		[ "${FROM_SOURCE:-1}" = 1 ] && ov=$(pkg query '%o %v' $d 2>/dev/null) && echo "dep $d: from the build host (FROM_SOURCE=1)"; } || die "dep $d not in $AR"
	deps="$deps  \"$d\": { origin: \"${ov% *}\", version: \"${ov#* }\" },
"
done

pkg_comment="Qubes OS VM agents and scripts for $FL qubes"
pkg_desc_origin="Built from freebsd-src-snapshot pkg/qubes-vm-agent; not an upstream Qubes package."
service_comment="Qubes updates proxy forwarder"
pkg_maintainer="qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>"

# 4. manifest and plist
cat > $W/+MANIFEST <<EOM
name: "$NAME"
version: "$VER"
origin: "sysutils/qubes-vm-agent"
comment: "$pkg_comment"
desc: <<EOD
Qubes OS guest side for $FL qubes: qrexec agent and client, qubesdb daemon and tools (vchan over libxenvchan),
the RPC services (VMShell, VMRootShell, VMExec, VMRootExec, WaitForRunningSystem, WaitForNetworkUplink,
PostInstall, InstallUpdatesGUI), feature advertising (qvm-features-request, /etc/qubes/post-install.d) and the
update path (update check, updates proxy forwarder, native update runner for qubes-vm-update).
$pkg_desc_origin
EOD
maintainer: "$pkg_maintainer"
www: "https://www.qubes-os.org/"
abi: "$ABI"
arch: "$ARCH"
prefix: "/"
licenselogic: "single"
licenses: [ "GPLv2+" ]
deps: {
$deps}
scripts: {
  post-install: <<EOS
R="\${PKG_ROOTDIR:-}"
mkdir -p "\$R/var/log/qubes" "\$R/var/run/qubes"
grep -qE '^qubes-updates-proxy[[:space:]]+8082/tcp' "\$R/etc/services" || printf 'qubes-updates-proxy\t8082/tcp\t\t\t# $service_comment\n' >> "\$R/etc/services"
[ -e "\$R/usr/bin/python3" ] || [ -L "\$R/usr/bin/python3" ] || ln -s /opt/qubes/libexec/vmupdate-python3 "\$R/usr/bin/python3"
${audiopost}${rcdefaults}${forkpost}${rpcpost}${dhpost}
EOS
  pre-deinstall: <<EOS
R="\${PKG_ROOTDIR:-}"
[ "\$(readlink "\$R/usr/bin/python3" 2>/dev/null)" = /opt/qubes/libexec/vmupdate-python3 ] && rm -f "\$R/usr/bin/python3"
${dhpre}exit 0
EOS
}
EOM

if [ "${F3TAR:-none}" != none ]; then
	[ "$(sha256 -q $F3TAR)" = 00752ad91209db45fe93519e45e3e952189e49065afbbf293d5775a81aa3ce96 ] || die "user-tools tree pin mismatch (want 00752ad9)"
	[ -n "$(tar -tf $F3TAR ./usr/local/libexec/qubes/qubes-user-iconupdater 2>/dev/null)" ] || die "user-tools tree without qubes-user-iconupdater"
	tar -xpf $F3TAR -C $S ./usr/local || die "user-tools tree"
	strip $S/usr/local/libexec/qubes/qfile-agent $S/usr/local/libexec/qubes/qopen-in-vm $S/usr/local/libexec/qubes/qubes-fs-tree-check || die "strip user-tools"
	find $S/usr/local/bin $S/usr/local/libexec/qubes -type f \( -name 'qvm-*' -o -name qfile-agent -o -name qopen-in-vm -o -name qubes-fs-tree-check -o -name 'qubes-user-*' \) -exec chmod 555 {} + || die "user-tools modes"
	[ "$(stat -f %i $S/usr/local/bin/qvm-copy)" = "$(stat -f %i $S/usr/local/bin/qvm-move)" ] && [ "$(stat -f %i $S/usr/local/bin/qvm-open-in-vm)" = "$(stat -f %i $S/usr/local/bin/qvm-open-in-dvm)" ] || die "user-tools hard links"
	[ ! -e $S/etc/doas.conf ] && [ ! -e $S/usr/local/etc/doas.conf ] || die "a doas.conf in the package"
fi
chmod -R go-w $S || die "chmod go-w"
if ! bl_lab_repo_on; then
	for f in $(bl_lab_repo_files); do rm -f "$S$f" || die "remove $f"; KEEP_OUT="${KEEP_OUT:-} $f"; done
	echo "extra repository: left out (LAB_REPO=0)"
else
	for f in $(bl_lab_repo_files); do [ -s "$S$f" ] || die "missing $f"; done
fi
if [ "${MODES555:-0}" = 1 ]; then
	find $S -type f \( -perm -100 -o -perm -010 -o -perm -001 \) -exec chmod 555 {} + || die "chmod 555"
	find $S -type f ! \( -perm -100 -o -perm -010 -o -perm -001 \) -exec chmod 444 {} + || die "chmod 444"
fi
[ -f $S/usr/local/share/qubes/doas.conf.qubes ] && { chmod 644 $S/usr/local/share/qubes/doas.conf.qubes || die "doas.conf.qubes 0644"; }
[ "${F3TAR:-none}" != none ] && { [ "$(sha256 -q $S/usr/local/share/qubes/doas.conf.qubes)" = bf4107b9783dcec8ecef8cfa5801084f21665eaf3feb182628d0ddb522bba9f6 ] || die "doas.conf.qubes is not bf4107b9"; }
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
mkdir -p $S/etc/qubes/vmshell.d && chmod 755 $S/etc/qubes/vmshell.d; echo "@dir(root,wheel,0755) /etc/qubes/vmshell.d" >> $W/plist
pkg create -M $W/+MANIFEST -p $W/plist -r $S -o "$OUT" || die "pkg create"
P=$OUT/$NAME-$VER.pkg
[ -f "$P" ] || die "no $P"
cp "$W/+MANIFEST" "$OUT/$NAME-$VER.MANIFEST" && cp "$W/plist" "$OUT/$NAME-$VER.plist" || die metadata
(cd "$S" && find . -type f > "$W/check.raw" &&
    sort "$W/check.raw" > "$W/check.list" && [ -s "$W/check.list" ] &&
    while IFS= read -r path; do sha256 -r "$path" || exit 1; done < "$W/check.list") > "$OUT/$NAME-$VER.files.sha256" || die checksums
echo "files: $(wc -l < $W/files | tr -d ' '), ours: $(wc -l < $W/ours | tr -d ' ')"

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
