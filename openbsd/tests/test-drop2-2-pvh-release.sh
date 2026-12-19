#!/bin/sh
# Offline release checks. No OpenBSD tools, mounts, hardware or source checkouts needed.
set -eu
cd "$(dirname "$0")/../.."
root=$(pwd -P)
base=$(cd "${TMPDIR:-/tmp}" && pwd -P)
case "$base/" in "$root/"*) echo "TMPDIR must be outside the checkout" >&2; exit 1 ;; esac
tmp=$(mktemp -d "$base/drop2-2-pvh.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
passed=0 failed=0
check() {
	name=$1; shift
	set +e
	(set -e; "$@")
	result=$?
	set -e
	if [ "$result" = 0 ]; then
		echo "ok - $name"; passed=$((passed + 1))
	else
		echo "FAIL - $name" >&2; failed=$((failed + 1))
	fi
}
digest() {
	if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else sha256 -q; fi
}

# SHA-256 of each original unified diff, including filenames and context whitespace.
patch_body() {
	[ -f "$1" ]
	[ "$(grep '^From:' "$1")" = 'From: UberFubar <Nio692001@users.noreply.github.com>' ]
	grep -q '^Subject: \[PATCH' "$1"
	if grep -Ei '\[lab\]|\b[a-z]{2}-[0-9]{1,3}\b' "$1"; then exit 1; fi
	[ "$(sed -n '/^--- a\//,$p' "$1" | digest)" = "$2" ]
	git apply --numstat "$1" >/dev/null
}
k=openbsd/kernel-patches
x=openbsd/agent-build/xen-patches
check '0039 balloon' patch_body "$k"/0039-*.patch 3367af9b8237c81107997d91d17a0b8b23fec327fe811ca7c159898902abff95
check '0040 event channels' patch_body "$k"/0040-*.patch fdf6e284354d9f584130b6503fda5c547d9761f6b8caf74b8a5ffef9c3f2939d
check '0002 libxenvchan' patch_body "$x"/0002-*.patch 093220f54f350c212250cc302509a56b14a947fe3a43a22c0babfea1e971d62e
series() {
	grep -Fq 'qubes-vm-kernel-xen 8.0.35.12' "$k/SERIES"
	grep -Fq '38 patches' "$k/SERIES"
	grep -Fq '0e475207d58bb96123ed2f54f129181fc6562189b0199f6b0820df5d88323a6c' "$k/SERIES"
	if grep -Ei '8\.0\.35\.11|\blab\b' "$k/SERIES"; then exit 1; fi
	for i in 0039 0040; do grep -Fq "| $i |" "$k/SERIES"; done
	printf '%s\n' "$k"/00*.patch | awk -F/ '{n=NR+(NR>33?2:0); if (substr($NF,1,4)!=sprintf("%04d",n)) exit 1} END {if (NR!=38) exit 1}'
	(cd "$x" && printf '%s\n' 0001-*.patch 0002-*.patch > "$tmp/expected" &&
	    grep '^[0-9]' series > "$tmp/actual" && diff -u "$tmp/expected" "$tmp/actual")
}
check 'kernel and Xen series' series

gui() {
	cd "$tmp"
	git init -q --object-format=sha1
	for p in "$root"/common/gui-agent-bsd/000[23]-*.patch; do
		git apply --check "$p"
	done
	for p in "$root"/common/gui-agent-bsd/000[23]-*.patch; do
		git apply --whitespace=nowarn "$p"
		awk '/^diff --git / {path=substr($4,3)} /^index / {print $2, path}' "$p" > blobs
		[ "$(wc -l < blobs)" -eq "$(grep -c '^diff --git ' "$p")" ]
		while read -r pair path; do
			[ "$pair" = "0000000000000000000000000000000000000000..$(git hash-object "$path")" ] ||
			    { echo "bad index for $path"; exit 1; }
		done < blobs
	done
	[ "$(cat bsd/pkg/VERSION)" = 0.1.0.14 ]
}
check 'GUI patches apply, exact blob hashes and package version' gui

agent=openbsd/agent/qubes-vm-agent
check 'agent version' grep -Fxq 0.1.6.23 "$agent/VERSION"
check 'agent syntax' sh -n "$agent/build-pkg.sh"
# Exercise the real input selection and install loop, stopping before compilation.
sed -e 's/^H=.*; VER=/H=.; VER=/' -e '/^for t in read write rm multiread list watch/,$d' "$agent/build-pkg.sh" > "$tmp/stage"
# Redirect installed helper paths for exercising fallback validation.
sed -e 's|/usr/local/sbin/qubes-sync-time|"$TMPDIR"/system/qubes-sync-time|g' \
    -e 's|/etc/qubes-rpc/qubes.SetDateTime|"$TMPDIR"/system/qubes.SetDateTime|g' \
    "$tmp/stage" > "$tmp/fallback"
cp "$agent/VERSION" "$tmp"
mkdir -p "$tmp/files" "$tmp/svc" "$tmp/mock"
touch "$tmp/svc/SHA256SUMS"
cat > "$tmp/mock/sha256" <<'EOF'
#!/bin/sh
echo de491f0173b977ff63d612c5035e352de01c06e2a96b39336f71f39f0a5ee544
EOF
cat > "$tmp/mock/mktemp" <<'EOF'
#!/bin/sh
exec /usr/bin/mktemp -d "./${2##*/}"
EOF
cat > "$tmp/mock/install" <<'EOF'
#!/bin/sh
[ "$1 $2" = "-m 755" ] || exit 1
printf '%s -> /%s\n' "$3" "${4#*/qva-stage.*/}" >> "$TMPDIR/installed"
EOF
chmod +x "$tmp"/mock/*
stage() {
	cd "$tmp"
	export TMPDIR="$tmp" PATH="$tmp/mock:/usr/bin:/bin"
	export AGENT_BIN_DIR="$tmp/rebuilt agents"
	bin=$AGENT_BIN_DIR
	unset REUSE_BIN
	rm -rf "$bin" installed expected system
	mkdir "$bin" system
	script=stage
	for f in /usr/local/sbin/qubesdb-daemon /usr/local/sbin/qubes-sync-time \
	    /usr/local/libexec/qubes/qrexec-agent /usr/local/bin/qrexec-client-vm \
	    /usr/local/bin/qubesdb-cmd /etc/qubes-rpc/qubes.SetDateTime; do
		src=$bin/${f##*/}
		case "$1:$f" in
		default:*) src=$f ;;
		fallback*:*/qubes-sync-time|fallback*:*/qubes.SetDateTime)
			script=fallback
			f=$tmp/system/${f##*/}
			src=$f
			touch "$src"; chmod 755 "$src" ;;
		*) touch "$src"; chmod 755 "$src" ;;
		esac
		echo "$src -> $f" >> expected
	done
	case $1 in
	default) unset AGENT_BIN_DIR ;;
	missing-dir) AGENT_BIN_DIR=$tmp/absent ;;
	link-dir*)
		ln -sfn "$bin" link; AGENT_BIN_DIR=$tmp/link
		case $1 in link-dir-slash) AGENT_BIN_DIR=$tmp/link/ ;; link-dir-dot) AGENT_BIN_DIR=$tmp/link/. ;; esac ;;
	fallback-link) ln -sf qubes-sync-time system/qubes.SetDateTime ;;
	reuse) export REUSE_BIN=$tmp/old.tgz ;;
	missing) rm "$bin/qrexec-client-vm" ;;
	link) ln -sf qubesdb-cmd "$bin/qrexec-agent" ;;
	dangling) ln -sf nowhere "$bin/qubes.SetDateTime" ;;
	nonexec) chmod 644 "$bin/qubesdb-daemon" ;;
	directory) rm "$bin/qubesdb-cmd"; mkdir "$bin/qubesdb-cmd" ;;
	esac
	rc=0
	sh "$script" out . dummy > stage.log 2>&1 || rc=$?
	case $1 in
	default|fallback|override) [ "$rc" = 0 ]; diff -u expected installed ;;
	*) [ "$rc" != 0 ]; grep -q 'BUILD-PKG FAIL: .*AGENT_BIN_DIR' stage.log ;;
	esac
}
for mode in default override fallback missing-dir link-dir link-dir-slash link-dir-dot missing link dangling fallback-link reuse nonexec directory; do
	check "agent input $mode" stage "$mode"
done

image=$root/openbsd/template/mkimg-tmplx-openbsd-rel.sh
check 'image script syntax' sh -n "$image"
# Simulate mounted content under WORK. Never call host disk, chroot or zero-fill tools.
mkdir "$tmp/tools" "$tmp/repo" "$tmp/sets"
touch "$tmp/base" "$tmp/repo/SHA256" "$tmp/repo/qubes-vm-agent-0.1.6.22.tgz" "$tmp/repo/qubes-vm-gui-agent-0.1.0.14.tgz"
cat > "$tmp/tools/mock" <<'EOF'
#!/bin/sh
set -eu
cmd=${0##*/}
case $cmd in
sha256) [ "$1" != -q ] || echo checksum; exit 0 ;;
chroot) echo qubes-vm-gui-agent-0.1.0.14; exit 0 ;;
signify|tar|sleep|sync|dd) exit 0 ;;
esac
echo "$cmd $*" >> "$WORK/calls"
case "$cmd $*" in
"vnconfig -l") [ "$mode" = busy ] || echo 'vnd3: not in use' ;;
"vnconfig vnd3 "*) [ "$mode" != attach-fail ] ;;
"mount /dev/vnd3a "*)
	[ "$mode" != root-fail ] || exit 1
	cd "$WORK/mnt"
	mkdir -p etc/fonts/conf.d etc/qubes usr/mdec usr/X11R6/bin usr/local/bin usr/local/libexec/qubes
	touch etc/fonts/conf.d/60-latin.conf etc/rc.local usr/X11R6/bin/Xorg usr/X11R6/bin/xterm usr/X11R6/bin/setxkbmap
	touch usr/local/bin/qubes-gui usr/local/bin/qubes-icon-sender usr/local/libexec/qubes/qubes-keymap usr/local/libexec/qubes/qubes-run-xorg
	echo url= > etc/qubes/pkg-repo.conf
	case $mode in
	empty) touch usr/mdec/BOOTX64.EFI ;;
	linked) printf UEFI > loader; ln -s ../../loader usr/mdec/BOOTX64.EFI ;;
	missing|skip) ;;
	*) printf UEFI > usr/mdec/BOOTX64.EFI ;;
	esac ;;
"disklabel vnd3") echo '  a: 10000 64 4.2BSD'; [ "$mode" = no-i ] || echo '  i: 8192 10064 MSDOS' ;;
"newfs -t msdos /dev/rvnd3i") [ "$mode" != format-fail ] ;;
"mount -t msdos /dev/vnd3i "*) [ "$mode" != esp-fail ] ;;
"install "*) /usr/bin/install "$@"; [ "$mode" != corrupt ] || echo bad > "$4" ;;
"umount "*) [ "$mode:$1" != "busy-esp:$WORK/esp" ] ;;
"vnconfig -u vnd3") ;;
*) exit 1 ;;
esac
EOF
chmod +x "$tmp/tools/mock"
for tool in vnconfig disklabel mount umount newfs install signify sha256 chroot tar sleep sync dd; do
	ln -s mock "$tmp/tools/$tool"
done
image_case() {
	cd "$tmp"
	export mode=$1 WORK=./$1 BASE=./base BSUM=checksum KSHA=checksum
	export REPO=./repo XSETS=./sets TAG=test IMGNAME=test PATH="$tmp/tools:/usr/bin:/bin"
	unset DRYRUN SKIP_ESP
	case $mode in
	dry) export DRYRUN=1 ;;
	skip) export SKIP_ESP=1 ;;
	late-fail) KSHA=wrong ;;
	esac
	rc=0
	sh "$image" || rc=$?
	log=$WORK/log/mktest.log
	calls=$WORK/calls
	case $mode in
	dry) [ "$rc" = 0 ]; grep -q 'dry run ok' "$log" ;;
	ok|skip) [ "$rc" = 0 ]; grep -q 'MKIMG-TMPLX: ok' "$log" ;;
	*) [ "$rc" != 0 ]; grep -q 'MKIMG-TMPLX: FAIL' "$log" ;;
	esac
	case $mode in
	dry|busy) [ "$(cat "$calls")" = 'vnconfig -l' ] ;;
	skip|missing|empty|linked|no-i) if grep -E 'newfs|/dev/vnd3i' "$calls"; then exit 1; fi ;;
	ok)
		grep -Fxq 'newfs -t msdos /dev/rvnd3i' "$calls"
		grep -Fxq "mount -t msdos /dev/vnd3i $WORK/esp" "$calls"
		grep -Fxq "install -m 0644 $WORK/mnt/usr/mdec/BOOTX64.EFI $WORK/esp/EFI/BOOT/BOOTX64.EFI" "$calls"
		cmp -s "$WORK/mnt/usr/mdec/BOOTX64.EFI" "$WORK/esp/EFI/BOOT/BOOTX64.EFI"
		grep -E 'BOOTX64.EFI.*checksum.*4 bytes' "$log" >/dev/null ;;
	esac
	awk '/^umount / {sub(/^.*\//,""); print} /^vnconfig -u / {print $3}' "$calls" > "$WORK/cleanup"
	[ "$(tr '\n' ' ' < "$WORK/cleanup")" = "$2" ]
}
for mode in dry busy attach-fail; do check "image $mode" image_case "$mode" ''; done
check 'image root-fail' image_case root-fail 'vnd3 '
for mode in skip missing empty linked no-i format-fail esp-fail; do check "image $mode" image_case "$mode" 'mnt vnd3 '; done
for mode in ok corrupt late-fail; do check "image $mode" image_case "$mode" 'esp mnt vnd3 '; done
check 'never detach a mounted device' image_case busy-esp 'esp esp mnt '

docs() {
	for f in README.md docs/TESTER-GUIDE.md docs/PARITY.md docs/CHANGES-DROP2.md; do
		for term in 'Drop 2.2' qubes-template-openbsd-8 8.0.2-3 8.0.35.12 0.1.6.22 0.1.0.14 HVM PVH OvmfXen sys-net; do
			grep -Fqi "$term" "$f" || { echo "$f missing $term"; exit 1; }
		done
	done
	for term in 'Building packages from source' 'qvm-prefs <qube> virt_mode pvh' 'qvm-prefs <qube> kernel ovmfxen-202608' \
	    'qvm-prefs <qube> virt_mode hvm' 'qvm-prefs <qube> kernel ""' 'zero stubdomain' edk2-stable202608 \
	    2970e5699ba6267f3384ffab20f96647578aebc8 opnsense-src-snapshot/ovmfxen/build-ovmfxen.sh; do
		grep -Fq "$term" docs/TESTER-GUIDE.md
	done
	for term in evdev pc105 qubes.WaitForSession qubes-desktop-run qubes.GetAppmenus 'setsid()' 0039 0040 libxenvchan; do
		grep -Fq "$term" docs/CHANGES-DROP2.md
	done
}
check 'release versions, changes and PVH guide' docs
hygiene() {
	# Exact pre-existing hits only: the pinned doas marker (SCAN-REPORT.md)
	# and the image recipe cleanup, including the published FreeBSD snapshot.
	git grep --untracked -I -E 'D[E]V-|Q[A]-|T[4]80|ai\.Exec|lab[@]|OWNER[-]NAME|owner[@]example\.invalid|qubes-bsd[-]repo|\bbd-[0-9]{1,3}\b' > "$tmp/hits"
	[ "$(digest < "$tmp/hits")" = 63a8fb082054b7cacf2123b73f53fae66dd87d06edef24e3327436af82b44fe4 ] ||
	    { echo 'Unexpected hygiene matches in:'; cut -d: -f1 "$tmp/hits" | sort -u; exit 1; }
}
check 'repository hygiene' hygiene
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
