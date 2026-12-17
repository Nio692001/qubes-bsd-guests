#!/usr/bin/env bash
# Build unpatched EDK2 OvmfXen (OvmfPkg/OvmfXen.dsc) from edk2-stable202608 for Qubes PVH dom0 kernel usage.
# Outputs $WORK/out/vmlinuz (OVMFXEN-RELEASE.fd) and $WORK/out/initramfs (4 KiB zeros) for /var/lib/qubes/vm-kernels/ovmfxen-202608/.
set -euo pipefail
die() { echo "OVMFXEN FAIL: $*" >&2; exit 1; }
url=${EDK2_GIT_URL:-https://github.com/tianocore/edk2.git}
tag=edk2-stable202608
rev=2970e5699ba6267f3384ffab20f96647578aebc8
mode=${1:-build}
case "$mode:$#" in build:0|--dry-run:1|--fetch-only:1) ;; *) die "usage: $0 [--dry-run|--fetch-only]" ;; esac
echo "$url tag $tag $rev"
echo "build: RELEASE X64 OvmfPkg/OvmfXen.dsc -> out/vmlinuz + 4096-byte zero out/initramfs"
if [ "$mode" = --dry-run ]; then echo "OVMFXEN DRY-RUN OK"; exit 0; fi

WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/ovmfxen.XXXXXX")}
mkdir -p "$WORK"
W=$(cd "$WORK" && pwd)
S=$W/edk2
if [ -e "$S" ] || [ -L "$S" ]; then
	[ ! -L "$S" ] || die "refusing symlink $S"
	[ "${ALLOW_EXISTING_WORK:-0}" = 1 ] || die "existing checkout $S (use a fresh WORK directory, or set ALLOW_EXISTING_WORK=1 for a verified clean checkout)"
	[ -d "$S/.git" ] || die "existing $S is not a git checkout"
else
	git clone --depth 1 --branch "$tag" "$url" "$S"
fi
dirty=$(git -C "$S" status --porcelain --untracked-files=all --ignored=matching --ignore-submodules=none) || die "edk2 git status failed"
[ -z "$dirty" ] || die "edk2 working tree is dirty"
head=$(git -C "$S" rev-parse HEAD) || die "edk2 rev-parse failed"
[ "$head" = "$rev" ] || die "edk2 checkout is not pinned commit $rev"
git -C "$S" submodule sync --recursive || die "edk2 submodule sync failed"
git -C "$S" submodule update --init --recursive --depth 1 || die "edk2 submodule update failed"
dirty=$(git -C "$S" status --porcelain --untracked-files=all --ignored=matching --ignore-submodules=none) || die "edk2 git status failed"
[ -z "$dirty" ] || die "edk2 checkout or submodules are dirty"
sub_status=$(git -C "$S" submodule status --recursive) || die "edk2 submodule status failed"
bad_sub=$(printf '%s\n' "$sub_status" | awk '/^[-+U]/ {print $2}')
[ -z "$bad_sub" ] || die "edk2 submodules not at pinned commits: $bad_sub"
git -C "$S" submodule foreach --recursive 's=$(git status --porcelain --untracked-files=all --ignored=matching) || exit 1; [ -z "$s" ] || exit 1' >/dev/null || die "dirty or unreadable edk2 submodule working tree"
if [ "$mode" = --fetch-only ]; then echo "OVMFXEN FETCH OK $S"; exit 0; fi

cd "$S"
make -C BaseTools -j"${JOBS:-8}"
set +u
. ./edksetup.sh >/dev/null
set -u
TC=GCC
grep -q '^\*_GCC_' Conf/tools_def.txt || TC=GCC5
build -q -n "${JOBS:-8}" -a X64 -t "$TC" -b RELEASE -p OvmfPkg/OvmfXen.dsc
O=$W/out
mkdir -p "$O"
cp "Build/OvmfXen/RELEASE_${TC}/FV/OVMF.fd" "$O/OVMFXEN-RELEASE.fd"
cp "$O/OVMFXEN-RELEASE.fd" "$O/vmlinuz"
head -c 4096 /dev/zero > "$O/initramfs"
{
	echo "tag $tag commit $rev ($TC)"
	sha256sum "$O/vmlinuz" "$O/initramfs"
} > "$O/BUILD.txt"
echo "OVMFXEN OK $O ($(sha256sum "$O/vmlinuz" | cut -d' ' -f1))"
