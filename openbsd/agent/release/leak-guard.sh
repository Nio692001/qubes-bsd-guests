#!/bin/ksh
# leak-guard.sh PKG.tgz...: release check for the Qubes OpenBSD packages, run by build-pkg.sh after pkg_create.
# Unpacks each package (all members, +CONTENTS and +DESC included; binaries searched as text) and fails when a file holds
#   - a build-directory path (/build/) or a private-key header;
#   - a date(1)-style time stamp (kern.version, build stamps) in a time zone other than UTC;
#   - in the package metadata (+DESC; +CONTENTS @comment lines): the word "lab", in any case;
#   - any extended regular expression listed in the patterns file, one per line, if that file exists:
#     $LEAK_GUARD_PATTERNS, or leak-guard.patterns next to this script. A builder keeps its own machine and host names
#     there; the file is not part of the source tree.
# Last line per package: LEAK-GUARD OK <pkg> or LEAK-GUARD FAIL <pkg> <n> hit(s); exit 1 if any package failed.
set -u
[ "$#" -gt 0 ] || exit 2
fail() { echo "LEAK-GUARD FAIL $*" >&2; exit 1; }
T=$(mktemp -d /tmp/leakg.XXXXXXXX) || exit 2
trap 'rm -rf "$T"' EXIT
trap 'exit 2' HUP INT TERM
printf '%s\n' '/build/|-----BEGIN [A-Z ]*PRIVATE KEY-----|signify secret key' > "$T/builtin" || fail patterns
PF=${LEAK_GUARD_PATTERNS:-$(dirname "$0")/leak-guard.patterns}
if [ -f "$PF" ]; then
	awk '!/^[[:space:]]*(#|$)/' "$PF" > "$T/builder" || fail patterns
elif [ -n "${LEAK_GUARD_PATTERNS:-}" ]; then fail "missing pattern file"
fi
for rules in "$T/builtin" "$T/builder"; do
	[ -s "$rules" ] || continue
	grep -aE -f "$rules" /dev/null >/dev/null
	[ "$?" = 1 ] || fail "invalid patterns"
done
for p do
	mkdir "$T/tree" && tar xzf "$p" -C "$T/tree" || fail "cannot unpack $p"
	# find -exec ... + propagates a nonzero batch exit. Filenames never cross a line parser.
	find "$T/tree" -type f -exec sh -c '
		t=$1; shift
		for file do
			case "$file" in *.sec) exit 1 ;; esac
			for rules in "$t/builtin" "$t/builder"; do
				[ -s "$rules" ] || continue
				grep -aE -f "$rules" "$file" >/dev/null
				[ "$?" = 1 ] || exit 1
			done
			grep -aoE "[A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9][0-9] [0-9:]{8} [A-Z]{3,} 20[0-9]{2}" "$file" > "$t/tz"
			[ "$?" -lt 2 ] || exit 2
			grep -v " UTC 20" "$t/tz" >/dev/null
			[ "$?" = 1 ] || exit 1
			case "${file##*/}" in
			+DESC) meta=$file ;;
			+CONTENTS) grep -a "^@comment" "$file" > "$t/meta"; [ "$?" -lt 2 ] || exit 2; meta=$t/meta ;;
			*) continue ;;
			esac
			grep -aiw lab "$meta" >/dev/null
			[ "$?" = 1 ] || exit 1
		done
	' sh "$T" {} + || fail "$p"
	rm -rf "$T/tree" || fail cleanup
	echo "LEAK-GUARD OK ${p##*/}"
done
