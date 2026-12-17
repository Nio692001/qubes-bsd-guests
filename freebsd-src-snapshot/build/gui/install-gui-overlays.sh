#!/bin/sh
# Overlay the FreeBSD GUI package staging tree before generating its file list.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
R=${1:?usage: install-gui-overlays.sh STAGEDIR}
[ "$#" -eq 1 ] || exit 1
while :; do
	case "$R" in
	/|.|*[!/])
		case "$R" in
		*/.) R=${R%/.}; [ -n "$R" ] || R=/ ;;
		*) break ;;
		esac
		;;
	*/) R=${R%/} ;;
	*) break ;;
	esac
done
[ -n "$R" ] && [ ! -L "$R" ] && { [ ! -e "$R" ] || [ -d "$R" ]; } || exit 1
base=${R%/}

check_dir() {
	p=$base
	oldifs=$IFS; IFS=/
	set -f
	set -- $1
	set +f
	IFS=$oldifs
	for comp do
		[ -n "$comp" ] || continue
		p=$p/$comp
		[ ! -L "$p" ] && { [ ! -e "$p" ] || [ -d "$p" ]; } || exit 1
	done
}
check_overlay() {
	[ -f "$H/${2##*/}" ] && [ ! -L "$H/${2##*/}" ] || exit 1
	check_dir "${2%/*}"
	[ ! -L "$base$2" ] && { [ ! -e "$base$2" ] || [ -f "$base$2" ]; } || exit 1
}
install_overlay() {
	mkdir -p "$base${2%/*}"
	install -m "$1" "$H/${2##*/}" "$base$2"
}
run_overlays() {
	"$1" 0555 /etc/qubes-rpc/qubes.StartApp
	"$1" 0555 /opt/qubes/libexec/qubes-desktop-run
	"$1" 0555 /opt/qubes/libexec/qubes-keymap
	"$1" 0555 /opt/qubes/libexec/qubes-run-xorg
	"$1" 0444 /etc/qubes/vmshell.d/20-qubes-gui.sh
	"$1" 0444 /etc/X11/xorg-qubes.conf.template
	"$1" 0444 /usr/local/share/qubes-gui/xorg-qubes.conf.template
}
run_overlays check_overlay
run_overlays install_overlay
