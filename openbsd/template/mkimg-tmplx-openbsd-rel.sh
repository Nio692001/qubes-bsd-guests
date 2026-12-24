#!/bin/ksh
# mkimg-tmplx-openbsd-rel.sh builds the OpenBSD 8.0 Drop 2.2 template.
# Kernel 8.0.35.12, VM agent 0.1.6.22, GUI agent 0.1.0.14.
# One MBR image boots HVM (SeaBIOS, biosboot and /boot on 0xa6) and
# PVH (OvmfXen, BOOTX64.EFI on the existing 0xef EFI system partition).
# The base must already have both partitions, with the ESP at disklabel i.
# SKIP_ESP=1 leaves the ESP untouched for an HVM-only build.
# DRYRUN=1 checks inputs without attaching or modifying an image.
# BASE and BSUM specify the base image and its SHA-256. WORK holds the
# image, mounts and log. XSETS contains the signed X sets and SHA256.sig.
# REPO_SHA256 pins the local REPO/SHA256 catalogue. KSHA pins the installed bsd.xen.
# TAG and IMGNAME select the log tag and output filename stem.
B=${BASE:?set BASE}; BSUM=${BSUM:?set BSUM}
TAG=${TAG:-img-tmplx-obsd-rel1}; W=${WORK:?set WORK}; I=$W/${IMGNAME:-obsd-img-tmplx-rel1}.raw; M=$W/mnt; IN=${XSETS:?set XSETS}; V=vnd3
REPO=${REPO:?set REPO}
ESP=$W/esp
VND_ATTACHED=0 MNT_ATTACHED=0 ESP_MOUNTED=0 TEMP_REPO_KEY=
mkdir -p "$W/log" "$M" || exit 1
exec > "$W/log/mk$TAG.log" 2>&1
set -x
stop_readvertise() {
	# Scope process discovery to this mounted filesystem, never the builder.
	holders=$(fstat -f "$M") || return 1
	pids=$(pgrep -U 0 -f '(^|/)qubes-readvertise([[:space:]]|$)'); result=$?
	[ "$result" -le 1 ] || return 1
	for pid in $pids; do
		printf '%s\n' "$holders" | awk -v p="$pid" '$1=="root" && $3==p {found=1} END {exit !found}' || continue
		kill -TERM "$pid" || return 1
		n=0
		while kill -0 "$pid" 2>/dev/null; do
			[ "$n" -lt 10 ] || return 1
			sleep 1; n=$((n+1))
		done
	done
}
fail() {
	set +x
	trap '' HUP INT TERM
	echo "MKIMG-TMPLX: FAIL $1"
	if [ "$ESP_MOUNTED" = 1 ]; then umount "$ESP" && ESP_MOUNTED=0; fi
	if [ "$MNT_ATTACHED" = 1 ]; then
		[ -z "${TEMP_REPO_KEY:-}" ] || rm -f "$TEMP_REPO_KEY"
		[ -z "${zero:-}" ] || rm -f "$zero"
		stop_readvertise
	fi
	if [ "$MNT_ATTACHED" = 1 ]; then umount "$M" && MNT_ATTACHED=0; fi
	if [ "$VND_ATTACHED" = 1 ]; then
		if [ "$ESP_MOUNTED" = 0 ] && [ "$MNT_ATTACHED" = 0 ]; then
			vnconfig -u "$V"
		else
			echo "Leaving $V attached because a filesystem is still mounted"
		fi
	fi
	exit 1
}
trap 'fail interrupted' HUP INT TERM
echo "start $(date)"
vnconfig -l | grep -q "^$V: not in use" || fail "$V-busy"
[ "$(sha256 -q $B)" = "$BSUM" ] || fail pin-base
(cd $IN && signify -C -p /etc/signify/openbsd-80-base.pub -x $IN/SHA256.sig xbase80.tgz xfont80.tgz xserv80.tgz xshare80.tgz) || fail signify-x
validate_repo_key() {
	[ -f "$1" ] && [ ! -L "$1" ] || return 1
	name=${1##*/}
	case "$name" in
	*[!A-Za-z0-9._-]*|openbsd-*) return 1 ;;
	*-pkg.pub) [ "$name" != "-pkg.pub" ] || return 1 ;;
	*) return 1 ;;
	esac
}
select_package() {
	# Release versions are dotted decimal. Reject ambiguous suffixes.
	perl -e '
		my ($dir,$name)=@ARGV;
		opendir my $dh,$dir or die;
		my @v=grep { /^\Q$name\E-[0-9]+(?:\.[0-9]+)*\.tgz$/ } readdir $dh;
		exit 1 unless @v;
		sub parts { my $s=shift; $s =~ s/^\Q$name\E-//; $s =~ s/\.tgz$//; return pack("N*",split /\./,$s) }
		@v=sort { parts($b) cmp parts($a) } @v;
		print "$dir/$v[0]\n";
	' "$REPO" "$1"
}
A=$(select_package qubes-vm-agent) || fail agent-package
G=$(select_package qubes-vm-gui-agent) || fail gui-package
[ -n "$A" ] && [ -n "$G" ] && [ -f $REPO/SHA256 ] || fail "no-catalogue-$REPO"
(cd "$REPO" && sha256 -C SHA256 *.tgz) || fail catalogue-sums
if [ -n "${REPO_KEY:-}" ]; then
	case "$REPO_KEY" in /*) ;; *) REPO_KEY=$PWD/$REPO_KEY ;; esac
	validate_repo_key "$REPO_KEY" || fail repo-key
	(cd "$REPO" && signify -C -p "$REPO_KEY" -x SHA256.sig *.tgz) || fail catalogue-signature
else
	[ -n "${REPO_SHA256:-}" ] && [ "$(sha256 -q "$REPO/SHA256")" = "$REPO_SHA256" ] || fail catalogue-pin
fi
[ -z "${DRYRUN:-}" ] || { set +x; echo "MKIMG-TMPLX: dry run ok (agent ${A##*/}, gui ${G##*/})"; exit 0; }
[ -n "${KSHA:-}" ] || fail missing-KSHA
rm -f "$I"; cp "$B" "$I" || fail copy
vnconfig "$V" "$I" || fail vnconfig
VND_ATTACHED=1
mount /dev/${V}a "$M" || fail mount
MNT_ATTACHED=1

# Only partition i is formatted. Keep the MBR and OpenBSD boot blocks intact.
if [ "${SKIP_ESP:-0}" != 1 ]; then
	loader=$M/usr/mdec/BOOTX64.EFI
	[ -f "$loader" ] && [ ! -L "$loader" ] && [ -s "$loader" ] || fail missing-BOOTX64.EFI
	label=$(disklabel "$V") || fail disklabel
	printf '%s\n' "$label" | awk '$1=="i:" && $4=="MSDOS" {ok=1} END {exit !ok}' || fail missing-esp
	esp_range=$(printf '%s\n' "$label" | awk '$1=="i:" {print $3, $2}')
	fdisk "$V" | awk -v range="$esp_range" '
	    {sub(/^[[:space:]]*\*/, ""); if (toupper($2)!="EF" && toupper($2)!="0XEF") next
	     sub(/^.*\[/, ""); sub(/\].*$/, ""); gsub(/[:-]/," ")
	     if (($1 " " $2)==range) ok=1}
	    END {exit !ok}' || fail esp-mbr
	mkdir -p "$ESP" || fail mkdir-esp
	newfs -t msdos /dev/r${V}i || fail newfs-esp
	mount -t msdos /dev/${V}i "$ESP" || fail mount-esp
	ESP_MOUNTED=1
	mkdir -p "$ESP/EFI/BOOT" || fail mkdir-boot
	boot=$ESP/EFI/BOOT/BOOTX64.EFI
	install -m 0644 "$loader" "$boot" || fail install-efi
	[ -s "$boot" ] && cmp -s "$loader" "$boot" || fail verify-efi
	sum=$(sha256 -q "$boot") || fail sha256-efi
	size=$(wc -c < "$boot") || fail size-efi
	echo "BOOTX64.EFI SHA-256 $sum ($size bytes)"
	umount "$ESP" || fail umount-esp
	ESP_MOUNTED=0
fi

# the X sets, as an installed system has them
for s in xbase xfont xserv xshare; do tar -xzphf $IN/${s}80.tgz -C $M || fail x-$s; done
# fontconfig's conf.d links from the base's own xetc (sysmerge's copy)
for l in $(tar tzf $M/var/sysmerge/xetc.tgz | grep '^\./etc/fonts/conf\.d/.*\.conf$'); do
	[ -e $M/${l#./} ] || (cd $M/ && tar xzpf var/sysmerge/xetc.tgz "$l") || fail "fontconf-$l"
done
[ -e $M/etc/fonts/conf.d/60-latin.conf ] || fail fontconf
chroot $M /usr/bin/env PATH=/usr/X11R6/bin:/usr/bin:/bin /usr/X11R6/bin/fc-cache -s > /dev/null 2>&1
# Optional offline firmware for a network provider. Verify the signed
# OpenBSD catalogue using the guest release key before installing.
if [ -n "${FW80:-}" ]; then
    (cd "$FW80" && signify -C -p "$M/etc/signify/openbsd-80-fw.pub" \
        -x SHA256.sig iwm-firmware-20240410.tgz iwx-firmware-20251021p0.tgz) || fail firmware-signature
    DESTDIR="$M" /usr/sbin/fw_update -p "$FW80" iwm iwx || fail firmware-install
    [ -s "$M/etc/firmware/iwm-8265-36" ] || fail firmware-8265
fi
# the packaged agent, kernel and GUI agent, signed, from a copy of the catalogue
rm -rf "$M/tmp/qrepo" "$M/tmp/qadopt" || fail repo-clean
mkdir -p "$M/tmp/qrepo" "$M/tmp/qadopt" || fail repo-dir
cp "$REPO"/*.tgz "$REPO"/SHA256* "$M/tmp/qrepo/" || fail repo-copy
if [ -n "${REPO_KEY:-}" ]; then
	(cd "$M/tmp/qrepo" && signify -C -p "$REPO_KEY" -x SHA256.sig *.tgz) || fail staged-signature
	[ -d "$M/etc/signify" ] && [ ! -L "$M/etc/signify" ] || fail signify-dir
	rk_dest=$M/etc/signify/${REPO_KEY##*/}
	[ ! -L "$rk_dest" ] && [ ! -d "$rk_dest" ] || fail repo-key-dest
	rm -f "$rk_dest" && install -m 0444 "$REPO_KEY" "$rk_dest" || fail repo-key-install
	TEMP_REPO_KEY=$rk_dest
else
	[ "$(sha256 -q "$M/tmp/qrepo/SHA256")" = "$REPO_SHA256" ] &&
	    (cd "$M/tmp/qrepo" && sha256 -C SHA256 *.tgz) || fail staged-digest
fi
tar xzf "$M/tmp/qrepo/${A##*/}" -C "$M/tmp/qadopt" sbin/qubes-adopt || fail adopt-from-agent-tgz
chroot "$M" /usr/bin/env PKG_PATH=file:///tmp/qrepo/ /bin/ksh /tmp/qadopt/sbin/qubes-adopt "/tmp/qrepo/${A##*/}" || fail adopt-agent
chroot "$M" /usr/bin/env PKG_PATH=file:///tmp/qrepo/ /bin/ksh /usr/local/sbin/qubes-adopt "/tmp/qrepo/${G##*/}" || fail adopt-gui
rm -rf $M/tmp/qrepo $M/tmp/qadopt
if [ -n "${TEMP_REPO_KEY:-}" ]; then
	rm -f "$TEMP_REPO_KEY" && [ ! -e "$TEMP_REPO_KEY" ] && [ ! -L "$TEMP_REPO_KEY" ] || fail signing-key-cleanup
	TEMP_REPO_KEY=
fi
chroot $M /usr/sbin/pkg_info -q | grep -q "^${G##*/}" || chroot $M /usr/sbin/pkg_info -q | grep -q "^$(basename ${G%.tgz})" || fail gui-not-registered
echo $TAG > $M/etc/qubes-tmplx-tag
# release 2 (tester drop 2): the kernel the package installed (KSHA, the sha256 of the release bsd.xen)
[ "$(sha256 -q $M/bsd.xen)" = "${KSHA:?KSHA}" ] || fail "kernel-$(sha256 -q $M/bsd.xen | cut -c1-8)"
# drop 2 ships no package repository of its own: the agent's sample /etc/qubes/pkg-repo.conf stays off (url empty)
[ "$(grep -c '^url=' $M/etc/qubes/pkg-repo.conf)" = 1 ] && grep -q '^url=$' $M/etc/qubes/pkg-repo.conf || fail pkg-repo-url-set
# tester bug (drop 1): pkg_add -u typed in the template went direct (no netvm) and failed; only the agent's update
# runner set the updates proxy. Login shells in a TEMPLATE now get the proxy too (app qubes have a netvm).
[ ! -L "$M/etc/profile" ] || fail linked-profile
_ptmp=$(mktemp "$M/etc/profile.tmp.XXXXXX") || fail profile
if [ -e "$M/etc/profile" ]; then
	[ -f "$M/etc/profile" ] && sed '/^# qubes-updates-proxy (release 2)/,/^fi$/d' "$M/etc/profile" > "$_ptmp" || { rm -f "$_ptmp"; fail profile; }
fi
chmod 644 "$_ptmp" && mv -f "$_ptmp" "$M/etc/profile" || { rm -f "$_ptmp"; fail profile; }
cat >> "$M/etc/profile" <<'PROFILE' || fail profile
# qubes-updates-proxy (release 2)
if [ "$(timeout 3 /usr/local/bin/qubesdb-read /qubes-vm-type 2>/dev/null)" = TemplateVM ]; then
	. /usr/local/libexec/qubes/qubes-update-env
fi
PROFILE
grep -Fqx '	. /usr/local/libexec/qubes/qubes-update-env' "$M/etc/profile" || fail profile-proxy
ls $M/etc/signify/*-pkg.pub | sed "s|$M||"
# release: lab leftovers of the base out (the lab AI exec service, adopt's backups of replaced base files, a lab key)
# Match only the retired lab service. Preserve unrelated local RPC handlers.
retired_rpc='ai\.Exec'
for handler in "$M"/etc/qubes-rpc/*.Exec; do
	printf '%s\n' "${handler##*/}" | grep -Exq "$retired_rpc"; rc=$?
	case $rc in 0) rm -f "$handler" || fail retired-rpc ;; 1) ;; *) fail rpc-check ;; esac
done
for k in "$M"/etc/signify/*.pub; do
	case ${k##*/} in openbsd-*) ;; *) rm -f "$k" || fail signing-key-cleanup ;; esac
done
rm -rf "$M/usr/local/libexec/ai-exec" "$M"/var/backups/qubes-adopt-* || fail lab-cleanup
for f in $M/var/log/*; do [ -f "$f" ] && : > "$f"; done
# release: lab-only text out of two files of the base: tracker ids in comment lines (and in the one log line of
# qubes-xnb-net) and the test machine's name. General patterns; the private build made the same edits line by line.
cleanids() { perl -i -pe 'next unless /^\s*#/ || /^\[ -x \$PA \]/; s/^(\s*#) [a-z]{2}-\d{1,3} \(/$1 (/; s/ \((?:tracker )?[a-z]{2}-\d{1,3}\)//g; s/\([a-z]{2}-\d{1,3}, /(/; s/, [a-z]{2}-\d{1,3};/;/; s/- [a-z]{2}-\d{1,3}: /- /; s/\b[A-Z]\d{3} Q pass/bench pass/; s/\): [a-z]{2}-\d{1,3}, /): /; s/; [a-z]{2}-\d{1,3}\)/)/' $M/$1 || fail "cleanids-$1"; }
cleanids etc/rc.local
# release 2: qubes-xnb-net comes scrubbed in the release agent package, nothing to edit here
set +x
for f in usr/X11R6/bin/Xorg usr/X11R6/bin/xterm usr/X11R6/bin/setxkbmap usr/local/bin/qubes-gui usr/local/libexec/qubes/qubes-keymap usr/local/bin/qubes-icon-sender usr/local/libexec/qubes/qubes-run-xorg; do
	[ -e $M/$f ] || fail missing-$f
	digest=$(sha256 -q "$M/$f") || fail "digest-$f"
	[ "${#digest}" = 64 ] || fail "digest-$f"
	echo "$digest  /$f"
done
echo "packages: $(chroot $M /usr/sbin/pkg_info -q | sort | tr '\n' ' ')"
echo "boot kernel $(awk '$1 == "boot" {print $2; exit}' $M/etc/boot.conf 2>/dev/null)"
ls -ld $M/home | sed "s|$M||"
df -h $M | tail -1
# release: leftover scan (lab names, tracker ids, lab keys; printed, not fatal) and zero-fill of the free space
# LEFTOVER_RE: what counts as lab text (the private build listed its own machine and qube names too)
RE=${LEFTOVER_RE:-'-lab-|'"$retired_rpc"'|ai-exec|192\.168\.|(^|[^A-Za-z0-9])(sg|dv|ag|bd|rx|sc|sd|ov|rp)-[0-9]{1,3}([^0-9]|$)'}
for d in etc usr/local root home var/db; do [ -d $M/$d ] && find $M/$d -type f -size -4000 | while read -r f; do case "$f" in $M/etc/examples/*|$M/etc/rpki/*|$M/etc/ldap/*|$M/etc/npppd/*|$M/usr/local/lib/python*) continue;; esac; grep -qI . "$f" 2>/dev/null || continue; grep -nE "$RE" "$f" 2>/dev/null | sed "s|^|LEFTOVER ${f#$M}:|"; done; done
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
stop_readvertise || fail readvertise
clean_instance || fail instance-cleanup
awk '$1=="boot" {n++; if ($2 !~ /^(hd0a:)?\/?bsd\.xen$/) bad=1} END {exit !(n==1 && !bad)}' "$M/etc/boot.conf" || fail boot-conf
if [ "${SKIP_ESP:-0}" != 1 ]; then
	[ "$(sha256 -q "$loader")" = "$sum" ] || fail loader-changed
fi
zero=$(mktemp "$M/ZEROFILL.XXXXXXXX") || fail zero-file
if LC_ALL=C dd if=/dev/zero of="$zero" bs=1m 2>"$W/log/zero.log"; then fail zero-short; fi
grep -Fq 'No space left on device' "$W/log/zero.log" || fail zero-fill
rm -f "$zero" && sync || fail zero-cleanup
zero=
for i in 1 2 3 4 5 6; do
	if umount "$M"; then MNT_ATTACHED=0; break; fi
	sleep 5
done
[ "$MNT_ATTACHED" = 0 ] || fail umount
vnconfig -u "$V" || fail vnconfig-u
VND_ATTACHED=0
trap - HUP INT TERM
digest=$(sha256 -q "$I") || fail raw-sha256
[ "${#digest}" = 64 ] || fail raw-sha256
echo "raw sha256 $digest"
echo "end $(date)"; echo "MKIMG-TMPLX: ok"
