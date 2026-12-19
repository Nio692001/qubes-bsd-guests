#!/bin/sh
# Build from the same source additions as the OpenBSD agent patch.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
patch=${TRAY_PATCH:-"$H/../../../common/gui-agent-bsd/0004-bsd-OpenBSD-Wi-Fi-and-Ethernet-tray.patch"}
X=${XROOT:-}/usr/local
O=${OUT:?set OUT to an empty staging directory}/usr/local/libexec/qubes
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for f in network-control.h qubes-network-control.c qubes-network-tray.c test-network-tray.c; do
    awk -v path="b/bsd/gui5/$f" '
        /^diff --git / { copy = 0 }
        $1 == "+++" && $2 == path { copy = 1; next }
        copy && /^\+/ { print substr($0,2) }
    ' "$patch" >"$tmp/$f"
    test -s "$tmp/$f"
done
mkdir -p "$O"
if [ -n "${GUI_CLIENT:-}" ]; then
    test -x "$GUI_CLIENT"
    mkdir -p "$OUT/opt/qubes/bin"
    install -m 555 "$GUI_CLIENT" "$OUT/opt/qubes/bin/qubes-gui"
fi
cd "$tmp"
flags="-O2 -Wall -Wextra -Werror"
cc $flags -I"$H" -o "$O/qubes-network-control" qubes-network-control.c -lcrypto
for f in qubes-network-tray qubes-network-prompt; do
    case $f in
        *prompt) src=$H/$f.c ;;
        *) src=$f.c ;;
    esac
    cc $flags -I"$X/include" -L"$X/lib" -Wl,-rpath-link,"$X/lib" -o "$O/$f" "$src" -lX11
done
chmod 500 "$O/qubes-network-control"
chmod 555 "$O/qubes-network-tray" "$O/qubes-network-prompt"
if [ "${CHECK:-0}" = 1 ]; then
    cc $flags -I"$X/include" -L"$X/lib" -Wl,-rpath-link,"$X/lib" -o test test-network-tray.c -lX11
    LD_LIBRARY_PATH="$X/lib" ./test
    cc $flags -I. -I"$H" -o scan "$H/test-network-freebsd.c" -lcrypto
    ./scan
fi
