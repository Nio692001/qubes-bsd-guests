#!/bin/sh
# meminfo.sh ROOT [GUEST]: put Qubes memory reporting into a FreeBSD image root, so qmemman balances the qube like a
# Linux qube (2026-12-11). The kernel side is stock: GENERIC's xenballoon(4) follows memory/target, and with
# memory < maxmem the qube boots on populate-on-demand and the balloon gives the rest back (populate-on-demand starts at memory and grows up to maxmem as demand rises).
#   GUEST/meminfo/meminfo-writer.c -> compiled here (cc, libxenstore, libkvm) -> ROOT/opt/qubes/bin/meminfo-writer (555)
#   GUEST/meminfo/qubes_meminfo    -> ROOT/usr/local/etc/rc.d/qubes_meminfo (555)
#   rc.conf qubes_meminfo_enable=YES (it starts only when dom0 sets /qubes-service/meminfo-writer, i.e. maxmem > 0)
# Sources are checked against GUEST/meminfo/SHA256SUMS first; ROOT must hold the agents and libxenstore. Runs again
# without change; no chroot. Last line is the verdict.
set -u
R=${1:?usage: meminfo.sh ROOT [GUEST]}; G=${2:-$(dirname "$0")/../../guest}; M=$G/meminfo
die() { echo "MEMINFO FAIL: $*"; exit 1; }
h() { sha256 -q "$1" 2>/dev/null || sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
[ -d "$R" ] && [ ! -L "$R" ] || die "invalid image root"
[ -s "$M/SHA256SUMS" ] && [ ! -L "$M/SHA256SUMS" ] || die "missing input list"
awk 'NF != 2 || ($2 != "meminfo-writer.c" && $2 != "qubes_meminfo") || seen[$2]++ {exit 1}
     END {if (NR != 2) exit 1}' "$M/SHA256SUMS" || die "invalid input list"
while read -r want f || [ -n "$want$f" ]; do
	[ -f "$M/$f" ] && [ ! -L "$M/$f" ] && [ "$(h "$M/$f")" = "$want" ] || die "source hash $f"
done < "$M/SHA256SUMS"
[ -x "$R/opt/qubes/bin/qubesdb-read" ] || die "no agents in $R"
[ -x "$R/usr/local/etc/rc.d/qubes_agent" ] || die "no rc.d qubes_agent in $R"
ls "$R"/usr/local/lib/libxenstore.so.4* >/dev/null 2>&1 || die "no libxenstore in $R"
T=$(mktemp -d /tmp/meminfo.XXXXXX) || die mktemp
trap 'rm -rf "$T"' EXIT
trap 'exit 1' HUP INT TERM
cc -O2 -fPIE -pie -fstack-protector-strong -D_FORTIFY_SOURCE=2 -Wall -Wextra -Werror -I/usr/local/include -o "$T/meminfo-writer" "$M/meminfo-writer.c" \
   -L/usr/local/lib -Wl,-rpath,/opt/qubes/lib:/usr/local/lib -lxenstore -lkvm || die "compile"
install -o root -g wheel -m 555 "$T/meminfo-writer" "$R/opt/qubes/bin/meminfo-writer" || die "install meminfo-writer"
install -o root -g wheel -m 555 "$M/qubes_meminfo" "$R/usr/local/etc/rc.d/qubes_meminfo" || die "install rc.d"
sysrc -f "$R/etc/rc.conf" qubes_meminfo_enable=YES >/dev/null || die rc.conf
e=$(sysrc -f "$R/etc/rc.conf" -n qubes_meminfo_enable)
[ "$e" = YES ] || die "check enable=$e"
echo "MEMINFO OK: writer $(h "$R/opt/qubes/bin/meminfo-writer" | cut -c1-8) rc $(h "$R/usr/local/etc/rc.d/qubes_meminfo" | cut -c1-8) enable=$e"
