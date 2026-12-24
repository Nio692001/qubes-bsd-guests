# Shared by the agent and OPNsense source builds. Keep the ordered digest
# lists in the repository, independent of caller-supplied series directories.
digest() {
	if command -v sha256 >/dev/null; then sha256 -q "$1"
	else sum=$(sha256sum < "$1") || return 1; echo "${sum%% *}"; fi
}

check_series() (
	dir=$1; pins=$2
	expected=$(awk '{print $2}' "$pins") || die "read $pins"
	actual=$(awk 'NF && !/^#/ {print}' "$dir/series") || die "read $dir/series"
	[ -n "$expected" ] && [ "$actual" = "$expected" ] || die "unexpected patch list or order in $dir/series"
	while read -r hash name || [ -n "$hash$name" ]; do
		[ "$(digest "$dir/$name")" = "$hash" ] || die "changed or missing $name"
		echo "patch ok $name"
	done < "$pins"
)

apply_series() (
	src=$1; dir=$2; pins=$3
	while read -r hash name || [ -n "$hash$name" ]; do
		[ "$(digest "$dir/$name")" = "$hash" ] || die "changed or missing $name"
		git -C "$src" apply --index --whitespace=nowarn "$dir/$name" || die "apply $name"
	done < "$pins"
)
