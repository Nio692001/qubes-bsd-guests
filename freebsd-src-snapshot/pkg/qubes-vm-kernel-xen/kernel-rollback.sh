# Embedded in the package hooks. The builder supplies action, kernel_dir,
# incoming (kernel digest) and full (whether this package owns modules).
R=${PKG_ROOTDIR:-}
export LC_ALL=C
kd=$R/boot/$kernel_dir
pd=$kd.prev
for d in "$R/boot" "$kd" "$pd" "$R/usr" "$R/usr/local" "$R/usr/local/sbin"; do
	[ ! -L "$d" ] || exit 1
done
for x in "$R/usr/local/sbin/$helper_name" "$kd/kernel" "$pd/kernel" "$pd/BOOT_ID" "$pd/MODULES" "$pd/INCOMPLETE" \
    "$kd/linker.hints" "$pd/linker.hints"; do
	[ ! -L "$x" ] && { [ ! -e "$x" ] || [ -f "$x" ]; } || exit 1
done
safe_ko_link() {
	tgt=$(readlink "$2") || return 1
	case "$tgt" in
	''|*/*|.*|*[!A-Za-z0-9._+-]*) return 1 ;;
	*.ko) ;;
	*) return 1 ;;
	esac
	[ -f "$1/$tgt" ] && [ ! -L "$1/$tgt" ] && [ -s "$1/$tgt" ]
}
for dir in "$kd" "$pd"; do
	for x in "$dir"/*.ko; do
		if [ -L "$x" ]; then
			safe_ko_link "$dir" "$x" || exit 1
		else
			[ ! -e "$x" ] || [ -f "$x" ] || exit 1
		fi
	done
done
# Hash the kernel and its modules together. A kernel-only legacy backup
# cannot stand in for a standalone package's missing module set.
module_list() (
	cd "$1" || exit 1
	[ -s linker.hints ] && [ ! -L linker.hints ] || exit 1
	seen=0
	sha256 -r kernel || exit 1
	for f in ./*.ko; do
		if [ -L "$f" ]; then
			safe_ko_link . "$f" || exit 1
			tgt=$(readlink "$f") || exit 1
			printf 'symlink %s -> %s\n' "$f" "$tgt" || exit 1
			seen=1
		elif [ -f "$f" ]; then
			sha256 -r "$f" || exit 1
			seen=1
		fi
	done
	[ "$seen" = 1 ] || exit 1
	sha256 -r linker.hints || exit 1
)
usable() {
	[ -s "$pd/kernel" ] && [ ! -e "$pd/INCOMPLETE" ] || return 1
	if [ -s "$pd/MODULES" ]; then
		module_list "$pd" | cmp -s - "$pd/MODULES"
	else
		[ "$full" = 0 ] && [ ! -e "$pd/MODULES" ]
	fi
}
# Keep hard links (and symlink copies) to the previous generation until the last rename.
# The old and new files always live on the destination file system.
restore_old() {
	for file in "$dest"/*.ko "$dest/linker.hints" "$dest/kernel" "$dest/BOOT_ID" "$dest/MODULES"; do
		[ -f "$file" ] || [ -L "$file" ] || continue
		[ -f "$stage/old/${file##*/}" ] || [ -L "$stage/old/${file##*/}" ] || rm -f "$file" || return 1
	done
	for file in "$stage/old"/*; do
		[ -f "$file" ] || [ -L "$file" ] || continue
		if [ -L "$file" ]; then
			mv -f "$file" "$dest/" || return 1
		else
			[ "$file" -ef "$dest/${file##*/}" ] || mv -f "$file" "$dest/" || return 1
		fi
	done
	if [ "$dest" = "$pd" ] && [ "$incomplete" = 0 ]; then rm -f "$pd/INCOMPLETE" || return 1; fi
}
cleanup_set() {
	trap '' HUP INT TERM
	if [ "$publishing" = 1 ] && ! restore_old; then
		echo "cannot roll back $dest, recovery files kept in $stage" >&2
		return 1
	fi
	rm -rf "$stage"
}
stage_set() {
	dest=$2
	mkdir -p "$dest" || exit 1
	publishing=0
	stage=$(mktemp -d "$dest/.kernel.XXXXXX") || exit 1
	trap cleanup_set EXIT
	trap 'exit 1' HUP INT TERM
	cp -p "$1/kernel" "$stage/kernel" || exit 1
	if [ -s "$1/linker.hints" ]; then
		cp -p "$1/linker.hints" "$stage/" || exit 1
		for file in "$1"/*.ko; do
			if [ -L "$file" ]; then
				safe_ko_link "$1" "$file" || exit 1
				tgt=$(readlink "$file") || exit 1
				ln -s "$tgt" "$stage/${file##*/}" || exit 1
			elif [ -f "$file" ]; then
				cp -p "$file" "$stage/${file##*/}" || exit 1
			fi
		done
		module_list "$stage" > "$stage/MODULES" || exit 1
	fi
}
publish_set() {
	mkdir "$stage/old" || exit 1
	for file in "$1"/*.ko "$1/linker.hints" "$1/kernel" "$1/BOOT_ID" "$1/MODULES"; do
		if [ -L "$file" ]; then
			tgt=$(readlink "$file") || exit 1
			ln -s "$tgt" "$stage/old/${file##*/}" || exit 1
		elif [ -f "$file" ]; then
			ln "$file" "$stage/old/" || exit 1
		fi
	done
	incomplete=0
	[ ! -e "$pd/INCOMPLETE" ] || incomplete=1
	publishing=1
	# Never copy over a bootable file. Stage on /boot and rename the
	# kernel last. A partially published backup is never used on delete.
	if [ "$1" = "$pd" ]; then : > "$pd/INCOMPLETE" || exit 1; fi
	if [ -s "$stage/MODULES" ] || [ "$1" = "$pd" ]; then
		for file in "$1"/*.ko "$1/linker.hints"; do
			[ -f "$file" ] || [ -L "$file" ] || continue
			[ -f "$stage/${file##*/}" ] || [ -L "$stage/${file##*/}" ] || rm -f "$file" || exit 1
		done
		if [ -s "$stage/MODULES" ]; then
			mv -f "$stage"/*.ko "$stage/linker.hints" "$1/" || exit 1
		fi
	fi
	if [ "$1" = "$pd" ]; then
		for file in MODULES BOOT_ID; do
			if [ -s "$stage/$file" ]; then mv -f "$stage/$file" "$pd/$file" || exit 1
			else rm -f "$pd/$file" || exit 1; fi
		done
	fi
	mv -f "$stage/kernel" "$1/kernel" || exit 1
	if [ "$1" = "$pd" ]; then rm -f "$pd/INCOMPLETE" || exit 1; fi
	publishing=0
}
case "$action" in
save)
	[ -s "$kd/kernel" ] || exit 0
	digest=$(sha256 -q "$kd/kernel") || exit 1
	[ "$digest" != "$incoming" ] || exit 0
	# A clock step changes kern.boottime. Prefer a per-boot identifier,
	# falling back to the running kernel build on older releases.
	id=$(sysctl -nx kern.boot_id 2>/dev/null) || id=
	[ -n "$id" ] || id=$(sysctl -n kern.version 2>/dev/null) || id=
	bf=$(sysctl -n kern.bootfile 2>/dev/null) || bf=
	if [ -n "$R" ] && [ "$R" != / ] && [ "${QUBES_TEST_ROOT:-}" = "$R" ] &&
	    [ -f "$R/.qubes-test-hooks" ] && [ ! -L "$R/.qubes-test-hooks" ]; then
		id=${QUBES_TEST_BOOT_ID:-$id}
		bf=${QUBES_TEST_BOOTFILE:-$bf}
	fi
	if [ "$bf" = "/boot/$kernel_dir.prev/kernel" ]; then exit 0; fi
	if [ "$bf" != "/boot/$kernel_dir/kernel" ]; then
		id=
	elif [ -n "$id" ] && [ -s "$pd/kernel" ] && [ ! -e "$pd/INCOMPLETE" ] &&
	    [ "$(cat "$pd/BOOT_ID" 2>/dev/null)" = "$id" ]; then
		echo "/boot/$kernel_dir.prev/kernel kept: it is the kernel this qube booted"
		exit 0
	fi
	stage_set "$kd" "$pd"
	if [ -n "$id" ]; then printf '%s\n' "$id" > "$stage/BOOT_ID" || exit 1; fi
	publish_set "$pd"
	echo "the kernel it replaces is kept as /boot/$kernel_dir.prev/kernel"
	exit 0 ;;
check)
	# Continue into the embedded disable hook if rollback is unavailable.
	if usable; then exit 0; fi ;;
restore)
	[ ! -e "$kd/kernel" ] || exit 0
	if [ -e "$pd/kernel" ] && [ ! -s "$pd/kernel" ]; then exit 1; fi
	if usable; then
		stage_set "$pd" "$kd"
		publish_set "$kd"
		echo "restored /boot/$kernel_dir.prev/kernel"
	else
		echo "no /boot/$kernel_dir.prev/kernel with matching modules to put back" >&2
	fi
	exit 0 ;;
*) exit 1 ;;
esac
