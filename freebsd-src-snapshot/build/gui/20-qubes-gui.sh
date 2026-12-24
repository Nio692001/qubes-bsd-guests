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
# dbus-launch without --sh-syntax prints plain key=value records.
_qg_read_bus() {
	_qg_addr= _qg_pid=
	while IFS= read -r _qg_line; do
		case $_qg_line in
		DBUS_SESSION_BUS_ADDRESS=unix:*)
			[ -z "$_qg_addr" ] || return 1
			_qg_addr=${_qg_line#*=}
			case $_qg_addr in *[!A-Za-z0-9_./:=,%@+-]*) return 1 ;; esac ;;
		DBUS_SESSION_BUS_PID=*)
			[ -z "$_qg_pid" ] || return 1
			_qg_pid=${_qg_line#*=}
			case $_qg_pid in ''|0*|*[!0-9]*) return 1 ;; esac ;;
		DBUS_SESSION_BUS_WINDOWID=*) case ${_qg_line#*=} in ''|*[!0-9]*) return 1 ;; esac ;;
		*) return 1 ;;
		esac
	done < "$1"
	[ -n "$_qg_addr" ] && [ -n "$_qg_pid" ] && [ "$_qg_pid" -gt 0 ] 2>/dev/null &&
	    kill -0 "$_qg_pid" 2>/dev/null
}
_qg_bus() {
	[ -n "${HOME:-}" ] || return 1
	_qg_dir=$HOME/.qubes-dbus-session
	[ ! -L "$_qg_dir" ] || return 1
	[ -d "$_qg_dir" ] || mkdir -m 700 "$_qg_dir" || return 1
	[ -O "$_qg_dir" ] && [ ! -L "$_qg_dir" ] &&
	    [ "$(LC_ALL=C ls -ld "$_qg_dir" | cut -c1-10)" = drwx------ ] || return 1
	_qg_file=$_qg_dir/bus
	[ ! -L "$_qg_file" ] || return 1
	if [ -e "$_qg_file" ]; then
		[ -f "$_qg_file" ] && [ -O "$_qg_file" ] || return 1
		_qg_read_bus "$_qg_file" && return 0
	fi
	_qg_tmp=$(mktemp "$_qg_dir/bus.XXXXXXXX") || return 1
	[ ! -L "$_qg_tmp" ] && dbus-launch --exit-with-x11 </dev/null >"$_qg_tmp" 2>/dev/null &&
	    _qg_read_bus "$_qg_tmp" && [ ! -L "$_qg_file" ] && mv -f "$_qg_tmp" "$_qg_file" && return 0
	rm -f "$_qg_tmp"
	return 1
}
if [ "${QUBES_VMSHELL_USER:-}" != root ] && [ "$(id -u)" != 0 ] &&
    [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${DISPLAY:-}" ] &&
    command -v dbus-launch >/dev/null 2>&1 && _qg_bus; then
	export DBUS_SESSION_BUS_ADDRESS="$_qg_addr" DBUS_SESSION_BUS_PID="$_qg_pid"
fi
unset -f _qg_read_bus _qg_bus
unset _qg_addr _qg_pid _qg_line _qg_dir _qg_file _qg_tmp
true
