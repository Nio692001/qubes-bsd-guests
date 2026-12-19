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
PAT='/build/|-----BEGIN [A-Z ]*PRIVATE KEY-----'
PF=${LEAK_GUARD_PATTERNS:-$(dirname "$0")/leak-guard.patterns}
if [ -f "$PF" ]; then
	x=$(grep -vE '^[[:space:]]*(#|$)' "$PF" | paste -sd '|' -)
	[ -n "$x" ] && PAT="$PAT|$x"
	echo "LEAK-GUARD patterns: built-in + $(grep -cvE '^[[:space:]]*(#|$)' "$PF") from $(basename "$PF")"
else
	echo "LEAK-GUARD patterns: built-in only"
fi
[ $# -ge 1 ] || { echo "usage: leak-guard.sh PKG.tgz..."; exit 2; }
rc=0
for p in "$@"; do
	[ -f "$p" ] || { echo "LEAK-GUARD FAIL $p missing"; rc=1; continue; }
	T=$(mktemp -d /tmp/leakg.XXXXXX) || exit 2
	tar xzf "$p" -C $T 2>/dev/null || { echo "LEAK-GUARD FAIL $p does not unpack"; rm -rf $T; rc=1; continue; }
	hits=$( (cd $T && grep -raoE -- "$PAT" . | sort | uniq -c | sort -rn | head -20) )
	tz=$( (cd $T && grep -raoE '[A-Z][a-z][a-z] [A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] [A-Z][A-Z][A-Z]+ 20[0-9][0-9]' . | grep -v ' UTC 20' | sort | uniq -c | head -10) )
	meta=$( (cd $T && for m in +DESC +CONTENTS; do [ -f $m ] || continue
		if [ $m = +CONTENTS ]; then grep -E '^@comment' $m; else cat $m; fi | grep -inwE 'lab' | sed "s|^|$m:|"; done) )
	n=$( { [ -n "$hits" ] && echo "$hits"; [ -n "$tz" ] && echo "$tz"; [ -n "$meta" ] && echo "$meta"; } | grep -c . )
	if [ "$n" -eq 0 ]; then
		echo "LEAK-GUARD OK $(basename $p) ($(cd $T && find . -type f | wc -l | tr -d ' ') files searched)"
	else
		[ -n "$hits" ] && echo "$hits" | sed 's/^/  content: /' | cut -c1-200
		[ -n "$tz" ] && echo "$tz" | sed 's/^/  time zone: /' | cut -c1-200
		[ -n "$meta" ] && echo "$meta" | sed 's/^/  metadata: /' | cut -c1-200
		echo "LEAK-GUARD FAIL $(basename $p) $n hit(s)"; rc=1
	fi
	rm -rf $T
done
exit $rc
