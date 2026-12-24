#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Run one fuzz binary for a bounded wall-clock duration, preserving saved
# crash/timeout artifacts and restarting with a fresh seed after a failure so
# one baseline bug does not stop a timed campaign early.
#
#   run.sh BINARY SECONDS OUTDIR [SEED] [MAX_FAILURES]
set -u
if [ "$#" -lt 3 ]; then
	echo "usage: $0 BINARY SECONDS OUTDIR [SEED] [MAX_FAILURES]" >&2
	exit 2
fi
bin=$1
secs=$2
out=$3
seed=${4:-1}
maxfail=${5:-10}

name=$(basename "$bin")
case "$bin" in
*/tsan/*) name="${name}-tsan" ;;
esac

mkdir -p "$out" "$out/$name.corpus" "$out/$name.artifacts"
log="$out/$name.log"
: > "$log"

export ASAN_OPTIONS="detect_leaks=0:symbolize=1:abort_on_error=1:allocator_may_return_null=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"
export TSAN_OPTIONS="halt_on_error=1:exitcode=66:second_deadlock_stack=1"

end=$(( $(date +%s) + secs ))
fails=0

while :; do
	left=$(( end - $(date +%s) ))
	[ "$left" -gt 0 ] || break
	echo "run: start $name seed=$seed left=${left}s" >> "$log"
	case "$bin" in
	*/tsan/*)
		"$bin" -max_total_time="$left" -seed="$seed" \
			-artifact_prefix="$out/$name.artifacts/${name}-s${seed}-" \
			>> "$log" 2>&1
		;;
	*)
		"$bin" "$out/$name.corpus" -max_total_time="$left" -seed="$seed" \
			-artifact_prefix="$out/$name.artifacts/${name}-s${seed}-" \
			>> "$log" 2>&1
		;;
	esac
	rc=$?
	echo "run: exit $name seed=$seed rc=$rc" >> "$log"
	[ "$rc" -eq 0 ] && break
	fails=$(( fails + 1 ))
	[ "$fails" -ge "$maxfail" ] && break
	seed=$(( seed + 1 ))
done

echo "run: finished $name failures=$fails" >> "$log"
exit 0
