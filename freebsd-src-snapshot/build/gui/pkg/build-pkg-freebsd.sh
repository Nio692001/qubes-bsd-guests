#!/bin/sh
# build-pkg-freebsd.sh GUIOUT OUTDIR: the qubes-vm-gui-agent package for FreeBSD 15.
# It builds the .pkg only and writes no catalogue.
#   GUIOUT   the tree build-gui-freebsd.sh laid out for / of the guest, after install-gui-overlays.sh
#   OUTDIR   where qubes-vm-gui-agent-<ver>.pkg, .MANIFEST, .plist and .files.sha256 go
# Env: GUISRC  the patched qubes-gui-agent-linux tree (its bsd/pkg files, from patch 0003)
#      CAT     a FreeBSD:15:amd64 packagesite.pkg (a verified mirror of the quarterly catalogue)
#              that the dependency versions are read from
#      PKGVER  the package version (default: VERSION beside this script)
#      CORE    the qubes-vm-agent version depended on (default 0.1.4.16, the first with the
#              FreeBSD core files this package leaves out)
# What the package does not hold (qubes-vm-agent owns them): qubes.VMShell, qubes.VMExec, qubes-vmexec.
# GUIOUT's 20-qubes-gui-agent.sh is replaced by bsd/pkg/post-install.d/20-qubes-gui-features.sh (gated on the
# agent being enabled). X, xterm, fonts and xen-tools come from the FreeBSD repository as dependencies.
# Last line: BUILD-PKG OK <file> <sha256> or BUILD-PKG FAIL <why>.
set -u
GO=${1:?usage: build-pkg-freebsd.sh GUIOUT OUTDIR}; OUT=${2:?outdir}
H=$(cd "$(dirname "$0")" && pwd)
G=${GUISRC:?set GUISRC to the patched qubes-gui-agent-linux tree}/bsd/pkg
VER=${PKGVER:-$(cat "$H/VERSION")}; NAME=qubes-vm-gui-agent; CORE=${CORE:-0.1.4.16}
CAT=${CAT:?set CAT to a FreeBSD:15:amd64 packagesite.pkg}
CAP=9999987   # per-file size cap of the release delivery path
die() { echo "BUILD-PKG FAIL $*"; exit 1; }
[ -x "$GO/opt/qubes/bin/qubes-gui" ] && [ -f "$GO/usr/local/lib/xorg/modules/drivers/dummyqbs_drv.so" ] || die "no build-gui-freebsd.sh output in $GO"
[ -f "$GO/etc/qubes/vmshell.d/20-qubes-gui.sh" ] || die "run install-gui-overlays.sh on $GO first"
[ -f "$G/qubes-gui-cleanup" ] || die "no bsd/pkg in $GUISRC (patch 0003)"
[ -f "$CAT" ] || die "no catalogue $CAT"
S=$(mktemp -d "${TMPDIR:-/tmp}/qvg-stage.XXXXXX") || die mktemp; W=$(mktemp -d "${TMPDIR:-/tmp}/qvg-work.XXXXXX") || die mktemp
trap 'rm -rf $S $W' EXIT
mkdir -p "$OUT" || die outdir
# 1. the GUI build, as laid out
(cd "$GO" && tar cf - .) | (cd $S && tar xpf -) || die "copy $GO"
# 2. not ours: the core package's files, and the ungated advertising script
for f in etc/qubes-rpc/qubes.VMShell etc/qubes-rpc/qubes.VMExec opt/qubes/bin/qubes-vmexec etc/qubes/post-install.d/20-qubes-gui-agent.sh; do
	rm -f "$S/$f"
done
# 3. ours (the VMShell environment hook is FreeBSD's, from install-gui-overlays.sh)
install -m 555 "$G/post-install.d/20-qubes-gui-features.sh" $S/etc/qubes/post-install.d/20-qubes-gui-features.sh || die features
mkdir -p $S/usr/local/etc/profile.d
# overlay leftovers moved aside at install (qubes-gui-cleanup); the login fortune only on a terminal,
# so the agent's user commands get no tip text in front of service output
install -m 555 "$G/qubes-gui-cleanup" $S/opt/qubes/libexec/qubes-gui-cleanup || die cleanup
install -m 555 "$H/fortune-guard.sh" $S/opt/qubes/libexec/qubes-gui-fortune-guard || die fortune-guard
# login shells (su -l, the session) get DISPLAY from /etc/profile's profile.d loop (FreeBSD 14+), not a block in /etc/profile
install -m 444 "$S/usr/local/share/qubes-gui/profile-display.sh" $S/usr/local/etc/profile.d/qubes-gui.sh || die profile.d
# strip as the core package: executables fully, modules and libraries of their debug info
for f in $(find $S -type f); do
	case "$(file -b "$f")" in *ELF*executable*) strip "$f" ;; *ELF*shared\ object*) strip --strip-debug "$f" ;; esac
done
sh -n $S/etc/qubes/vmshell.d/20-qubes-gui.sh && sh -n $S/etc/qubes/post-install.d/20-qubes-gui-features.sh || die "sh -n"
# the package's own files, for qubes-gui-cleanup (FreeBSD's pkg leaves NAME.pkgsave of an overlay copy it replaces)
( cd $S && find . \( -type f -o -type l \) | sed 's|^\.||' | sort; echo /usr/local/share/qubes-gui/files ) > $S/usr/local/share/qubes-gui/files
# 4. files the core package owns must not be here (two owners of one file: pkg refuses the second install)
for f in etc/qubes-rpc/qubes.VMShell etc/qubes-rpc/qubes.VMRootShell etc/qubes-rpc/qubes.VMExec etc/qubes-rpc/qubes.VMRootExec \
    etc/qubes-rpc/qubes.PostInstall etc/qubes-rpc/qubes.WaitForRunningSystem opt/qubes/bin/qubes-vmexec opt/qubes/bin/qvm-features-request; do
	[ -e "$S/$f" ] && die "$f belongs to qubes-vm-agent"
done
# 5. modes as the core package: executables 0555, other files 0444, root:wheel; size cap
find $S -type f -perm +111 -exec chmod 555 {} + || die "chmod 555"
find $S -type f ! -perm +111 -exec chmod 444 {} + || die "chmod 444"
chmod 444 $S/etc/qubes/vmshell.d/20-qubes-gui.sh
ctl="$S/usr/local/libexec/qubes/qubes-network-control"
if [ -f "$ctl" ]; then chmod 500 "$ctl" || die "network controller mode"; fi
big=$(find $S -type f -size +${CAP}c | sed "s|^$S||"); [ -z "$big" ] || die "over the size cap ($CAP bytes): $big"
# 6. dependencies: names from the binaries' libraries and what the session needs; versions from the catalogue
# (setxkbmap and xmodmap: qubes-keymap; librsvg2-rust is optional: SVG icons are converted only when it is installed)
deps="xorg-server libX11 libXcomposite libXcursor libXdamage libXfixes png libunistring xen-tools xterm xkbcomp xkeyboard-config font-misc-misc font-alias font-cursor-misc mkfontscale setxkbmap xmodmap"
tar -xOf "$CAT" packagesite.yaml > $W/site.yaml 2>/dev/null || die "read $CAT"
dl=
for d in $deps; do
	# the package's own origin and version lead its catalogue line (the deps object later on it has more)
	ov=$(grep -m1 "^{\"name\":\"$d\"," $W/site.yaml | sed -n 's/^{"name":"[^"]*","origin":"\([^"]*\)","version":"\([^"]*\)".*/\1 \2/p')
	# not in the catalogue (xen-tools, which the agents' build installs on the builder): as installed here
	[ -n "$ov" ] || ov=$(pkg query '%o %v' "$d" 2>/dev/null)
	[ -n "$ov" ] || die "dependency $d not in $CAT"
	dl="$dl  \"$d\": { origin: \"${ov% *}\", version: \"${ov#* }\" },
"
done
dl="$dl  \"qubes-vm-agent\": { origin: \"sysutils/qubes-vm-agent\", version: \"$CORE\" },
"
# 7. manifest
cat > $W/+MANIFEST <<EOM
name: "$NAME"
version: "$VER"
origin: "x11/qubes-vm-gui-agent"
comment: "Qubes OS GUI agent for BSD qubes"
desc: <<EOD
Qubes OS GUI agent for FreeBSD qubes: qubes-gui (seamless windows through dom0's gui-daemon over vchan),
the Xorg drivers dummyqbs (grant-backed pixmaps) and qubes (input), qubes-run-xorg (Xorg and the user's session),
rc.d qubes_gui, the GUI qrexec services (WaitForSession, GetAppmenus, GetImageRGBA, StartApp, VMExecGUI,
ShowInTerminal, SelectFile, SelectDirectory, SetMonitorLayout), the VMShell environment hook and the gui
feature request. Needs qubes-vm-agent $CORE or later.
EOD
maintainer: "qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>"
www: "https://www.qubes-os.org/"
abi: "FreeBSD:15:amd64"
arch: "freebsd:15:x86:64"
prefix: "/"
licenselogic: "single"
licenses: [ "GPLv2+" ]
deps: {
$dl}
scripts: {
  pre-install: <<EOS
R="\${PKG_ROOTDIR:-}"
[ -d "\$R/etc/qubes/vmshell.d" ] || { echo "qubes-vm-gui-agent: needs qubes-vm-agent $CORE or later (/etc/qubes/vmshell.d)"; exit 1; }
EOS
  post-install: <<EOS
R="\${PKG_ROOTDIR:-}"
mkdir -p "\$R/var/log/qubes" "\$R/var/run/qubes"
rc="\$R/etc/rc.conf"
if grep -q '^qubes_gui_enable=' "\$rc" 2>/dev/null; then echo "qubes-vm-gui-agent: qubes_gui_enable kept as set: \$(sysrc -f "\$rc" -n qubes_gui_enable)"
else sysrc -f "\$rc" qubes_gui_enable=YES >/dev/null; echo "qubes-vm-gui-agent: qubes_gui_enable=YES (rc.conf)"; fi
case "\$R" in ""|/) [ -x /usr/local/bin/dbus-uuidgen ] && /usr/local/bin/dbus-uuidgen --ensure ;;
*) [ -x "\$R/usr/local/bin/dbus-uuidgen" ] && chroot "\$R" /usr/local/bin/dbus-uuidgen --ensure ;; esac
sh "\$R/opt/qubes/libexec/qubes-gui-cleanup" "\$R"
# fonts.dir for the core X font dirs at install (pkg -r leaves none; qubes-run-xorg would make it at X start)
for d in misc 75dpi 100dpi; do
	[ -d "\$R/usr/local/share/fonts/\$d" ] && [ ! -s "\$R/usr/local/share/fonts/\$d/fonts.dir" ] || continue
	case "\$R" in ""|/) env LD_LIBRARY_PATH=/usr/local/lib /usr/local/bin/mkfontdir /usr/local/share/fonts/\$d ;;
	*) chroot "\$R" /usr/bin/env LD_LIBRARY_PATH=/usr/local/lib /usr/local/bin/mkfontdir /usr/local/share/fonts/\$d ;; esac 2>/dev/null \\
	    && echo "qubes-vm-gui-agent: fonts.dir made in /usr/local/share/fonts/\$d"
done
n=\$(DESTDIR="\$R" sh "\$R/opt/qubes/libexec/qubes-gui-fortune-guard" 2>&1) || { echo "\$n" >&2; exit 1; }
[ "\$n" = 0 ] || echo "qubes-vm-gui-agent: login fortune only on a terminal: \$n files (originals kept as NAME.pre-gui10b)"
echo "qubes-vm-gui-agent: the GUI agent is not started now: takes effect after the qube restarts"
true
EOS
}
EOM
( cd $S && find . \( -type f -o -type l \) | sed 's|^\.||' | sort ) > $W/files
while read -r f; do
	if [ -L "$S$f" ]; then echo "$f"; else echo "@(root,wheel,$(stat -f %Lp "$S$f")) $f"; fi
done < $W/files > $W/plist
echo "@dir(root,wheel,0755) /usr/local/share/qubes-gui" >> $W/plist
# libqubesdb.so comes with qubes-vm-agent, whose package does not list it as
# provided; without the ignore, pkg records a requirement nothing satisfies
# and an offline install refuses the GUI package.
SHLIB_REQUIRE_IGNORE_GLOB='libqubesdb.so*' pkg create -M $W/+MANIFEST -p $W/plist -r $S -o "$OUT" || die "pkg create"
P=$OUT/$NAME-$VER.pkg; [ -f "$P" ] || die "no $P"
[ "$(stat -f %z "$P")" -le $CAP ] || die "$P over the size cap"
cp $W/+MANIFEST "$OUT/$NAME-$VER.MANIFEST"; cp $W/plist "$OUT/$NAME-$VER.plist"
( cd $S && find . -type f | sort | xargs sha256 -r ) > "$OUT/$NAME-$VER.files.sha256"
echo "files: $(wc -l < $W/files | tr -d ' '), size $(stat -f %z "$P")"
echo "BUILD-PKG OK $P $(sha256 -q "$P")"
