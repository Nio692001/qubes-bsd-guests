#!/bin/sh
# On FreeBSD as root: BASE_IMG=... PKGDIR=... OUTDIR=... sh mkimg-tmplx-freebsd-rel.sh
# Use a trusted, cleanly shut down FreeBSD 15.1 Qubes base with dependencies
# already installed and a fresh output directory. Only the copy is mounted.
# LAB_REPO=0 (default) removes extra repository configuration. The local pkg database stays.
set -eu
die() { echo "MKIMG-FBSD-REL FAIL: $*" >&2; exit 1; }
verify_sha256_entry() {
	dir=$1; catfile=$2; rel=$3
	[ -f "$catfile" ] && [ ! -L "$catfile" ] && [ -s "$catfile" ] || return 1
	[ -f "$dir/$rel" ] && [ ! -L "$dir/$rel" ] || return 1
	want=$(LC_ALL=C awk -v f="$rel" '
		{
			line = $0
			sub(/\r$/, "", line)
			h = ""
			if (index(line, "SHA256 (" f ") = ") == 1) {
				h = substr(line, length("SHA256 (" f ") = ") + 1)
			} else if (length(line) > 66 && substr(line, 65, 2) == "  " && substr(line, 67) == f) {
				h = substr(line, 1, 64)
			} else if (length(line) > 65 && substr(line, 65, 1) == " " && substr(line, 66) == f) {
				h = substr(line, 1, 64)
			}
			if (h != "") {
				if (h !~ /^[0-9a-f]+$/ || length(h) != 64) { bad = 1; next }
				n++
				out = h
			}
		}
		END { if (bad || n != 1) exit 1; print out }
	' "$catfile") || return 1
	got=$(sha256 -q "$dir/$rel") || return 1
	[ "${#got}" = 64 ] && [ "$got" = "$want" ]
}
H=$(cd "$(dirname "$0")/.." && pwd)
LAB_REPO=${LAB_REPO:-0}
case "$LAB_REPO" in 0|1) ;; *) die "LAB_REPO must be 0 or 1" ;; esac
packages='qubes-vm-kernel-xen:15.1.0.5 qubes-vm-agent:0.1.4.19 qubes-vm-gui-agent:0.1.0.13 doas:6.4_1'
case "$#:${1:-}" in
1:--dry-run)
	echo "Copy BASE_IMG to OUTDIR, check GPT freebsd-boot efi freebsd-swap freebsd-ufs"
	echo "Mount msdosfs ESP read-only, require /EFI/BOOT/BOOTX64.EFI for PVH via ovmfxen"
	echo "Run ufs-trim.sh on unmounted UFS (trim: (-t) enabled), mount root"
	echo "Offline pkg add from PKGDIR: $packages (audio and doas required), LAB_REPO=$LAB_REPO"
	echo "Restore package-owned /usr/share/skel files that differ from the package database (from STOCK_ROOT, default /)"
	echo "quiet-login.sh, qubes-fbsd-kernel enable hvm (switch with qubes-fbsd-kernel enable pvh)"
	echo "Clean caches, logs and temporary files, zero free space, detach and hash raw and gz"
	echo "MKIMG-FBSD-REL DRY-RUN OK"
	exit 0 ;;
0:) ;;
*) die "usage: $0 [--dry-run]" ;;
esac

[ "$(uname -s)" = FreeBSD ] && [ "$(id -u)" = 0 ] || die "build requires FreeBSD root"
B=${BASE_IMG:?set BASE_IMG}
P=$(realpath "${PKGDIR:?set PKGDIR}")
[ -f "$B" ] && [ -s "$B" ] || die "missing base image"
[ "$(sha256 -q "$B")" = "${BASE_SHA256:?set BASE_SHA256}" ] || die "base image digest"
[ "$(sha256 -q "$P/SHA256")" = "${PKG_SHA256:?set PKG_SHA256 to the package catalogue digest}" ] || die "package catalogue digest"
for pair in $packages; do
	name=${pair%:*}; ver=${pair#*:}
	pkgfile=$P/$name-$ver.pkg
	verify_sha256_entry "$P" "$P/SHA256" "$name-$ver.pkg" || die "unverified package $pkgfile"
	[ "$(pkg query -F "$pkgfile" '%n-%v')" = "$name-$ver" ] || die "wrong package $pkgfile"
done
mkdir "${OUTDIR:?set OUTDIR to a new directory}"
O=$(cd "$OUTDIR" && pwd)
I=$O/tmplx-freebsd-rel.raw
M=$O/mnt
mkdir "$M"
md=; mounted=0; zero=; skelsums=; stocktmp=
cleanup() {
	[ -z "$skelsums" ] || rm -f "$skelsums"
	[ -z "$stocktmp" ] || rm -f "$stocktmp"
	[ -z "$zero" ] || rm -f "$zero"
	if [ "$mounted" = 1 ]; then umount "$M" || return 1; mounted=0; fi
	if [ -n "$md" ]; then mdconfig -d -u "$md" || return 1; md=; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
dd if="$B" of="$I" bs=1m conv=sparse status=none
md=$(mdconfig -a -t vnode -f "$I")
gpart show -p "$md" > "$O/gpart.txt"
grep -Eq '[[:space:]]GPT[[:space:]]' "$O/gpart.txt" || die "expected GPT"
partition() {
	awk -v type="$1" -v disk="$md" '
	    $4==type && $3 ~ ("^" disk "p[0-9]+$") {dev=$3; n++}
	    END {if (n!=1) exit 1; print "/dev/" dev}' "$O/gpart.txt" || die "expected one $1 partition"
}
partition freebsd-boot >/dev/null
partition freebsd-swap >/dev/null
esp=$(partition efi)
root=$(partition freebsd-ufs)
mount -t msdosfs -o ro "$esp" "$M"
mounted=1
[ -s "$M/EFI/BOOT/BOOTX64.EFI" ] || die "missing /EFI/BOOT/BOOTX64.EFI"
umount "$M"
mounted=0
sh "$H/base/ufs-trim.sh" "$root" || die "cannot enable TRIM"
tunefs -p "$root" 2>&1 | grep -Eq 'trim:.*\(-t\)[[:space:]]+enabled' || die "TRIM not enabled"
mount -t ufs "$root" "$M"
mounted=1
[ -f "$M/etc/rc.conf" ] && [ -d "$M/boot/kernel" ] || die "invalid template root"

for pair in $packages; do
	name=${pair%:*}; ver=${pair#*:}
	pkg -r "$M" add -f "$P/$name-$ver.pkg"
	[ "$(pkg -r "$M" query %v "$name")" = "$ver" ] || die "wrong installed $name"
done
[ -x "$M/usr/local/libexec/qubes/qubes-audio-agent" ] && [ -x "$M/usr/local/etc/rc.d/qubes_audio" ] ||
	die "agent package lacks audio"
verify_doas_install() {
	for d in usr usr/local usr/local/bin usr/local/etc; do
		[ -d "$M/$d" ] && [ ! -L "$M/$d" ] || die "unsafe $d"
	done
	[ -f "$M/usr/local/bin/doas" ] && [ ! -L "$M/usr/local/bin/doas" ] && [ -x "$M/usr/local/bin/doas" ] &&
		[ "$(stat -f %Mp%Lp:%Su:%Sg "$M/usr/local/bin/doas")" = 4755:root:wheel ] ||
		die "doas binary missing or wrong mode/owner"
	[ ! -e "$M/usr/local/etc/doas.conf" ] && [ ! -L "$M/usr/local/etc/doas.conf" ] ||
		die "template image must not ship /usr/local/etc/doas.conf"
	pkg -r "$M" check -s doas >/dev/null 2>&1 || die "doas files differ from package database"
}
verify_doas_install
if [ "$LAB_REPO" = 0 ]; then
	for rf in /usr/local/etc/pkg/repos/qubes.conf /usr/local/etc/pkg/keys/qubes-extra-repo.pub; do
		if pkg -r "$M" which -q "$rf" >/dev/null 2>&1; then
			echo "WARNING: $rf was package-owned (rebuild packages with LAB_REPO=0 so pkg check -s stays clean)" >&2
		fi
		rm -f "$M$rf"
	done
fi
if [ -n "${TRAY_ROOT:-}" ]; then
    bindir=/usr/local/libexec/qubes
    [ "$(sha256 -q "$TRAY_ROOT/SHA256")" = "${TRAY_SHA256:?set TRAY_SHA256 to the tray catalogue digest}" ] || die "tray catalogue digest"
    install -d -m 755 "$M$bindir"
    for f in qubes-network-control qubes-network-tray qubes-network-prompt; do
        verify_sha256_entry "$TRAY_ROOT" "$TRAY_ROOT/SHA256" "${bindir#/}/$f" || die "tray digest $f"
        mode=555
        [ "$f" != qubes-network-control ] || mode=500
        install -m "$mode" "$TRAY_ROOT$bindir/$f" "$M$bindir/$f"
    done
fi
# The stock login files are package-owned (FreeBSD-utilities). A base image
# with edited copies is repaired from STOCK_ROOT (default: this FreeBSD 15.1
# builder), and only with a copy whose SHA-256 matches the image's own
# package database. Then pkg check -s stays clean for them.
for dir in usr usr/share usr/share/skel; do
	[ -d "$M/$dir" ] && [ ! -L "$M/$dir" ] || die "unsafe $dir"
done
for file in "$M/usr/share/skel"/dot.profile "$M/usr/share/skel"/dot.login; do
	[ ! -L "$file" ] && [ ! -L "$file.pre-gui10b" ] || die "linked skeleton $file"
	rm -f "$file.pre-gui10b" || die "legacy backup $file"
done
skelsums=$(mktemp)
pkg -r "$M" query '%Fp %Fs' FreeBSD-utilities > "$skelsums" || die "cannot read FreeBSD-utilities"
fixed=0
while read -r f sum; do
	case $f in /usr/share/skel/*) ;; *) continue ;; esac
	[ ! -L "$M$f" ] && { [ ! -e "$M$f" ] || [ -f "$M$f" ]; } || die "unsafe skeleton $f"
	want=${sum#1\$}
	[ "$(sha256 -q "$M$f" 2>/dev/null)" = "$want" ] && continue
	src=${STOCK_ROOT:-}$f
	[ "$(sha256 -q "$src" 2>/dev/null)" = "$want" ] || { rm -f "$skelsums"; die "no stock copy of $f"; }
	stocktmp=$(mktemp "$M$f.XXXXXXXX") || die "temporary stock file"
	[ ! -L "$src" ] && install -o root -g wheel -m 644 "$src" "$stocktmp" &&
	    [ "$(sha256 -q "$stocktmp")" = "$want" ] && mv -f "$stocktmp" "$M$f" || die "cannot restore $f"
	stocktmp=
	echo "restored stock $f"
	fixed=$((fixed + 1))
done < "$skelsums"
rm -f "$skelsums"
pkg -r "$M" check -s FreeBSD-utilities >/dev/null 2>&1 || die "FreeBSD-utilities files differ from the package database"
echo "STOCK-SKEL OK restored $fixed"
sh "$H/base/quiet-login.sh" "$M"
pkg -r "$M" check -s FreeBSD-utilities >/dev/null 2>&1 || die "stock changed after quiet-login"
QUBES_ROOT="$M" "$M/usr/local/sbin/qubes-fbsd-kernel" enable hvm
grep -qx hvm "$M/var/db/qubes/fbsd-kernel.enabled" || die "HVM selection failed"

# Purge downloaded catalogues, never the installed-package database.
rm -rf "$M/var/db/pkg/repos" "$M"/var/db/pkg/repo-*.sqlite*
for dir in var/cache/pkg var/db/pkg/cache tmp var/tmp; do
	[ ! -d "$M/$dir" ] || find "$M/$dir" -mindepth 1 -delete
done
[ ! -d "$M/var/log" ] || find "$M/var/log" -type f -exec truncate -s 0 {} +
clean_instance() {
	for dir in etc etc/ssh var var/db var/db/entropy boot usr usr/home rw rw/home home.tmpl root; do
		[ ! -L "$M/$dir" ] || return 1
	done
	if [ -d "$M/etc/ssh" ]; then
		for file in "$M"/etc/ssh/ssh_host_*; do
			rm -f "$file" && [ ! -e "$file" ] && [ ! -L "$file" ] || return 1
		done
	fi
	for file in "$M/etc/hostid" "$M/etc/soii.key" "$M/etc/random.seed" \
	    "$M/var/db/host.random" "$M/var/db/random.seed" "$M/entropy"; do
		rm -f "$file" && [ ! -e "$file" ] && [ ! -L "$file" ] || return 1
	done
	if [ -d "$M/boot" ]; then
		rm -f "$M/boot/entropy" && [ ! -e "$M/boot/entropy" ] && [ ! -L "$M/boot/entropy" ] || return 1
	fi
	if [ -d "$M/var/db/entropy" ]; then
		for file in "$M"/var/db/entropy/*; do
			rm -f "$file" && [ ! -e "$file" ] && [ ! -L "$file" ] || return 1
		done
	else
		rm -f "$M/var/db/entropy" && [ ! -e "$M/var/db/entropy" ] && [ ! -L "$M/var/db/entropy" ] || return 1
	fi
	for parent in "$M" "$M/home" "$M/home.tmpl" "$M/usr/home" "$M/rw/home"; do
		[ ! -L "$parent" ] || continue
		if [ "$parent" = "$M" ]; then set -- "$M/root"; else set -- "$parent"/*; fi
		for home do
			[ -d "$home" ] && [ ! -L "$home" ] || continue
			for file in "$home"/.*history "$home"/.history_* "$home"/.sh_history.*; do
				rm -f "$file" && [ ! -e "$file" ] && [ ! -L "$file" ] || return 1
			done
		done
	done
}
clean_instance || die "per-instance cleanup"
zero=$(mktemp "$M/.qubes-zero.XXXXXX")
if LC_ALL=C dd if=/dev/zero of="$zero" bs=1m 2>"$O/zero.log"; then
	die "unexpected end of zero fill"
fi
grep -q 'No space left on device' "$O/zero.log" || die "zero fill failed (see zero.log)"
sync
rm -f "$zero"
zero=
cleanup || die "cannot detach image"
trap - EXIT HUP INT TERM
rmdir "$M"
raw=$(sha256 -q "$I") || die "raw digest"
[ "${#raw}" = 64 ] || die "raw digest"
gzip -n -6 -c "$I" > "$I.gz"
gz=$(sha256 -q "$I.gz") || die "gzip digest"
[ "${#gz}" = 64 ] || die "gzip digest"
printf '%s  %s\n' "$raw" "${I##*/}" "$gz" "${I##*/}.gz" > "$O/SHA256"
echo "MKIMG-FBSD-REL OK $raw $gz"
