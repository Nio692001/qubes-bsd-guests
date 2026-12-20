#!/bin/sh
# build-gui-freebsd.sh -- the Qubes GUI agent for FreeBSD 15.1, built on a FreeBSD 15.1 builder.
# GUISRC: qubes-gui-agent-linux with common/gui-agent-bsd patches 0001 to 0006 applied in order.
# GUICOMMON: qubes-gui-common (for its include/ headers); default beside GUISRC.
# XROOT: a staging root the X packages were installed into with pkg -r (xorg-server, libX11,
#        libXdamage, libXcomposite, libXcursor, libXfixes, libXrandr, libXpm, png, libunistring,
#        xorgproto, pixman, pkgconf); its static libraries are linked into the small helpers.
# The Qubes side: /opt/qubes (libvchan-xen and libqubesdb, from the qubes-vm-agent build) and
# xen-tools' libxengnttab in /usr/local/lib. QSRC: where qubesdb-client.h is, if /opt/qubes/include lacks it.
# Out: $OUT/{etc,opt/qubes,usr/local} laid out for / of the guest. Next: install-gui-overlays.sh $OUT,
# then build-pkg-freebsd.sh. Last line: BUILD-OK or BUILD-FAIL.
set -e
H=$(cd "$(dirname "$0")" && pwd)
T=$(cd "${GUISRC:?set GUISRC to the patched qubes-gui-agent-linux tree}" && pwd)
GC=${GUICOMMON:-$T/../qubes-gui-common}
O=${OUT:?set OUT}
XR=${XROOT:?set XROOT}
QP=${QPREFIX:-/opt/qubes}
QSRC=${QSRC:-}
MD=/usr/local/lib/xorg/modules
[ -f "$T/bsd/gui5/network-control.h" ] || { echo "BUILD-FAIL $T lacks patch 0004"; exit 1; }
rm -rf "$O"; mkdir -p "$O/o" "$O$QP/bin" "$O/usr/local/lib" "$O$MD/drivers" "$O$MD/input" \
    "$O$QP/libexec" "$O/usr/local/share/qubes-gui" "$O/usr/local/etc/rc.d"
export PKG_CONFIG_SYSROOT_DIR=$XR
export PKG_CONFIG_LIBDIR=$XR/usr/local/libdata/pkgconfig:$XR/usr/local/lib/pkgconfig:$XR/usr/local/share/pkgconfig
PC="pkg-config"
XI="$($PC --cflags xorg-server pixman-1 x11) -I$XR/usr/local/include -I/usr/local/include"
XL="-L$XR/usr/local/lib -Wl,-rpath-link,$XR/usr/local/lib"
QI="-I$QP/include -I$QP/include/vchan-xen ${QSRC:+-I$QSRC}"
GI="-I$T/include -I$GC/include -I$T/gui-agent"
CF="-O2 -g -Wall -Wno-unused-parameter -fPIC"
fail=0
c() { o=$1; shift; echo "cc $*"; cc $CF "$@" -c -o "$O/o/$o.o" || { echo "COMPILE-FAIL $o"; fail=1; sf=1; }; }

# 1. qubes-gui
sf=0
for f in vmside txrx-vchan error list encoding clipboard-png; do
	c ga_$f $GI $XI $QI \
	    -DQUBES_RUN_XORG=\"$QP/libexec/qubes-run-xorg\" \
	    -DSTATUS_FILE_PATH=\"/var/run/qubes/gui-agent.status\" \
	    -DQUBES_SERVICE_DIR=\"/var/run/qubes-service\" \
	    "$T/gui-agent/$f.c"
done
[ $sf = 0 ] && { cc -o "$O$QP/bin/qubes-gui" "$O"/o/ga_*.o \
    -L$QP/lib -Wl,-rpath,$QP/lib -lvchan-xen -lqubesdb \
    $XL -L/usr/local/lib -Wl,-rpath,/usr/local/lib -lX11 -lXdamage -lXcomposite -lXcursor -lXfixes \
    -lpng16 -lz -lm -lunistring -lpthread \
    && echo "LINK-OK qubes-gui" || { echo "LINK-FAIL qubes-gui"; fail=1; }; }

# 2. libxf86-qubes-common.so (one copy, shared by both drivers)
sf=0
c xc "-I$T/bsd" $XI "$T/xf86-qubes-common/xf86-qubes-common.c"
[ $sf = 0 ] && cc -shared -o "$O/usr/local/lib/libxf86-qubes-common.so" "$O/o/xc.o" \
    && echo "LINK-OK libxf86-qubes-common" || { echo "LINK-FAIL libxf86-qubes-common"; fail=1; }

# 3. dummyqbs_drv.so against xen-tools' libxengnttab
sf=0
for f in dummy_driver dummy_cursor; do
	c dq_$f -DHAVE_CONFIG_H -DDUMMY_NO_GLAMOR "-I$T/bsd" $XI -I$T/include "$T/xf86-video-dummy/src/$f.c"
done
c dq_list $GI "$T/gui-agent/list.c"
[ $sf = 0 ] && cc -shared -o "$O$MD/drivers/dummyqbs_drv.so" "$O"/o/dq_*.o \
    -L"$O/usr/local/lib" -lxf86-qubes-common -L/usr/local/lib -Wl,-rpath,/usr/local/lib -lxengnttab \
    && echo "LINK-OK dummyqbs_drv" || { echo "LINK-FAIL dummyqbs_drv"; fail=1; }

# 4. qubes_drv.so (input)
sf=0
c qi_qubes -DHAVE_CONFIG_H "-I$T/bsd" $XI -I$T/include -I$GC/include -I$T/gui-agent "$T/xf86-input-mfndev/src/qubes.c"
[ $sf = 0 ] && cc -shared -o "$O$MD/input/qubes_drv.so" "$O/o/qi_qubes.o" \
    -L"$O/usr/local/lib" -lxf86-qubes-common \
    && echo "LINK-OK qubes_drv" || { echo "LINK-FAIL qubes_drv"; fail=1; }

# 5. static Xlib helpers: qgui-xwin (window check), qubes-img-rgba (qubes.GetImageRGBA),
#    qubes-set-monitor-layout (qubes.SetMonitorLayout)
XS=$XR/usr/local/lib
cc -O2 -Wall -static $XI -o "$O$QP/libexec/qgui-xwin" "$T/bsd/windraw/qgui-xwin.c" \
    $XS/libX11.a $XS/libxcb.a $XS/libXau.a $XS/libXdmcp.a -lpthread && strip "$O$QP/libexec/qgui-xwin" \
    && echo "LINK-OK qgui-xwin" || { echo "LINK-FAIL qgui-xwin"; fail=1; }
cc -O2 -Wall -static $XI -o "$O$QP/libexec/qubes-img-rgba" "$T/bsd/gui5/qubes-img-rgba.c" \
    $XS/libpng16.a /usr/lib/libz.a $XS/libXpm.a $XS/libX11.a $XS/libxcb.a $XS/libXau.a $XS/libXdmcp.a -lm -lpthread \
    && echo "LINK-OK qubes-img-rgba" || { echo "LINK-FAIL qubes-img-rgba"; fail=1; }
cc -O2 -Wall -static $XI -o "$O$QP/libexec/qubes-set-monitor-layout" "$T/bsd/gui5/qubes-set-monitor-layout.c" \
    $XS/libXrandr.a $XS/libXrender.a $XS/libXext.a $XS/libX11.a $XS/libxcb.a $XS/libXau.a $XS/libXdmcp.a -lpthread \
    && echo "LINK-OK qubes-set-monitor-layout" || { echo "LINK-FAIL qubes-set-monitor-layout"; fail=1; }

# 6. window icons to dom0 (C port of upstream icon-sender)
cc -O2 -Wall $XI -o "$O$QP/bin/qubes-icon-sender" "$T/bsd/gui5/qubes-icon-sender.c" $XL -L/usr/local/lib -Wl,-rpath,/usr/local/lib -lX11 && strip "$O$QP/bin/qubes-icon-sender" \
    && echo "LINK-OK qubes-icon-sender" || { echo "LINK-FAIL qubes-icon-sender"; fail=1; }

# 7. scripts: the qrexec services, their rpc-config, the helpers, post-install
mkdir -p "$O/etc/qubes-rpc" "$O/etc/qubes/rpc-config" "$O/etc/qubes/post-install.d"
install -m 755 "$T/bsd/qubes-run-xorg" "$O$QP/libexec/qubes-run-xorg"
install -m 555 "$T/bsd/windraw/qgui-windraw" "$O$QP/bin/qgui-windraw"
for f in qubes.GetAppmenus qubes.GetImageRGBA qubes.StartApp qubes.VMExecGUI qubes.ShowInTerminal \
    qubes.SelectFile qubes.SelectDirectory qubes.SetMonitorLayout; do
	install -m 755 "$T/bsd/gui5/rpc/$f" "$O/etc/qubes-rpc/$f"
done
for f in qubes.StartApp qubes.VMExecGUI qubes.ShowInTerminal qubes.SelectFile qubes.SelectDirectory; do
	install -m 644 "$T/bsd/gui5/rpc-config/$f" "$O/etc/qubes/rpc-config/$f"
done
for f in qubes-xdg-icon qubes-desktop-run qubes-gui-ask; do install -m 755 "$T/bsd/gui5/rpc/$f" "$O$QP/libexec/$f"; done
install -m 755 "$T/bsd/gui5/qubes-gui-selftest" "$O$QP/bin/qubes-gui-selftest"
install -m 755 "$T/bsd/gui5/qubes-gui-svccheck" "$O$QP/bin/qubes-gui-svccheck"
install -m 755 "$T/bsd/gui5/qubes-keymap" "$O$QP/libexec/qubes-keymap"
install -m 755 "$T/bsd/gui5/qubes-icon-sender-run" "$O$QP/libexec/qubes-icon-sender-run"
install -m 755 "$T/bsd/gui5/20-qubes-gui-agent.sh" "$O/etc/qubes/post-install.d/20-qubes-gui-agent.sh"
install -m 644 "$T/bsd/gui5/profile-display.sh" "$O/usr/local/share/qubes-gui/profile-display.sh"
install -m 644 "$T/bsd/xorg-qubes.conf.template" "$O/usr/local/share/qubes-gui/"
# FreeBSD's own: rc.d script, and the session wait (the FreeBSD agent writes no /var/run/qubes-rc-done,
# which the shared OpenBSD version of qubes.WaitForSession waits for)
install -m 555 "$H/qubes_gui.rc" "$O/usr/local/etc/rc.d/qubes_gui"
install -m 755 "$H/qubes.WaitForSession" "$O/etc/qubes-rpc/qubes.WaitForSession"
rm -rf "$O/o"
[ $fail = 0 ] && echo BUILD-OK || { echo BUILD-FAIL; exit 1; }
