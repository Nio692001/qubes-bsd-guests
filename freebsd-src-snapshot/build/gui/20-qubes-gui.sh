# 20-qubes-gui.sh -- qubes-vm-gui-agent: sourced (not run) by qubes-vm-agent's qubes.VMShell and
# qubes.VMRootShell (FreeBSD >= 0.1.4.5, OpenBSD >= 0.1.6.5) from /etc/qubes/vmshell.d before they exec the
# shell. Gives a qvm-run command the environment a Linux qube's GUI session gives it (these guests run no
# qrexec-fork-server, so a call inherits nothing from the session): the X11, local, and system bin dirs in
# PATH, DISPLAY=:0 while the GUI's X server runs, and for a user (not root) one D-Bus session bus per user,
# started on first use and ending with the X server (as qubes.VMShell). Must not exit or exec: the caller goes on.
# QUBES_VMSHELL_USER: root or the user name, exported by the core package's VMShell.
case ":${PATH:-}:" in *:/usr/X11R6/bin:*) ;; *) PATH=${PATH:+$PATH:}/usr/X11R6/bin ;; esac
case ":$PATH:" in *:/usr/local/bin:*) ;; *) PATH=$PATH:/usr/local/bin ;; esac
case ":$PATH:" in *:/sbin:*) ;; *) PATH=$PATH:/sbin ;; esac
case ":$PATH:" in *:/usr/sbin:*) ;; *) PATH=$PATH:/usr/sbin ;; esac
export PATH
# Set a UTF-8 locale when none is set (OpenBSD's default login class sets no LANG), as the session
[ -n "${LC_ALL:-}${LC_CTYPE:-}${LANG:-}" ] || { LANG=C.UTF-8; export LANG; }
if [ -z "${DISPLAY:-}" ] && [ -S /tmp/.X11-unix/X0 ]; then DISPLAY=:0; export DISPLAY; fi
if [ "${QUBES_VMSHELL_USER:-$(id -un)}" != root ] && [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${DISPLAY:-}" ] \
    && command -v dbus-launch >/dev/null 2>&1; then
	_qg_f=/tmp/.qubes-dbus-session.$(id -u)
	if [ -f "$_qg_f" ] && [ -O "$_qg_f" ]; then
		. "$_qg_f"
		kill -0 "${DBUS_SESSION_BUS_PID:-0}" 2>/dev/null || { DBUS_SESSION_BUS_ADDRESS=; rm -f "$_qg_f"; }
	fi
	if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
		(umask 077; dbus-launch --sh-syntax --exit-with-x11 </dev/null >"$_qg_f.$$" 2>/dev/null) \
			&& mv -f "$_qg_f.$$" "$_qg_f" && . "$_qg_f" || rm -f "$_qg_f.$$"
	fi
	[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && export DBUS_SESSION_BUS_ADDRESS DBUS_SESSION_BUS_PID
	unset _qg_f
fi
true
