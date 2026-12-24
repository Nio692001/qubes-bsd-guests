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
VER=${3:-15.1.0.5}
die() { echo "BUILD-KERN-PKG FAIL $*"; exit 1; }
for f in kernel SERIES BUILD.txt; do [ -s "$K/$f" ] || die "no $K/$f"; done
mkdir -p "$OUT"
W=$(mktemp -d "${TMPDIR:-/tmp}/kpkg-work.XXXXXX") || die mktemp
trap 'rm -rf "$W"' EXIT; trap 'exit 1' HUP INT TERM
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
full=0
if [ -d "$D" ]; then
	full=1
	set -- "$D"/*.ko
	[ -s "$1" ] && [ -s "$D/linker.hints" ] || die "incomplete module set in $D"
	[ -f "$D/kernel" ] && [ ! -L "$D/kernel" ] && cmp -s "$D/kernel" "$K/kernel" || die "module tree kernel missing or differs"
	for f in "$@" "$D/linker.hints"; do
		if [ -L "$f" ]; then
			case "$f" in *.ko) ;; *) die "invalid module file $f" ;; esac
			tgt=$(readlink "$f") || die "readlink $f"
			case "$tgt" in
			''|*/*|.*|*[!A-Za-z0-9._+-]*) die "unsafe module symlink $f -> $tgt" ;;
			*.ko) ;;
			*) die "unsafe module symlink $f -> $tgt" ;;
			esac
			[ -f "$D/$tgt" ] && [ ! -L "$D/$tgt" ] && [ -s "$D/$tgt" ] ||
				die "bad module symlink target $f -> $tgt"
			ln -s "$tgt" "$S/boot/kernel.qubes/${f##*/}" || die "module symlink $f"
			echo "/boot/kernel.qubes/${f##*/}" >> "$W/plist"
		else
			[ -s "$f" ] && [ -f "$f" ] || die "invalid module file $f"
			case "$f" in *.ko) mode=555 ;; *) mode=444 ;; esac
			stage "$mode" "$f" "/boot/kernel.qubes/${f##*/}"
		fi
	done
fi
KS=$(sha256 -q "$K/kernel")
rollback_hook() {
	{
		echo "action=$1 helper_name=qubes-fbsd-kernel kernel_dir=kernel.qubes full=$full incoming=$KS"
		cat "$H/kernel-rollback.sh"
	} >> "$W/+MANIFEST" || die "embed rollback hook"
}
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
EOM
# Embed the same disable implementation for recovery if the installed
# helper is missing. A present but unsafe helper is never executed.
rollback_hook save
cat >> "$W/+MANIFEST" <<'HOOKS'
EOS
  post-install: <<EOS
R="${PKG_ROOTDIR:-}"
for d in "$R/boot" "$R/boot/kernel.qubes" "$R/var" "$R/var/db" "$R/var/db/qubes" "$R/usr" "$R/usr/local" "$R/usr/local/sbin"; do
	[ ! -L "$d" ] || exit 1
done
[ ! -L "$R/usr/local/sbin/qubes-fbsd-kernel" ] || exit 1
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
[ ! -L "$H" ] || exit 1
HOOKS
rollback_hook check
cat >> "$W/+MANIFEST" <<'HOOKS'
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
HOOKS
rollback_hook restore
cat >> "$W/+MANIFEST" <<'HOOKS'
EOS
}
HOOKS
pkg create -M "$W/+MANIFEST" -p "$W/plist" -r "$S" -o "$OUT" || die "pkg create"
P="$OUT/qubes-vm-kernel-xen-$VER.pkg"; [ -f "$P" ] || die "no $P"
cp "$W/+MANIFEST" "$OUT/qubes-vm-kernel-xen-$VER.MANIFEST"
echo "BUILD-KERN-PKG OK $P $(sha256 -q "$P")"
