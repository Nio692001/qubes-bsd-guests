#!/bin/sh
# test-build-from-source.sh (2026-12-16): the clean-room build scripts, offline (FreeBSD or
# Linux, no network): build/build-agents-from-source.sh, pkg/opn-kernel/build-opn-kernel-from-source.sh, and ovmfxen/build-ovmfxen.sh.
#  A1/K1 present and sh -n clean; no hardcoded build paths or legacy diff/work tree references in them
#  A2/K2 --dry-run: exit 0 with the pinned sources, every local patch checked against its pin, the build steps, last line OK
#  A3/K3 a changed patch: --dry-run refuses, naming it
#  A4/K4 a checkout at another commit (local git remotes standing in for GitHub): --fetch-only refuses before any build
#  K5 the kernel plan: all 10 canonical patches (0010, 0011 included) in series order, modules built (no NO_MODULES), SMP without
#     %%DEBUG%%, kldxref
# Last line: TEST-BUILD-FROM-SOURCE: n pass, m fail.
set -u
R=$(cd "$(dirname "$0")/.." && pwd)
A=$R/build/build-agents-from-source.sh; K=$R/pkg/opn-kernel/build-opn-kernel-from-source.sh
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

# A series override must not be able to omit a patch or substitute its own pins.
sed '/^0001-/d' "$R/series/qubes-agents/qubes-core-qrexec/series" > "$W/series/qubes-agents/qubes-core-qrexec/series"
SERIES_DIR=$W/series/qubes-agents sh "$A" --dry-run > "$W/order" 2>&1
[ $? != 0 ] && grep -q 'unexpected patch list' "$W/order" && ok "A5 omitted patch refused" || no A5
grep -q 'libxenvchan\.so\.4\.21.*\$B/lib/libxenvchan\.so\.4\.21' "$A" && grep -q 'libvchan-xen\.so\.1.*\$B/lib/libvchan-xen\.so\.1' "$A" && grep -q 'rpath-link,\$P/lib' "$A" &&
	ok "A6 versioned SONAME symlinks in \$B/lib and -Wl,-rpath-link present" || no "A6 SONAME/rpath-link missing in $A"
grep -q 'BUILD-XENVCHAN\.sha256' "$A" && ok "A7 build-agents-from-source.sh writes BUILD-XENVCHAN.sha256" || no "A7 BUILD-XENVCHAN.sha256 missing in $A"

# kernel
[ -f "$K" ] && sh -n "$K" && ok "K1 build-opn-kernel-from-source.sh present, sh -n clean" || no "K1 $K"
[ -f "$K" ] && ! grep -q '/buil''d/' "$K" && ! grep -q 'opn-650e2ee-sys.diff' "$K" && ! grep -q 'opnk-pvhr' "$K" && ok "K1 no hardcoded build path, no legacy diff or work tree" || no "K1 internal paths in $K"
sh "$K" --dry-run > "$W/k2" 2>&1 < /dev/null; r=$?
[ $r = 0 ] && tail -1 "$W/k2" | grep -q '^OPNK-SRC DRY-RUN OK' && grep -q 'https://github.com/opnsense/src' "$W/k2" && grep -q 'tag 26.7.11' "$W/k2" &&
	grep -q '650e2eeef1259d7f464e71df1cf5bbf10e31f71a' "$W/k2" && [ "$(grep -c '^patch ok ' "$W/k2")" = 10 ] && ok "K2 --dry-run: opnsense/src 26.7.11 650e2eee, 10 patches checked" || no "K2 rc $r: $(lines "$W/k2")"
order=$(sed -n 's/^patch ok \([0-9]*\)-.*/\1/p' "$W/k2" | tr '\n' ' ')
[ "$order" = "0001 0002 0003 0004 0006 0007 0008 0009 0010 0011 " ] && ok "K5 series order 0001-0004 0006-0011 (0010 and 0011 included)" || no "K5 order [$order]"
grep -q 'modules: built (NO_MODULES not set)' "$W/k2" && grep -q 'config: SMP (%%DEBUG%% removed)' "$W/k2" && grep -q 'kldxref' "$W/k2" && ! grep -q 'NO_MODULES=' "$K" &&
	ok "K5 plan: full modules, SMP without %%DEBUG%%, kldxref" || no "K5 plan: $(lines "$W/k2")"
mkdir -p "$W/kseries"; cp "$R"/pkg/opn-kernel/series/* "$W/kseries/"; echo '# changed' >> "$W/kseries/0010-xen-evtchn-fix-lost-wakeup-upstream-0c10a78d-uiomove-fix.patch"
KSERIES_DIR=$W/kseries sh "$K" --dry-run > "$W/k3" 2>&1 < /dev/null; r=$?
[ $r != 0 ] && grep -q '0010-xen-evtchn-fix-lost-wakeup' "$W/k3" && ok "K3 changed patch: refused, named" || no "K3 rc $r: $(lines "$W/k3")"
if command -v git > /dev/null; then
	git init -q "$W/fakesrc" && mkdir -p "$W/fakesrc/sys/conf" && echo 'BRANCH="RELEASE-p8"' > "$W/fakesrc/sys/conf/newvers.sh" &&
		git -C "$W/fakesrc" add -A && git -C "$W/fakesrc" -c user.name=t -c user.email=t@invalid commit -q -m "not 650e2eee"
	OPNSRC=$W/fakesrc WORK=$W/kwork sh "$K" --fetch-only > "$W/k4" 2>&1 < /dev/null; r=$?
	[ $r != 0 ] && grep -q 'is not the pinned' "$W/k4" && ok "K4 opnsense/src checkout at another commit: refused" || no "K4 rc $r: $(lines "$W/k4")"
else no "K4 requires git"; fi
sed '/^0011-/d' "$R/pkg/opn-kernel/series/series" > "$W/kseries/series"
KSERIES_DIR=$W/kseries sh "$K" --dry-run > "$W/order" 2>&1
[ $? != 0 ] && grep -q 'unexpected patch list' "$W/order" && ok "K6 omitted patch refused" || no K6

# ovmfxen
OV=$R/ovmfxen/build-ovmfxen.sh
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
