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
set -u
KD=${1:?KDIR}; OUT=${2:?OUTDIR}; VER=${3:?VERSION}; H=$(cd "$(dirname "$0")" && pwd)
die() { echo "BUILD-KPKG FAIL: $*"; exit 1; }
K=$KD/kernel-opn267-pvh; [ -f $K ] && [ -f $KD/BUILD.txt ] || die "no kernel-opn267-pvh / BUILD.txt in $KD"
ks=$(sha256 -q $K); grep -qx "kernel $ks" $KD/BUILD.txt || die "kernel $ks not the one BUILD.txt names"
file -b $K | grep -q 'ELF 64-bit.*FreeBSD' || die "not a FreeBSD ELF kernel"
W=$(mktemp -d "${TMPDIR:-/tmp}/kpkg.XXXXXX") || die mktemp; trap 'rm -rf "$W"' EXIT; S=$W/root
mkdir -p $S/boot/kernel.pvh $S/usr/local/sbin $S/usr/local/share/qubes/opnsense-kernel
install -m 555 $K $S/boot/kernel.pvh/kernel || die kernel
# 26.7_6: with the kernel's own modules when the build installed them (KDIR/root/boot/kernel.pvh, build-opn-kernel-from-source.sh):
# every .ko and linker.hints, 0555/0444; 'qubes-opn-kernel enable' puts /boot/kernel.pvh first in module_path
if [ -d "$KD/root/boot/kernel.pvh" ]; then
	[ "$(sha256 -q "$KD/root/boot/kernel.pvh/kernel")" = "$ks" ] || die "KDIR/root/boot/kernel.pvh/kernel is not the kernel BUILD.txt names"
	for m in "$KD"/root/boot/kernel.pvh/*.ko; do
		[ -f "$m" ] || die "no modules in $KD/root/boot/kernel.pvh"
		install -m 555 "$m" "$S/boot/kernel.pvh/" || die "module $m"
	done
	[ -s "$KD/root/boot/kernel.pvh/linker.hints" ] || die "missing linker.hints"
	install -m 444 "$KD/root/boot/kernel.pvh/linker.hints" "$S/boot/kernel.pvh/" || die "linker.hints"
	for m in pf pflog pfsync carp if_enc; do [ -f "$S/boot/kernel.pvh/$m.ko" ] || die "module $m.ko missing"; done
	echo "modules: $(ls "$S"/boot/kernel.pvh/*.ko | wc -l | tr -d ' ')"
else
	[ "${ALLOW_NO_MODULES:-0}" = 1 ] || die "missing module dir $KD/root/boot/kernel.pvh (set ALLOW_NO_MODULES=1 only for kernel-only test builds)"
fi
install -m 555 $H/files/usr/local/sbin/qubes-opn-kernel $S/usr/local/sbin/qubes-opn-kernel || die helper
install -m 444 $KD/BUILD.txt $S/usr/local/share/qubes/opnsense-kernel/BUILD.txt || die build.txt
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
if [ -f "$R/boot/kernel.pvh/kernel" ]; then
	mkdir -p "$R/boot/kernel.pvh.prev" && cp -p "$R/boot/kernel.pvh/kernel" "$R/boot/kernel.pvh.prev/kernel" || { echo "qubes-vm-kernel-opnsense: FAILED to save previous kernel" >&2; exit 1; }
	echo "qubes-vm-kernel-opnsense: the kernel it replaces is kept as /boot/kernel.pvh.prev/kernel"
fi
exit 0
EOS
  post-install: <<EOS
R="${PKG_ROOTDIR:-}"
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
if [ -x "$R/usr/local/sbin/qubes-opn-kernel" ]; then
	QUBES_ROOT="$R" "$R/usr/local/sbin/qubes-opn-kernel" disable --keep-mark || { echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
	exit 0
fi
if { [ -L "$F.qsv" ] || [ -e "$F.qsv" ]; } && { [ ! -f "$F.qsv" ] || [ -L "$F.qsv" ]; }; then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local ($F.qsv is not a regular file); check /boot/loader.conf.local before rebooting" >&2
	exit 1
fi
rm -f "$F.qsv" 2>/dev/null && [ ! -e "$F.qsv" ] && [ ! -L "$F.qsv" ] || { echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
if { [ -L "$F.qtmp" ] || [ -e "$F.qtmp" ]; } && { [ ! -f "$F.qtmp" ] || [ -L "$F.qtmp" ]; }; then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local ($F.qtmp is not a regular file); check /boot/loader.conf.local before rebooting" >&2
	exit 1
fi
rm -f "$F.qtmp" 2>/dev/null && [ ! -e "$F.qtmp" ] && [ ! -L "$F.qtmp" ] || { echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
if { [ -L "$F" ] || [ -e "$F" ]; } && { [ ! -f "$F" ] || [ -L "$F" ]; }; then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local ($F is not a regular file); check /boot/loader.conf.local before rebooting" >&2
	exit 1
fi
if { [ -L "$SV" ] || [ -e "$SV" ]; } && { [ ! -f "$SV" ] || [ -L "$SV" ]; }; then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local ($SV is not a regular file); check /boot/loader.conf.local before rebooting" >&2
	exit 1
fi
[ -e "$M" ] || [ -e "$F" ] || [ -e "$SV" ] || exit 0
B="# >>> qubes-vm-kernel-opnsense (qubes-opn-kernel enable; remove with qubes-opn-kernel disable)"
E="# <<< qubes-vm-kernel-opnsense"
IS_PVH_AWK='
function normpath(p,   abs, n, segs, i, s, d, out, res) {
	sub(/^[ \t]+/, "", p); sub(/[ \t]+$/, "", p)
	if (p == "") return ""
	abs = (substr(p, 1, 1) == "/") ? 1 : 0
	n = split(p, segs, "/")
	d = 0
	for (i = 1; i <= n; i++) {
		s = segs[i]
		if (s == "" || s == ".") continue
		if (s == "..") {
			if (d > 0 && out[d] != "..") d--
			else if (!abs) out[++d] = ".."
			continue
		}
		out[++d] = s
	}
	res = abs ? "/" : ""
	for (i = 1; i <= d; i++) res = res (i > 1 ? "/" : "") out[i]
	return res
}
function is_pvh_path(p,   np) {
	np = normpath(p)
	if (np == "kernel.pvh" || np == "/boot/kernel.pvh" || np == "boot/kernel.pvh") return 1
	if (substr(np, 1, 11) == "kernel.pvh/" || substr(np, 1, 17) == "/boot/kernel.pvh/" || substr(np, 1, 16) == "boot/kernel.pvh/") return 1
	return 0
}
function is_pvh(line,   l, eq, key, r, q, i, len, c, val, n, parts, k) {
	l = line; sub(/\r$/, "", l); sub(/^[ \t]+/, "", l)
	if (l == "" || substr(l, 1, 1) == "#") return 0
	eq = index(l, "="); if (eq <= 1) return 0
	key = substr(l, 1, eq - 1); sub(/[ \t]+$/, "", key)
	if (key != "kernel" && key != "module_path") return 0
	r = substr(l, eq + 1); sub(/^[ \t]+/, "", r)
	q = substr(r, 1, 1); val = ""; len = length(r)
	if (q == "\"" || q == "\047") {
		for (i = 2; i <= len; i++) {
			c = substr(r, i, 1)
			if (c == "\\" && i < len) { i++; val = val substr(r, i, 1) }
			else if (c == q) break
			else val = val c
		}
	} else {
		for (i = 1; i <= len; i++) {
			c = substr(r, i, 1)
			if (c == "#" || c == " " || c == "\t") break
			if (c == "\\" && i < len) { i++; val = val substr(r, i, 1) }
			else val = val c
		}
	}
	if (key == "kernel") return is_pvh_path(val)
	n = split(val, parts, ";")
	for (k = 1; k <= n; k++) {
		if (is_pvh_path(parts[k])) return 1
	}
	return 0
}
'
changed=0
if [ -e "$F" ]; then
	(
	awk -v b="$B" -v e="$E" "$IS_PVH_AWK"'
	function pvh_opt_idx(s) {
		if (s == "console=\"efi\"") return 1
		if (s == "boot_serial=\"NO\"") return 2
		if (s == "boot_multicons=\"NO\"") return 3
		if (s == "autoboot_delay=\"-1\"") return 4
		if (s == "beastie_disable=\"YES\"") return 5
		return 0
	}
	function damaged_prefix_len(   i, l1, l2, s, lastp, idx) {
		if (blkn < 2) return 0
		l1 = blk[1]; sub(/[ \t\r]+$/, "", l1)
		l2 = (blkn >= 3 ? blk[2] : ""); sub(/[ \t\r]+$/, "", l2)
		if (l1 != "kernel=\"kernel.pvh\"") return 0
		if (l2 != "module_path=\"/boot/kernel.pvh;/boot/kernel;/boot/modules\"" && pvh_opt_idx(l2) == 0) return 0
		i = (l2 == "module_path=\"/boot/kernel.pvh;/boot/kernel;/boot/modules\"" ? 3 : 2)
		lastp = 0
		while (i < blkn) {
			s = blk[i]; sub(/[ \t\r]+$/, "", s)
			idx = pvh_opt_idx(s)
			if (idx > lastp) { lastp = idx; i++; continue }
			break
		}
		return i
	}
	function emit(line) { if (is_pvh(line)) changed = 1; else print line }
	function flush_unclosed(   i, d) {
		d = damaged_prefix_len()
		if (d > 0) {
			changed = 1
			for (i = d; i < blkn; i++) emit(blk[i])
			return
		}
		print blk[0]
		for (i = 1; i < blkn; i++) emit(blk[i])
	}
	{
		l = $0; sub(/\r$/, "", l)
		if (!inblk && l == b) { inblk = 1; blkn = 0; blk[blkn++] = $0; next }
		if (inblk) {
			if (l == e) { inblk = 0; blkn = 0; changed = 1; next }
			if (l == b) {
				flush_unclosed()
				blkn = 0
				blk[blkn++] = $0
				next
			}
			blk[blkn++] = $0; next
		}
		emit($0)
	}
	END {
		if (inblk) flush_unclosed()
		exit (changed ? 10 : 0)
	}
	' "$F" > "$F.qtmp"
	)
	arc=$?
	if [ "$arc" -eq 10 ]; then
		changed=1
	elif [ "$arc" -ne 0 ]; then
		rm -f "$F.qtmp" 2>/dev/null
		echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local; check /boot/loader.conf.local before rebooting" >&2
		exit 1
	fi
fi
has_sv=0
if [ -s "$SV" ]; then
	(
	awk "$IS_PVH_AWK"'
	!is_pvh($0) { print }
	' "$SV" > "$F.qsv"
	) || { rm -f "$F.qtmp" "$F.qsv" 2>/dev/null; echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to filter saved lines; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
	[ -s "$F.qsv" ] && has_sv=1
fi
if [ "$changed" -eq 0 ] && [ ! -e "$M" ] && [ ! -e "$SV" ] && [ ! -L "$SV" ]; then
	rm -f "$F.qtmp" "$F.qsv" 2>/dev/null && [ ! -e "$F.qtmp" ] && [ ! -L "$F.qtmp" ] && [ ! -e "$F.qsv" ] && [ ! -L "$F.qsv" ] || { echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to clean staging files; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
	exit 0
fi
if [ "$changed" -eq 1 ] || [ "$has_sv" -eq 1 ]; then
	( [ -f "$F.qtmp" ] || : > "$F.qtmp" ) 2>/dev/null &&
	( [ "$has_sv" -eq 0 ] || cat "$F.qsv" >> "$F.qtmp" ) 2>/dev/null &&
	chmod 644 "$F.qtmp" && mv "$F.qtmp" "$F" || { rm -f "$F.qtmp" "$F.qsv" 2>/dev/null; echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to restore loader.conf.local; check /boot/loader.conf.local before rebooting" >&2; exit 1; }
fi
if ! { rm -f "$F.qtmp" "$F.qsv" "$SV" 2>/dev/null && [ ! -e "$F.qtmp" ] && [ ! -L "$F.qtmp" ] && [ ! -e "$F.qsv" ] && [ ! -L "$F.qsv" ] && [ ! -e "$SV" ] && [ ! -L "$SV" ]; }; then
	echo "qubes-vm-kernel-opnsense: CRITICAL: FAILED to remove saved state $SV after restoring loader.conf.local" >&2
	exit 1
fi
echo "qubes-vm-kernel-opnsense: WARNING: helper missing or not executable; restored loader.conf.local via inline fallback" >&2
exit 0
EOS
}
EOM
( cd $S && find . -type f | sed 's|^\.||' | sort ) | while read -r f; do echo "@(root,wheel,$(stat -f %Lp $S$f)) $f"; done > $W/plist
echo "@dir(root,wheel,0755) /boot/kernel.pvh" >> $W/plist
bad=$(find $S \( -perm -002 -o -perm -020 \) | sed "s|^$S||"); [ -z "$bad" ] || die "group/world writable: $bad"
mkdir -p $OUT && pkg create -M $W/+MANIFEST -p $W/plist -r $S -o $OUT || die "pkg create"
P=$OUT/qubes-vm-kernel-opnsense-$VER.pkg; [ -f $P ] || die "no $P"
if [ "${LEGACY:-1}" = 1 ]; then lo=$(sh $H/../../qubes-vm-agent/repo/legacy-manifest.sh $P) || { echo "$lo"; die legacy-manifest; }; echo "$lo" | tail -1; fi
cp $W/+MANIFEST $OUT/qubes-vm-kernel-opnsense-$VER.MANIFEST; cp $W/plist $OUT/qubes-vm-kernel-opnsense-$VER.plist
echo "size $(stat -f %z $P)"
echo "BUILD-KPKG OK $P $(sha256 -q $P)"
