#!/bin/sh
# build-kern-pkg.sh KERNDIR OUTDIR [VERSION]
# Kernel-only updates retain the template modules. Standalone packages
# include a complete module set and its linker.hints. Installing the
# package alone never opts a guest into a different boot configuration.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
helper=$H/files/usr/local/sbin/qubes-fbsd-kernel
K=$(realpath "${1:?usage: build-kern-pkg.sh KERNDIR OUTDIR [VERSION]}")
OUT=${2:?outdir}
VER=${3:-15.1.0.4}
die() { echo "BUILD-KERN-PKG FAIL $*"; exit 1; }
for f in kernel SERIES BUILD.txt; do [ -s "$K/$f" ] || die "no $K/$f"; done
mkdir -p "$OUT"
W=$(mktemp -d "${TMPDIR:-/tmp}/kpkg-work.XXXXXX") || die mktemp
trap 'rm -rf "$W"' EXIT
S=$W/root
stage() {
	install -m "$1" "$2" "$S$3" || die "install $3"
	echo "@(root,wheel,$1) $3" >> "$W/plist"
}
install -d -m 755 "$S/boot/kernel.qubes" "$S/usr/local/share/qubes/kernel" "$S/usr/local/sbin"
stage 555 "$K/kernel" /boot/kernel.qubes/kernel
stage 555 "$helper" /usr/local/sbin/qubes-fbsd-kernel
for f in BUILD.txt SERIES; do stage 444 "$K/$f" "/usr/local/share/qubes/kernel/$f"; done
D=$K/root/boot/kernel.qubes
if [ -d "$D" ]; then
	set -- "$D"/*.ko
	[ -s "$1" ] && [ -s "$D/linker.hints" ] || die "incomplete module set in $D"
	[ -f "$D/kernel" ] && [ ! -L "$D/kernel" ] && cmp -s "$D/kernel" "$K/kernel" || die "module tree kernel missing or differs"
	for f in "$@" "$D/linker.hints"; do
		[ -s "$f" ] && [ -f "$f" ] && [ ! -L "$f" ] || die "invalid module file $f"
		case "$f" in *.ko) mode=555 ;; *) mode=444 ;; esac
		stage "$mode" "$f" "/boot/kernel.qubes/${f##*/}"
	done
fi
KS=$(sha256 -q "$K/kernel")
cat > "$W/+MANIFEST" <<EOM
name: "qubes-vm-kernel-xen"
version: "$VER"
origin: "qubes/qubes-vm-kernel-xen"
comment: "Xen-fixed FreeBSD 15.1 kernel for Qubes BSD template qubes"
desc: <<EOD
GENERIC kernel of FreeBSD 15.1 with the Qubes Xen series (gntdev, evtchn, xen_intr, netback hotplug wait, PVH
early delay, blkfront discard), installed as /boot/kernel.qubes/kernel (kernel $KS). The kernel it replaces is kept
as /boot/kernel.qubes.prev/kernel and put back when this package is removed. Not for OPNsense.
EOD
maintainer: "qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>"
www: "https://www.qubes-os.org/"
abi: "FreeBSD:15:amd64"
arch: "freebsd:15:x86:64"
prefix: "/"
licenselogic: "single"
licenses: [ "BSD2CLAUSE" ]
scripts: {
  pre-install: <<EOS
R="\${PKG_ROOTDIR:-}"
opn=
for f in /usr/local/opnsense /usr/local/sbin/opnsense-version /usr/local/sbin/qubes-opn-kernel /boot/kernel.pvh /usr/local/etc/rc.syshook.d/early/30-qubes; do [ -e "\$R\$f" ] && opn="\$opn \$f"; done
if [ -n "\$opn" ]; then
  echo "qubes-vm-kernel-xen: this is OPNsense (\$opn); it has its own kernel package, qubes-vm-kernel-opnsense: refused" >&2; exit 1
fi
k="\$R/boot/kernel.qubes/kernel"; pd="\$R/boot/kernel.qubes.prev"
for d in "\$R/boot" "\$R/boot/kernel.qubes" "\$pd"; do [ ! -L "\$d" ] || exit 1; done
for f in "\$k" "\$pd/kernel" "\$pd/BOOTTIME"; do
  [ ! -L "\$f" ] && { [ ! -e "\$f" ] || [ -f "\$f" ]; } || exit 1
done
# prev is the kernel this qube BOOTED: kernel.qubes is that kernel only if it has not been written since this boot (ctime,
# which nothing can set back; anchor the sec match because kern.boottime contains both sec and usec); BOOTTIME in the prev directory records which boot's kernel prev holds. Two updates without a
# restart keep the first one's prev.
bt=\${QUBES_TEST_BOOTTIME:-\$(sysctl -n kern.boottime 2>/dev/null | sed -n 's/^{ sec = \\([0-9][0-9]*\\),.*/\\1/p')}
bf=\${QUBES_TEST_BOOTFILE:-\$(sysctl -n kern.bootfile 2>/dev/null)}
if [ -f "\$k" ] && [ "\$(sha256 -q "\$k")" != $KS ]; then
  kc=\$(stat -f %c "\$k")
  if [ "\$bf" != /boot/kernel.qubes/kernel ]; then
    # this boot did not come from kernel.qubes (e.g. an alternate or nextboot kernel): neither file is the booted one
    mkdir -p "\$pd" && cp -p "\$k" "\$pd/kernel" || exit 1; rm -f "\$pd/BOOTTIME"
    echo "qubes-vm-kernel-xen: this qube booted \${bf:-an unknown kernel}, not /boot/kernel.qubes/kernel: the kernel it replaces (\$(sha256 -q "\$k" | cut -c1-8)) is kept as /boot/kernel.qubes.prev/kernel, as before"
  elif [ -n "\$bt" ] && [ "\$kc" -gt "\$bt" ] && [ -f "\$pd/kernel" ] && [ "\$(cat "\$pd/BOOTTIME" 2>/dev/null)" = "\$bt" ]; then
    echo "qubes-vm-kernel-xen: /boot/kernel.qubes.prev/kernel (\$(sha256 -q "\$pd/kernel" | cut -c1-8)) kept: it is the kernel this qube booted (kernel.qubes changed since this boot: ctime \$kc > boot \$bt; if that was only a chmod/chflags/restore of the booted kernel, prev is an older booted kernel)"
  else
    mkdir -p "\$pd" && cp -p "\$k" "\$pd/kernel" || exit 1
    if [ -n "\$bt" ] && [ "\$kc" -le "\$bt" ]; then echo "\$bt" > "\$pd/BOOTTIME"; else rm -f "\$pd/BOOTTIME"
      # fails safe, but say so: the kernel this qube booted from kernel.qubes looks changed since boot (an update, or a
      # chmod/chflags/restore that touched its ctime); without a BOOTTIME record prev now holds this file
      [ -n "\$bt" ] && echo "qubes-vm-kernel-xen: note: /boot/kernel.qubes/kernel changed since this boot (ctime \$kc > boot \$bt) and no record of the booted kernel: prev is this file, which may not be the kernel that booted"
    fi
    echo "qubes-vm-kernel-xen: the kernel it replaces (\$(sha256 -q "\$k" | cut -c1-8)) is kept as /boot/kernel.qubes.prev/kernel"
  fi
fi
exit 0
EOS
EOM
# Embed the same disable implementation for recovery if the installed
# helper is missing. A present but unsafe helper is never executed.
cat >> "$W/+MANIFEST" <<'HOOKS'
  post-install: <<EOS
R="${PKG_ROOTDIR:-}"
M="$R/var/db/qubes/fbsd-kernel.enabled"
H="$R/usr/local/sbin/qubes-fbsd-kernel"
[ ! -L "$M" ] || exit 1
[ -e "$M" ] || exit 0
[ -f "$M" ] && [ -f "$H" ] && [ ! -L "$H" ] && [ -x "$H" ] || exit 1
m=$(cat "$M") || exit 1
case "$m" in hvm|pvh) ;; *) echo "invalid mode in $M" >&2; exit 1 ;; esac
QUBES_ROOT="$R" "$H" enable "$m"
EOS
  pre-deinstall: <<EOS
R="${PKG_ROOTDIR:-}"
M="$R/var/db/qubes/fbsd-kernel.enabled"
F="$R/boot/loader.conf.local"
SV="$R/var/db/qubes/fbsd-kernel.saved"
H="$R/usr/local/sbin/qubes-fbsd-kernel"
p="$R/boot/kernel.qubes.prev/kernel"
for d in "$R/boot" "$R/boot/kernel.qubes.prev" "$R/var" "$R/var/db" "$R/var/db/qubes" "$R/var/backups"; do
	[ ! -L "$d" ] || exit 1
done
for x in "$M" "$F" "$SV" "$p"; do
	[ ! -L "$x" ] && { [ ! -e "$x" ] || [ -f "$x" ]; } || exit 1
done
if [ -e "$p" ]; then [ -s "$p" ] || exit 1; exit 0; fi
[ -e "$M" ] || [ -e "$F" ] || [ -e "$SV" ] || exit 0
if [ -L "$H" ] || [ -e "$H" ]; then
	[ -f "$H" ] && [ ! -L "$H" ] && [ -x "$H" ] || exit 1
	QUBES_ROOT="$R" "$H" disable --keep-mark
else
	QUBES_ROOT="$R" /bin/sh -s -- disable --keep-mark <<'FBSD_HELPER'
HOOKS
cat "$helper" >> "$W/+MANIFEST"
cat >> "$W/+MANIFEST" <<'HOOKS'
FBSD_HELPER
fi
EOS
  post-deinstall: <<EOS
R="${PKG_ROOTDIR:-}"
k="$R/boot/kernel.qubes/kernel"; p="$R/boot/kernel.qubes.prev/kernel"
if [ ! -f "$k" ] && { [ -L "$p" ] || [ -e "$p" ]; }; then
  [ ! -L "$R/boot" ] && [ ! -L "$R/boot/kernel.qubes" ] && [ ! -L "$R/boot/kernel.qubes.prev" ] || exit 1
  [ -f "$p" ] && [ ! -L "$p" ] && [ -s "$p" ] && [ ! -L "$k" ] || exit 1
  mkdir -p "$R/boot/kernel.qubes" && cp -p "$p" "$k" || exit 1
  echo "qubes-vm-kernel-xen: restored /boot/kernel.qubes.prev/kernel"
elif [ ! -f "$k" ]; then
  echo "qubes-vm-kernel-xen: removed and no /boot/kernel.qubes.prev/kernel to put back" >&2
fi
exit 0
EOS
}
HOOKS
pkg create -M "$W/+MANIFEST" -p "$W/plist" -r "$S" -o "$OUT" || die "pkg create"
P="$OUT/qubes-vm-kernel-xen-$VER.pkg"; [ -f "$P" ] || die "no $P"
cp "$W/+MANIFEST" "$OUT/qubes-vm-kernel-xen-$VER.MANIFEST"
echo "BUILD-KERN-PKG OK $P $(sha256 -q "$P")"
