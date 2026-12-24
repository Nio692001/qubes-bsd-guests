#!/bin/sh
# FreeBSD 15 amd64 with git, gmake, pkgconf and xen-tools 4.21.
# Use a fresh WORK. Outputs are staged, never installed on the build host.
set -eu
R=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "AGENTS-FROM-SOURCE FAIL: $*" >&2; exit 1; }
. "$R/pkg/source-lib.sh"
mode=${1:-build}
case "$mode:$#" in build:0|--dry-run:1|--fetch-only:1) ;; *) die "usage: $0 [--dry-run|--fetch-only]" ;; esac
pin=$R/pins/qubes-core-agents.pin
series=$(cd "${SERIES_DIR:-$R/series/qubes-agents}" && pwd)
base=${QUBES_GIT_BASE:-https://github.com/QubesOS}
repos='qubes-core-vchan-xen qubes-core-qubesdb qubes-core-qrexec qubes-core-agent-linux'
field() { awk -v repo="$1" -v n="$2" '$1==repo {print $n; found++} END {exit found!=1}' "$pin"; }
for repo in $repos; do
	rev=$(field "$repo" 3)
	case "$repo" in
	qubes-core-agent-linux) [ "$rev" = e1cf5585 ] || die "agent-linux pin" ;;
	*) [ "${#rev}" = 40 ] || die "short pin for $repo" ;;
	esac
	echo "$base/$repo $rev"
done
linux_pin=$R/pins/qubes-core-agent-linux.pin
[ "$(awk '$1=="upstream:" {print $5}' "$linux_pin")" = "$(field qubes-core-agent-linux 3)" ] || die "agent-linux pins disagree"
fw=$(awk '$1=="file:" {print $5}' "$linux_pin")
[ "${#fw}" = 64 ] && [ "$fw" = "$(awk '$1=="qubes-core-agent-linux" {for (i=1;i<NF;i++) if ($i=="sha256") print $(i+1)}' "$pin")" ] || die "firewall.py pins disagree"
tarball=xen-4.21.0.tar.gz
url=$(field xen 2)
xhash=$(awk -v t="$tarball" '$1==t {print $3}' "$R/pins/xen.pin")
[ "${url##*/}" = "$tarball" ] && [ "${#xhash}" = 64 ] && [ "$xhash" = "$(field xen 4)" ] || die "Xen pins disagree"
echo "$url sha256 $xhash"
xv=$R/pkg/qubes-vm-agent/xenvchan
[ "$(digest "$xv/0001-vchan-calloc-server-init.patch")" = 88c570829476875027d24e1528af269e9346c465280fde8aebeb251e150667a8 ] || die "Xen calloc patch"
[ "$(digest "$xv/0002-vchan-close-unmap.patch")" = e4740f47a9362dc0dd596af681f8560b87709e6f21cacb472d0a5b241c71b320 ] || die "Xen close-unmap patch"
echo "Xen calloc and close-unmap patches verified"
for repo in qubes-core-qubesdb qubes-core-qrexec; do
	check_series "$series/$repo" "$R/pins/$repo.sha256"
done
cat <<'PLAN'
Build patched Xen vchan, Qubes vchan, QubesDB and qrexec with PAM.
AGENTS_ROOT layout:
  opt/qubes/lib/ libxenvchan.so.4.21 libvchan-xen.so.1 libqubesdb.so libqrexec-utils.so.4
  opt/qubes/bin/ qubesdb-daemon qubesdb-cmd qrexec-agent (--no-fork-server) qrexec-client-vm
  opt/qubes/lib/python/qubesagent/ firewall.py __init__.py
  etc/pam.d/qrexec
PLAN
if [ "$mode" = --dry-run ]; then echo "AGENTS-FROM-SOURCE DRY-RUN OK"; exit 0; fi

WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/agents.XXXXXX")}
mkdir -p "$WORK"
W=$(cd "$WORK" && pwd)
echo "WORK=$W"
case "$W" in *[!a-zA-Z0-9_./-]*) die "WORK must be safe for make flags" ;; esac
for repo in $repos; do
	src=$W/$repo
	rev=$(field "$repo" 3)
	git clone --no-checkout "$base/$repo" "$src"
	git -C "$src" checkout -q --detach "$rev" || die "$repo is not the pinned commit $rev"
	got=$(git -C "$src" rev-parse HEAD)
	case "$got" in "$rev"*) ;; *) die "$repo $got is not the pinned commit $rev" ;; esac
	if [ "${VERIFY_TAGS:-0}" = 1 ] && [ "$repo" != qubes-core-agent-linux ]; then
		tag=$(field "$repo" 5)
		[ "$(git -C "$src" rev-parse "$tag^{commit}")" = "$got" ] || die "$tag is not the pinned commit"
		git -C "$src" verify-tag "$tag" || die "verify $tag"
	fi
done
firewall=$W/qubes-core-agent-linux/qubesagent/firewall.py
[ "$(digest "$firewall")" = "$fw" ] || die "firewall.py hash"
for repo in qubes-core-qubesdb qubes-core-qrexec; do
	apply_series "$W/$repo" "$series/$repo" "$R/pins/$repo.sha256"
done
T=$W/$tarball
[ ! -L "$T" ] || die "refusing symlink $T"
if [ ! -f "$T" ]; then
	if command -v fetch >/dev/null; then fetch -o "$T" "$url"; else curl -fL -o "$T" "$url"; fi
fi
[ "$(digest "$T")" = "$xhash" ] || die "Xen tarball hash"
if [ "$mode" = --fetch-only ]; then echo "AGENTS-FROM-SOURCE FETCH OK $W"; exit 0; fi

A=${AGENTS_ROOT:-$W/agents-root}
while [ "$A" != / ]; do
	case "$A" in */|*/.) A=${A%/*} ;; *) break ;; esac
done
[ -n "$A" ] && [ ! -L "$A" ] && mkdir -p "$A" && [ -d "$A" ] || die "invalid AGENTS_ROOT"
contents=$(ls -A "$A") || die "cannot list AGENTS_ROOT"
[ -z "$contents" ] || die "AGENTS_ROOT must be empty"
A=$(cd "$A" && pwd)
P=$A/opt/qubes
B=$W/prefix
mkdir "$B" "$W/xenvchan"
mkdir -p "$P/bin" "$P/lib/python/qubesagent" "$A/etc/pam.d" "$B/include/vchan-xen" "$B/lib/pkgconfig"
sh "$xv/build-xenvchan.sh" "$T" "$W/xenvchan"
install -m 755 "$W/xenvchan/libxenvchan.so.4.21" "$P/lib/"
xv_sha=$(digest "$P/lib/libxenvchan.so.4.21")
printf '%s  opt/qubes/lib/libxenvchan.so.4.21\n' "$xv_sha" > "$A/BUILD-XENVCHAN.sha256"
ln -s libxenvchan.so.4.21 "$P/lib/libxenvchan.so"
ln -s "$P/lib/libxenvchan.so" "$B/lib/libxenvchan.so"
ln -s "$P/lib/libxenvchan.so.4.21" "$B/lib/libxenvchan.so.4.21"
tar -xzf "$T" -C "$B" xen-4.21.0/tools/include/libxenvchan.h
cp "$B/xen-4.21.0/tools/include/libxenvchan.h" "$B/include/"
export PKG_CONFIG_PATH="$B/lib/pkgconfig:/usr/local/libdata/pkgconfig"
export CFLAGS="-I$B/include -I/usr/local/include -Wno-unused-command-line-argument -D_XOPEN_SOURCE=800 -D__BSD_VISIBLE=1"
export LDFLAGS="-L$B/lib -L$P/lib -L/usr/local/lib -Wl,-rpath-link,$P/lib -Wl,-rpath,/opt/qubes/lib:/usr/local/lib"
export LD_LIBRARY_PATH="$P/lib:/usr/local/lib"
cd "$W/qubes-core-vchan-xen/vchan"
gmake -f Makefile.linux CC=cc PREFIX="$B" LIBDIR="$B/lib" INCLUDEDIR="$B/include" all
cp libvchan.h "$B/include/vchan-xen/"
cp vchan-xen.pc "$B/lib/pkgconfig/"
ln -s vchan-xen.pc "$B/lib/pkgconfig/vchan.pc"
install -m 755 libvchan-xen.so.1 "$P/lib/"
ln -s libvchan-xen.so.1 "$P/lib/libvchan-xen.so"
ln -s "$P/lib/libvchan-xen.so" "$B/lib/libvchan-xen.so"
ln -s "$P/lib/libvchan-xen.so.1" "$B/lib/libvchan-xen.so.1"
cd "$W/qubes-core-qubesdb"
gmake -C daemon CC=cc SYSTEMD=0 BACKEND_VMM=xen
gmake -C client CC=cc
install -m 755 daemon/qubesdb-daemon client/qubesdb-cmd "$P/bin/"
install -m 755 client/libqubesdb.so "$P/lib/"
for cmd in read write rm multiread list watch read-bool; do ln -s qubesdb-cmd "$P/bin/qubesdb-$cmd"; done
cd "$W/qubes-core-qrexec"
gmake -C libqrexec CC=cc
gmake -C agent CC=cc qrexec-agent qrexec-client-vm
strings agent/qrexec-agent | grep -q -- 'no-fork-server' || die "qrexec-agent lacks --no-fork-server"
install -m 755 libqrexec/libqrexec-utils.so.4 "$P/lib/"
ln -s libqrexec-utils.so.4 "$P/lib/libqrexec-utils.so"
install -m 755 agent/qrexec-agent agent/qrexec-client-vm "$P/bin/"
cat > "$A/etc/pam.d/qrexec" <<'PAM'
auth		sufficient	pam_rootok.so
auth		include		system
account		include		system
session		include		system
PAM
install -m 444 "$firewall" "$P/lib/python/qubesagent/firewall.py"
touch "$P/lib/python/qubesagent/__init__.py"
echo "AGENTS-FROM-SOURCE OK AGENTS_ROOT=$A"
