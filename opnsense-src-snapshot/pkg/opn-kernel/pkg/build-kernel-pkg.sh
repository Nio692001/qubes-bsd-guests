#!/bin/sh
# build-kernel-pkg.sh KDIR OUTDIR VERSION: qubes-vm-kernel-opnsense-VERSION.pkg (2026-12-12) from a kernel
# build-opn-kernel.sh made (KDIR holds kernel-opn267-pvh and BUILD.txt; the kernel's sha256 is checked against
# BUILD.txt). Installs /boot/kernel.pvh/kernel (0555) and /usr/local/sbin/qubes-opn-kernel, and BUILD.txt as
# /usr/local/share/qubes/opnsense-kernel/BUILD.txt. Installing changes no boot setting: 'qubes-opn-kernel enable [hvm|pvh]'
# does (marked block in /boot/loader.conf.local). Scripts: pre-install keeps the kernel it replaces as
# /boot/kernel.pvh.prev/kernel; post-install enables again when the choice is remembered (upgrade); pre-deinstall
# takes our block out of loader.conf.local (the image's kernel boots again) and keeps the remembered choice.
# For OPNsense 26.7 (pkg 2.3.1): legacy manifest form (../../qubes-vm-agent/repo/legacy-manifest.sh). Version scheme:
# 26.7.11_4: kernel and modules as 26.7.11_3; qubes-opn-kernel supports HVM qubes ('enable hvm', or plain 'enable' on an HVM qube:
#            kernel/module_path only, the qube's console kept) and PVH; post-install re-enables with the remembered mode word.
# 26.7.11_2: 26.7.11_1's kernel and modules unchanged; qubes-opn-kernel keeps the lines enable moves out and disable/pre-deinstall put them back.
# 26.7.11_1: opnsense/src 26.7.11 + Xen patch series + gntdev cleanup + the kernel's modules (build-opn-kernel-from-source.sh); PVH qubes only (qubes-opn-kernel refuses an HVM enable). 26.7_6 (9d35d0d base): void.
# 26.7_5: depends on qubes-vm-agent-opnsense (0.1.3.11+: net-qube pair staged for the next boot; 26.7_4: 0.1.3.10+: qubes-opn-netvm, which 'enable' calls for the net-qube pair).
# <OPNsense series>_<our revision>, e.g. 26.7_2 = stable/26.7 (opnsense/src) + our series, PVH kernel v2;
# a kernel from a later release tag (26.7.11 ...) sorts above it. Last line: BUILD-KPKG OK <pkg> <sha256> or FAIL.
set -eu
KD=${1:?KDIR}; OUT=${2:?OUTDIR}; VER=${3:?VERSION}; H=$(cd "$(dirname "$0")" && pwd)
die() { echo "BUILD-KPKG FAIL: $*"; exit 1; }
K=$KD/kernel-opn267-pvh; [ -f $K ] && [ -f $KD/BUILD.txt ] || die "no kernel-opn267-pvh / BUILD.txt in $KD"
ks=$(sha256 -q $K); grep -qx "kernel $ks" $KD/BUILD.txt || die "kernel $ks not the one BUILD.txt names"
file -b $K | grep -q 'ELF 64-bit.*FreeBSD' || die "not a FreeBSD ELF kernel"
W=$(mktemp -d "${TMPDIR:-/tmp}/kpkg.XXXXXX") || die mktemp; trap 'rm -rf "$W"' EXIT; trap 'exit 1' HUP INT TERM; S=$W/root
mkdir -p $S/boot/kernel.pvh $S/usr/local/sbin $S/usr/local/share/qubes/opnsense-kernel
install -m 555 $K $S/boot/kernel.pvh/kernel || die kernel
# 26.7_6: with the kernel's own modules when the build installed them (KDIR/root/boot/kernel.pvh, build-opn-kernel-from-source.sh):
# every .ko and linker.hints, 0555/0444; 'qubes-opn-kernel enable' puts /boot/kernel.pvh first in module_path
full=0
if [ -d "$KD/root/boot/kernel.pvh" ]; then
	full=1
	[ "$(sha256 -q "$KD/root/boot/kernel.pvh/kernel")" = "$ks" ] || die "KDIR/root/boot/kernel.pvh/kernel is not the kernel BUILD.txt names"
	for m in "$KD"/root/boot/kernel.pvh/*.ko; do
		if [ -L "$m" ]; then
			tgt=$(readlink "$m") || die "readlink $m"
			case "$tgt" in
			''|*/*|.*|*[!A-Za-z0-9._+-]*) die "unsafe module symlink $m -> $tgt" ;;
			*.ko) ;;
			*) die "unsafe module symlink $m -> $tgt" ;;
			esac
			[ -f "$KD/root/boot/kernel.pvh/$tgt" ] && [ ! -L "$KD/root/boot/kernel.pvh/$tgt" ] &&
				[ -s "$KD/root/boot/kernel.pvh/$tgt" ] || die "bad module symlink target $m -> $tgt"
			ln -s "$tgt" "$S/boot/kernel.pvh/${m##*/}" || die "module symlink $m"
		else
			[ -s "$m" ] && [ -f "$m" ] || die "no modules in $KD/root/boot/kernel.pvh"
			install -m 555 "$m" "$S/boot/kernel.pvh/" || die "module $m"
		fi
	done
	[ -s "$KD/root/boot/kernel.pvh/linker.hints" ] && [ ! -L "$KD/root/boot/kernel.pvh/linker.hints" ] || die "missing linker.hints"
	install -m 444 "$KD/root/boot/kernel.pvh/linker.hints" "$S/boot/kernel.pvh/" || die "linker.hints"
	for m in pf pflog pfsync carp if_enc; do [ -f "$S/boot/kernel.pvh/$m.ko" ] || die "module $m.ko missing"; done
	echo "modules: $(ls "$S"/boot/kernel.pvh/*.ko | wc -l | tr -d ' ')"
else
	[ "${ALLOW_NO_MODULES:-0}" = 1 ] || die "missing module dir $KD/root/boot/kernel.pvh (set ALLOW_NO_MODULES=1 only for kernel-only test builds)"
fi
install -m 555 $H/files/usr/local/sbin/qubes-opn-kernel $S/usr/local/sbin/qubes-opn-kernel || die helper
install -m 444 $KD/BUILD.txt $S/usr/local/share/qubes/opnsense-kernel/BUILD.txt || die build.txt
rollback_hook() {
	{
		echo "action=$1 helper_name=qubes-opn-kernel kernel_dir=kernel.pvh full=$full incoming=$ks"
		cat "$H/kernel-rollback.sh"
	} >> "$W/+MANIFEST" || die "embed rollback hook"
}
cat > $W/+MANIFEST <<EOM
name: "qubes-vm-kernel-opnsense"
version: "$VER"
origin: "sysutils/qubes-vm-kernel-opnsense"
comment: "Qubes OS kernel for OPNsense qubes (PVH-capable)"
desc: <<EOD
OPNsense 26.7 SMP kernel for Qubes OS qubes: $(head -1 $KD/BUILD.txt | cut -c1-200)
Installed as /boot/kernel.pvh/kernel beside the image's own kernel; booted only after 'qubes-opn-kernel enable [hvm|pvh]'.
Built from source with qubes-bsd-guests (pkg/opn-kernel); not an upstream OPNsense or Qubes package.
EOD
maintainer: "qubes-bsd-guests@users.noreply.invalid"
www: "https://www.qubes-os.org/"
abi: "FreeBSD:15:amd64"
arch: "freebsd:15:x86:64"
prefix: "/"
licenselogic: "single"
licenses: [ "BSD2CLAUSE" ]
deps: {
  "qubes-vm-agent-opnsense": { origin: "sysutils/qubes-vm-agent", version: "0.1.3.11" },
}
EOM
cat >> $W/+MANIFEST <<'EOM'
scripts: {
  pre-install: <<EOS
R="${PKG_ROOTDIR:-}"
EOM
rollback_hook save
cat >> "$W/+MANIFEST" <<'EOM'
EOS
  post-install: <<EOS
R="${PKG_ROOTDIR:-}"
for d in "$R/boot" "$R/boot/kernel.pvh" "$R/var" "$R/var/db" "$R/var/db/qubes" "$R/usr" "$R/usr/local" "$R/usr/local/sbin"; do
	[ ! -L "$d" ] || exit 1
done
[ ! -L "$R/usr/local/sbin/qubes-opn-kernel" ] || exit 1
M="$R/var/db/qubes/opn-kernel.enabled"
m=
if [ -L "$M" ] || [ -e "$M" ]; then
	if [ ! -f "$M" ] || [ -L "$M" ]; then
		echo "qubes-vm-kernel-opnsense: FAILED: $M is not a regular file" >&2
		exit 1
	fi
	m=$(cat "$M") || { echo "qubes-vm-kernel-opnsense: FAILED to read opn-kernel.enabled" >&2; exit 1; }
	case "$m" in
	hvm|pvh) ;;
	*) echo "qubes-vm-kernel-opnsense: FAILED: invalid mode in $M" >&2; exit 1 ;;
	esac
fi
case "$m" in
hvm)
	QUBES_ROOT="$R" "$R/usr/local/sbin/qubes-opn-kernel" enable hvm
	rc=$?
	if [ "$rc" -ne 0 ]; then
		echo "qubes-vm-kernel-opnsense: FAILED to re-enable (hvm) rc=$rc" >&2
		exit 1
	fi ;;
pvh)
	QUBES_ROOT="$R" "$R/usr/local/sbin/qubes-opn-kernel" enable pvh || { echo "qubes-vm-kernel-opnsense: FAILED to re-enable (pvh)" >&2; exit 1; } ;;
*)
	echo "qubes-vm-kernel-opnsense: kernel in /boot/kernel.pvh, not booted until: qubes-opn-kernel enable [hvm|pvh]" ;;
esac
exit 0
EOS
  pre-deinstall: <<EOS
R="${PKG_ROOTDIR:-}"
F="$R/boot/loader.conf.local"
M="$R/var/db/qubes/opn-kernel.enabled"
SV="$R/var/db/qubes/opn-kernel.saved"
H="$R/usr/local/sbin/qubes-opn-kernel"
for d in "$R/boot" "$R/boot/kernel.pvh" "$R/boot/kernel.pvh.prev" "$R/var" "$R/var/db" "$R/var/db/qubes" "$R/var/backups" "$R/usr" "$R/usr/local" "$R/usr/local/sbin"; do
	[ ! -L "$d" ] || exit 1
done
[ ! -L "$H" ] && [ ! -L "$M" ] || exit 1
if [ -x "$H" ]; then
	[ -f "$H" ] || exit 1
	QUBES_ROOT="$R" "$H" disable --keep-mark || exit 1
	exit 0
fi
# Run the exact same locked disable path if the helper is unavailable.
if ! QUBES_ROOT="$R" /bin/sh -s -- disable --keep-mark <<'OPN_HELPER'
EOM
cat "$H/files/usr/local/sbin/qubes-opn-kernel" >> "$W/+MANIFEST"
cat >> "$W/+MANIFEST" <<'EOM'
OPN_HELPER
then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local" >&2
	exit 1
fi
echo "qubes-vm-kernel-opnsense: restored loader.conf.local via inline fallback" >&2
EOS
  post-deinstall: <<EOS
EOM
rollback_hook restore
cat >> "$W/+MANIFEST" <<'EOM'
EOS
}
EOM
( cd "$S" && find . \( -type f -o -type l \) | sed 's|^\.||' | sort ) | while read -r f; do
	if [ -L "$S$f" ]; then echo "$f"
	else echo "@(root,wheel,$(stat -f %Lp "$S$f")) $f"; fi
done > "$W/plist"
echo "@dir(root,wheel,0755) /boot/kernel.pvh" >> "$W/plist"
bad=$(find "$S" \( -type f -o -type d \) \( -perm -002 -o -perm -020 \) | sed "s|^$S||"); [ -z "$bad" ] || die "group/world writable: $bad"
mkdir -p $OUT && pkg create -M $W/+MANIFEST -p $W/plist -r $S -o $OUT || die "pkg create"
P=$OUT/qubes-vm-kernel-opnsense-$VER.pkg; [ -f $P ] || die "no $P"
if [ "${LEGACY:-1}" = 1 ]; then lo=$(sh $H/../../qubes-vm-agent/repo/legacy-manifest.sh $P) || { echo "$lo"; die legacy-manifest; }; echo "$lo" | tail -1; fi
cp $W/+MANIFEST $OUT/qubes-vm-kernel-opnsense-$VER.MANIFEST; cp $W/plist $OUT/qubes-vm-kernel-opnsense-$VER.plist
echo "size $(stat -f %z $P)"
echo "BUILD-KPKG OK $P $(sha256 -q $P)"
