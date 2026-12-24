#!/bin/sh
# f3-build.sh v2 (r06, designs F3 and V1): the user-side qrexec senders for the BSD Qubes guests,
# from the signed Qubes tags, plus the wrappers and doas.conf. Runs as root in the OpenBSD build machine
# (this drop):   sh f3-build.sh [--dry-run]     (from the directory holding the inputs)
# Inputs (each checked against SHA256):
#   utils.tar   git archive of qubes-linux-utils v4.3.19 (2c79ddbf, signed tag), qrexec-lib/
#   agent.tar.gz   git archive of qubes-core-agent-linux v4.3.48 (e1cf558, signed tag), the qubes-rpc files below
#   0001-* (reviewed: pure.h ENOLINK, gui-fatal.h stdarg; unpack.c/qfile-unpacker.c not built here)
#   0002-qrexec-lib-pack-...patch  (the sender reads a Linux-numbered status from the receiver)
#   0002-qubes-rpc-senders-...patch (malloc.h only on Linux; O_PATH fallback)
#   gui-fatal-stderr.c v2, qvm-copy.in, qvm-open-in-vm.in, qubes-user-rpc.in, doas.conf.qubes.in
# Built -Werror, statically against the library objects (no shared library to install).
# Output: $OUT/stage (the file tree as installed), $OUT/r06-f3-<os>.tar, SHA256. Last line: the verdict.
set -eu
IN=$(pwd); B=${B:-/build/r06-f3}
DRY=0; [ "${1-}" = --dry-run ] && DRY=1
die() { echo "BUILD FAIL: $*"; exit 1; }
[ "$(id -u)" = 0 ] || die "not root"
OS=$(uname -s)
case $OS in
  FreeBSD) QCV=/opt/qubes/bin/qrexec-client-vm; QDB=/opt/qubes/bin/qubesdb-read
           DOAS=/usr/local/bin/doas; DOASCONF=/usr/local/etc/doas.conf; SUM="sha256 -r";;
  OpenBSD) QCV=/usr/local/bin/qrexec-client-vm; QDB=/usr/local/bin/qubesdb-read
           DOAS=/usr/bin/doas; DOASCONF=/etc/doas.conf; SUM="sha256 -r";;
  *) die "unknown OS $OS";;
esac
LX=/usr/local/libexec/qubes; BIN=/usr/local/bin; SHARE=/usr/local/share/qubes
FILES="utils.tar agent.tar.gz 0001-qrexec-lib-unpack-build-and-report-errors-outside-Linux.patch
 0001-qfile-unpacker-build-outside-Linux.patch 0002-qrexec-lib-pack-read-a-Linux-receiver-status-outside-Linux.patch
 0002-qubes-rpc-senders-build-outside-Linux.patch gui-fatal-stderr.c qvm-copy.in qvm-open-in-vm.in
 qubes-user-rpc.in doas.conf.qubes.in f3-build.sh"
for t in cc patch tar sha256 sed; do command -v $t >/dev/null || die "tool $t missing"; done
[ -s SHA256 ] || die "no SHA256"
for f in $FILES; do [ -s "$f" ] || die "missing $f"; done
n=$(grep -c . SHA256); [ "$n" = 12 ] || die "SHA256 lists $n files, not 12"
while read -r tag name eq h; do
  f=${name#?}; f=${f%?}; [ "$tag $eq" = "SHA256 =" ] || die "bad SHA256 line for $f"
  [ "$(sha256 -q "$f")" = "$h" ] || die "hash $f"
done < SHA256
echo "inputs: 12 files match SHA256"
mkdir -p "$B" || die mkdir
B=$(cd "$B" && pwd)
W=$(mktemp -d "$B/.f3.XXXXXXXX") || die mktemp
cleanup() {
  trap '' HUP INT TERM
  if [ -d "$W/previous" ] && [ ! -e "$B/o" ]; then
    mv "$W/previous" "$B/o" || { echo "recover previous output from $W/previous" >&2; return 1; }
  fi
  rm -rf "$W"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
OUT=$W/o
mkdir -p "$W/utils" "$W/agent" "$OUT" || die mkdir
tar -xf utils.tar -C "$W/utils" && tar -xzf agent.tar.gz -C "$W/agent" || die unpack
(cd "$W/utils" && patch -s -p1 < "$IN/0001-qrexec-lib-unpack-build-and-report-errors-outside-Linux.patch" \
  && patch -s -p1 < "$IN/0002-qrexec-lib-pack-read-a-Linux-receiver-status-outside-Linux.patch") || die "patch utils"
(cd "$W/agent" && patch -s -p1 < "$IN/0001-qfile-unpacker-build-outside-Linux.patch" \
  && patch -s -p1 < "$IN/0002-qubes-rpc-senders-build-outside-Linux.patch") || die "patch agent"
[ -z "$(find "$W" -name '*.rej')" ] || die rejects
cp gui-fatal-stderr.c "$W/agent/qubes-rpc/" || die cp
L=$W/utils/qrexec-lib; A=$W/agent/qubes-rpc
mkdir -p "$W/inc/qubes" && ln -s "$L/pure.h" "$W/inc/qubes/pure.h" || die "inc"
CF="-O2 -g -Wall -Wextra -Werror -fPIE -Wmissing-declarations -Wmissing-prototypes"   # qrexec-lib's Makefile
CFA="-O2 -g -Wall -Wextra -Werror -fPIE"                                            # qubes-rpc's
[ $DRY = 1 ] && { echo "DRY RUN PASS: inputs and patches apply on $OS"; exit 0; }
cd "$L" || die "cd lib"
for f in ioall copy-file crc32 pack; do cc $CF -I. -c -o $f.o $f.c || die "compiler failed"; [ -s $f.o ] || die "compile $f"; done
for f in unicode qube-name; do cc $CF -I. -DQUBES_PURE_IMPLEMENTATION -c -o $f.o $f.c || die "compiler failed"; [ -s $f.o ] || die "compile $f"; done
cd "$A" || die "cd agent"
for f in gui-fatal-stderr qfile-agent qopen-in-vm qubes-fs-tree-check; do
  cc $CFA -I. -I"$L" -I"$W/inc" -c -o $f.o $f.c || die "compiler failed"; [ -s $f.o ] || die "compile $f"; done
set -- "$L/ioall.o" "$L/copy-file.o" "$L/crc32.o" "$L/pack.o"
S=$OUT/stage; mkdir -p "$S$LX" "$S$BIN" "$S$SHARE" || die mkdir
cc -pie -o "$S$LX/qfile-agent" qfile-agent.o gui-fatal-stderr.o "$@" || die "compiler failed"; [ -x "$S$LX/qfile-agent" ] || die "link qfile-agent"
cc -pie -o "$S$LX/qopen-in-vm" qopen-in-vm.o gui-fatal-stderr.o "$@" || die "compiler failed"; [ -x "$S$LX/qopen-in-vm" ] || die "link qopen-in-vm"
cc -pie -o "$S$LX/qubes-fs-tree-check" qubes-fs-tree-check.o "$L/unicode.o" "$L/qube-name.o" || die "compiler failed"
[ -x "$S$LX/qubes-fs-tree-check" ] || die "link qubes-fs-tree-check"
cd "$IN" || die "cd in"
sub() { sed -e "s#@LX@#$LX#g" -e "s#@QCV@#$QCV#g" -e "s#@QDB@#$QDB#g" -e "s#@DOAS@#$DOAS#g" \
            -e "s#@DOASCONF@#$DOASCONF#g" "$@"; }
sub qvm-copy.in > "$S$BIN/qvm-copy" && ln "$S$BIN/qvm-copy" "$S$BIN/qvm-move" || die "qvm-copy"
sub qvm-open-in-vm.in > "$S$BIN/qvm-open-in-vm" && ln "$S$BIN/qvm-open-in-vm" "$S$BIN/qvm-open-in-dvm" || die "qvm-open"
sub qubes-user-rpc.in | sed -e 's#@NAME@#qubes-user-filecopy#g' -e 's#@KIND@#filecopy#g' -e 's#@SERVICE@#-#g' -e 's#@TARGET@#-#g' > "$S$LX/qubes-user-filecopy"
sub qubes-user-rpc.in | sed -e 's#@NAME@#qubes-user-openinvm#g' -e 's#@KIND@#open#g' -e 's#@SERVICE@#qubes.OpenInVM#g' -e 's#@TARGET@#-#g' > "$S$LX/qubes-user-openinvm"
sub qubes-user-rpc.in | sed -e 's#@NAME@#qubes-user-openurl#g' -e 's#@KIND@#open#g' -e 's#@SERVICE@#qubes.OpenURL#g' -e 's#@TARGET@#-#g' > "$S$LX/qubes-user-openurl"
sub qubes-user-rpc.in | sed -e 's#@NAME@#qubes-user-iconupdater#g' -e 's#@KIND@#fixed#g' -e 's#@SERVICE@#qubes.WindowIconUpdater#g' -e 's#@TARGET@#dom0#g' > "$S$LX/qubes-user-iconupdater"
sub doas.conf.qubes.in > "$S$SHARE/doas.conf.qubes"
chmod 0755 "$S$BIN"/* "$S$LX"/*; chmod 0644 "$S$SHARE/doas.conf.qubes"
if grep -l '@[A-Z][A-Z]*@' "$S$BIN"/* "$S$LX/qubes-user-"* "$S$SHARE/doas.conf.qubes" 2>/dev/null; then die "unsubstituted @VAR@"; fi
for f in "$S$BIN/qvm-copy" "$S$BIN/qvm-open-in-vm" "$S$LX/qubes-user-"*; do sh -n "$f" || die "sh -n $f"; done
if [ -x "$DOAS" ]; then $DOAS -C "$S$SHARE/doas.conf.qubes" || die "doas -C"; echo "doas -C: syntax ok"
else echo "doas -C: skipped ($DOAS not installed here)"; fi
cd "$S" || die "cd stage"
{ echo "built: $(date -u +%Y-%m-%dT%H:%M:%SZ) on $(uname -srv)"
  echo "cc: $(cc --version | head -1)"
  echo "qubes-linux-utils v4.3.19 2c79ddbf qrexec-lib; qubes-core-agent-linux v4.3.48 e1cf558 qubes-rpc"
  echo "inputs (SHA256 file): $(sha256 -q "$IN/SHA256")"
  echo "CFLAGS: lib $CF; qubes-rpc $CFA"; } > "$OUT/BUILDINFO"
find . -type f | sort | xargs $SUM > "$OUT/SHA256" || die sha256
os=$(echo $OS | tr A-Z a-z)
tar -cf "$OUT/r06-f3-$os.tar" . || die "tar"
cd "$B"
[ ! -L "$B/o" ] || die "output is a symlink"
if [ -e "$B/o" ]; then
  [ -d "$B/o" ] && mv "$B/o" "$W/previous" || die "save existing output"
fi
mv "$OUT" "$B/o" || die "publish output"
OUT=$B/o
cat "$OUT/SHA256"
echo "out: $OUT/r06-f3-$os.tar $(sha256 -q "$OUT/r06-f3-$os.tar" | cut -c1-8)"
echo "BUILD PASS: r06 F3/V1 for $OS"
