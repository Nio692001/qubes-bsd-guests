#!/bin/sh
# test-build-from-source.sh (2026-12-16): the clean-room build scripts, offline (FreeBSD or
# Linux, no network): build/build-agents-from-source.sh, pkg/qubes-vm-kernel-xen/build-fbsd-kernel-from-source.sh,
# and ovmfxen/build-ovmfxen.sh.
#  A1-A7 agents plan, hash/omission/commit refusal, SONAME symlinks, BUILD-XENVCHAN.sha256 emission
#  F1-F6 FreeBSD kernel plan: src.txz pin + 11 patches in order, hash/omission refusal, bad tarball refusal, FULL_MODULES=1
#  O1-O2e OvmfXen plan: dry-run, existing checkout, wrong commit, ignored files, failing submodule checks
# Last line: TEST-BUILD-FROM-SOURCE: n pass, m fail.
set -u
R=$(cd "$(dirname "$0")/.." && pwd)
A=$R/build/build-agents-from-source.sh; F=$R/pkg/qubes-vm-kernel-xen/build-fbsd-kernel-from-source.sh
OV=$R/ovmfxen/build-ovmfxen.sh
pass=0; fail=0; ok() { echo "PASS $*"; pass=$((pass+1)); }; no() { echo "FAIL $*"; fail=$((fail+1)); }
W=$(mktemp -d "${TMPDIR:-/tmp}/tbfs.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
lines() { tr '\n' '|' < "$1" | cut -c1-600; }

# agents
[ -f "$A" ] && sh -n "$A" && ok "A1 build-agents-from-source.sh present, sh -n clean" || no "A1 $A"
[ -f "$A" ] && ! grep -q '/buil''d/' "$A" && ok "A1 no /build path in it" || no "A1 /build in $A"
sh "$A" --dry-run > "$W/a2" 2>&1 < /dev/null; r=$?
[ $r = 0 ] && tail -1 "$W/a2" | grep -q '^AGENTS-FROM-SOURCE DRY-RUN OK' && grep -q '662cbf08f7433633470d34b5cd05676b035c609f' "$W/a2" && grep -q '54ce9b261b96270d4b68970deff36c32b77d72c4' "$W/a2" &&
	grep -q '462339ee7b81cab34255c3ea73f4de16c45c9892' "$W/a2" && grep -q 'e1cf5585' "$W/a2" && grep -q '6b92967972576c87e210e4a3b9d6f3cf0080739971efcf3c114fe07a2681fe92' "$W/a2" &&
	[ "$(grep -c '^patch ok ' "$W/a2")" = 9 ] && grep -q 'AGENTS_ROOT layout' "$W/a2" && ok "A2 --dry-run: 4 pinned repos + Xen tarball, 9 patches checked, layout shown" || no "A2 rc $r: $(lines "$W/a2")"
mkdir -p "$W/series"; cp -R "$R/series/qubes-agents" "$W/series/"; echo '# changed' >> "$W/series/qubes-agents/qubes-core-qrexec/0003-libqrexec-accept-both-strerror_r-variants-in-qrexec_.patch"
SERIES_DIR=$W/series/qubes-agents sh "$A" --dry-run > "$W/a3" 2>&1 < /dev/null; r=$?
[ $r != 0 ] && grep -q '0003-libqrexec-accept-both-strerror_r' "$W/a3" && grep -q 'FAIL' "$W/a3" && ok "A3 changed patch: refused, named" || no "A3 rc $r: $(lines "$W/a3")"
if command -v git > /dev/null; then
	for n in qubes-core-vchan-xen qubes-core-qubesdb qubes-core-qrexec qubes-core-agent-linux; do
		git init -q "$W/remotes/$n" && git -C "$W/remotes/$n" -c user.name=t -c user.email=t@invalid commit -q --allow-empty -m "not the pinned commit"
	done
	QUBES_GIT_BASE=file://$W/remotes WORK=$W/work sh "$A" --fetch-only > "$W/a4" 2>&1 < /dev/null; r=$?
	[ $r != 0 ] && grep -q 'is not the pinned' "$W/a4" && [ ! -d "$W/work/agents-root" ] && ok "A4 checkout at another commit: refused before any build" || no "A4 rc $r: $(lines "$W/a4")"
else no "A4 requires git"; fi

sed '/^0001-/d' "$R/series/qubes-agents/qubes-core-qrexec/series" > "$W/series/qubes-agents/qubes-core-qrexec/series"
SERIES_DIR=$W/series/qubes-agents sh "$A" --dry-run > "$W/order" 2>&1
[ $? != 0 ] && grep -q 'unexpected patch list' "$W/order" && ok "A5 omitted patch refused" || no A5
grep -q 'libxenvchan\.so\.4\.21.*\$B/lib/libxenvchan\.so\.4\.21' "$A" && grep -q 'libvchan-xen\.so\.1.*\$B/lib/libvchan-xen\.so\.1' "$A" && grep -q 'rpath-link,\$P/lib' "$A" &&
	ok "A6 versioned SONAME symlinks in \$B/lib and -Wl,-rpath-link present" || no "A6 SONAME/rpath-link missing in $A"
grep -q 'BUILD-XENVCHAN\.sha256' "$A" && ok "A7 build-agents-from-source.sh writes BUILD-XENVCHAN.sha256" || no "A7 BUILD-XENVCHAN.sha256 missing in $A"

# FreeBSD release kernel
[ -x "$F" ] && sh -n "$F" && ! grep -q '/buil''d/' "$F" && ok "F1 clean source builder" || no F1
pin=cf5762da53fd52e1eaf0f9ceee9bf58cbe314c821031d0d9ffa76823185a89e1
FULL_MODULES=0 sh "$F" --dry-run > "$W/f2" 2>&1; r=$?
order=$(sed -n 's/^patch ok \([0-9]*\)-.*/\1/p' "$W/f2" | tr '\n' ' ')
[ "$r" = 0 ] && grep -q "$pin" "$W/f2" && grep -q 'FULL_MODULES=1' "$W/f2" &&
	grep -q 'NO_MODULES=yes' "$W/f2" && tail -1 "$W/f2" | grep -qx 'FBSK-SRC DRY-RUN OK' &&
	[ "$order" = "0001 0002 0003 0004 0006 0007 0008 0009 0010 0011 0012 " ] &&
	ok "F2 pinned release src.txz and 11 patches in order" || no "F2 $(lines "$W/f2")"
cp -R "$R/series/freebsd-src" "$W/fseries"
p=0012-xen-blkfront-discard-trim.patch
echo changed >> "$W/fseries/$p"
if KSERIES_DIR=$W/fseries sh "$F" --dry-run > "$W/f3" 2>&1; then no F3
else grep -q "changed or missing $p" "$W/f3" && ok "F3 changed patch refused" || no F3; fi
cp "$R/series/freebsd-src/$p" "$W/fseries/$p"
sed '/^0012-/d' "$R/series/freebsd-src/series" > "$W/fseries/series"
if KSERIES_DIR=$W/fseries sh "$F" --dry-run > "$W/f4" 2>&1; then no F4
else grep -q 'unexpected patch list' "$W/f4" && ok "F4 omission refused" || no F4; fi
echo invalid > "$W/bad.txz"
if SRC_TXZ=$W/bad.txz WORK=$W/fw sh "$F" --fetch-only > "$W/f5" 2>&1; then no F5
else grep -q "FAIL.*$pin" "$W/f5" && [ ! -e "$W/fw/src" ] && ok "F5 bad src.txz refused before extraction" || no F5; fi
FULL_MODULES=1 sh "$F" --dry-run > "$W/f6" 2>&1 && grep -q 'modules: built' "$W/f6" &&
	grep -q kldxref "$W/f6" && ! grep -q 'NO_MODULES=yes' "$W/f6" && ok "F6 module plan" || no F6

# ovmfxen
[ -f "$OV" ] && bash -n "$OV" && bash "$OV" --dry-run > "$W/ov1" 2>&1 && grep -q '^OVMFXEN DRY-RUN OK' "$W/ov1" &&
	ok "O1 build-ovmfxen.sh --dry-run clean" || no "O1 $(lines "$W/ov1")"
mkdir -p "$W/ovw/edk2"
WORK=$W/ovw bash "$OV" --fetch-only > "$W/ov2a" 2>&1; r=$?
[ $r != 0 ] && grep -q 'existing checkout' "$W/ov2a" && ok "O2a existing edk2 dir refused without ALLOW_EXISTING_WORK=1" || no "O2a rc $r $(lines "$W/ov2a")"
if command -v git > /dev/null; then
	git init -q "$W/ovw/edk2" && touch "$W/ovw/edk2/f" && git -C "$W/ovw/edk2" add f && git -C "$W/ovw/edk2" -c user.name=t -c user.email=t@invalid commit -q -m "wrong"
	ALLOW_EXISTING_WORK=1 WORK=$W/ovw bash "$OV" --fetch-only > "$W/ov2b" 2>&1; r=$?
	[ $r != 0 ] && grep -q 'is not pinned commit' "$W/ov2b" && ok "O2b ALLOW_EXISTING_WORK=1 wrong commit refused before submodule sync" || no "O2b rc $r $(lines "$W/ov2b")"
	printf 'Conf/\n' > "$W/ovw/edk2/.gitignore" && git -C "$W/ovw/edk2" add .gitignore &&
		git -C "$W/ovw/edk2" -c user.name=t -c user.email=t@invalid commit -q -m "add gitignore" &&
		mkdir -p "$W/ovw/edk2/Conf" && printf 'stale\n' > "$W/ovw/edk2/Conf/target.txt"
	ALLOW_EXISTING_WORK=1 WORK=$W/ovw bash "$OV" --fetch-only > "$W/ov2c" 2>&1; r=$?
	[ $r != 0 ] && grep -q 'working tree is dirty' "$W/ov2c" && ok "O2c ALLOW_EXISTING_WORK=1 ignored Conf artifact refused as dirty" || no "O2c rc $r $(lines "$W/ov2c")"
else no "O2b requires git"; fi
mkdir -p "$W/ovstub1" "$W/ovstub2" "$W/ovw_stub/edk2/.git"
cat > "$W/ovstub1/git" <<'EOG1'
#!/bin/sh
if [ "${1:-}" = "-C" ]; then shift 2; fi
case "${1:-}" in
rev-parse) echo "2970e5699ba6267f3384ffab20f96647578aebc8"; exit 0 ;;
status) exit 0 ;;
submodule)
	case "${2:-}" in
	status) exit 128 ;;
	*) exit 0 ;;
	esac ;;
*) exit 0 ;;
esac
EOG1
cat > "$W/ovstub2/git" <<'EOG2'
#!/bin/sh
if [ "${1:-}" = "-C" ]; then
	shift 2
	case "${1:-}" in
	rev-parse) echo "2970e5699ba6267f3384ffab20f96647578aebc8"; exit 0 ;;
	status) exit 0 ;;
	submodule)
		case "${2:-}" in
		foreach) shift 2; [ "${1:-}" = "--recursive" ] && shift; sh -c "$1"; exit $? ;;
		*) exit 0 ;;
		esac ;;
	*) exit 0 ;;
	esac
fi
exit 128
EOG2
chmod +x "$W/ovstub1/git" "$W/ovstub2/git"
PATH="$W/ovstub1:$PATH" ALLOW_EXISTING_WORK=1 WORK="$W/ovw_stub" bash "$OV" --fetch-only > "$W/ov2d" 2>&1; r=$?
[ $r != 0 ] && grep -q 'submodule status failed' "$W/ov2d" && ! grep -q 'OVMFXEN FETCH OK' "$W/ov2d" &&
	ok "O2d failed git submodule status refused (rc 128)" || no "O2d rc $r $(lines "$W/ov2d")"
PATH="$W/ovstub2:$PATH" ALLOW_EXISTING_WORK=1 WORK="$W/ovw_stub" bash "$OV" --fetch-only > "$W/ov2e" 2>&1; r=$?
[ $r != 0 ] && grep -q 'dirty or unreadable edk2 submodule' "$W/ov2e" && ! grep -q 'OVMFXEN FETCH OK' "$W/ov2e" &&
	ok "O2e failed nested submodule git status refused (rc 128)" || no "O2e rc $r $(lines "$W/ov2e")"

echo "TEST-BUILD-FROM-SOURCE: $pass pass, $fail fail"; [ $fail = 0 ]
