#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Planted-bug self-test for the BSD guest fuzzing suite.
#
#   fuzz/check-harness.sh SCRATCH_DIR [SECONDS] [NAME...]
#
# Run from the repository root. Copies the needed sources and fuzz/ into
# SCRATCH_DIR, proves an unmutated clean-path control passes without crashing
# (separating known baseline bugs in the unfixed tree from planted mutants),
# plants one known bug per C driver plus a UBSan-only signed-overflow mutant
# (ubsan-save), builds each mutant, runs it for up to SECONDS (default 60),
# verifies the driver stops with the expected failure signature, saves a
# reproducer file, and replays that reproducer to failure.
set -u

if [ "$#" -lt 1 ]; then
	echo "usage: $0 SCRATCH_DIR [SECONDS] [NAME...]" >&2
	exit 2
fi

scratch=$1
secs=${2:-60}
if [ "$#" -ge 2 ]; then
	shift 2
else
	shift "$#"
fi
only=" $* "
root=$(pwd)
missed=0

MAKE_CMD=gmake
command -v gmake >/dev/null 2>&1 || MAKE_CMD=make

export ASAN_OPTIONS="detect_leaks=0:symbolize=1:abort_on_error=1:allocator_may_return_null=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"

copy_tree() {
	dst=$1
	rm -rf "$dst"
	mkdir -p "$dst"
	(cd "$root" && tar -cf - --exclude=fuzz/build \
		fuzz \
		freebsd-src-snapshot/pkg/qubes-vm-agent/src \
		freebsd-src-snapshot/build/gui \
		freebsd-src-snapshot/guest/meminfo \
		openbsd/agent/qubes-vm-agent/src/fstrim \
		openbsd/agent/qubes-vm-agent/src/net \
		openbsd/agent/qubes-vm-agent/src/wifi \
		openbsd/user-qrexec \
		common/audio-sndio/libsndio) | tar -xf - -C "$dst"
}

check_control() {
	target=$1
	cdir="$scratch/_control_$target"
	[ -f "$cdir/.ok" ] && return 0
	copy_tree "$cdir"
	if ! "$MAKE_CMD" -s -C "$cdir/fuzz" EXTRA_CFLAGS="-DFUZZ_CHECK_CLEAN_PATH" \
	    "build/asan/$target" > "$cdir/build.log" 2>&1; then
		echo "BROKEN control-$target: clean-path build failed"
		cat "$cdir/build.log" >&2
		missed=1
		return 1
	fi
	mkdir -p "$cdir/out"
	if ! (cd "$cdir/fuzz" && timeout 20 "build/asan/$target" \
	    -max_total_time=2 -seed=1 -artifact_prefix="$cdir/out/$target-" \
	    > "$cdir/run.log" 2>&1); then
		echo "BROKEN control-$target: clean-path control crashed before planting mutant"
		tail -n 20 "$cdir/run.log" >&2
		missed=1
		return 1
	fi
	touch "$cdir/.ok"
	echo "CONTROL-OK $target (2 s clean-path run, 0 crashes)"
	return 0
}

mutant() {
	name=$1
	target=$2
	file=$3
	from=$4
	to=$5
	sig=$6

	[ "$only" = "  " ] || case "$only" in *" $name "*) ;; *) return ;; esac

	check_control "$target" || return

	dir="$scratch/$name"
	copy_tree "$dir"
	if ! grep -qF -- "$from" "$dir/$file"; then
		echo "BROKEN $name: pattern not found in $file"
		missed=1
		return
	fi
	python3 -c 'import sys; p,a,b=sys.argv[1:]; s=open(p).read(); assert a in s; open(p,"w").write(s.replace(a,b,1))' \
		"$dir/$file" "$from" "$to"
	if ! "$MAKE_CMD" -s -C "$dir/fuzz" EXTRA_CFLAGS="-DFUZZ_CHECK_CLEAN_PATH" \
	    "build/asan/$target" > "$dir/build.log" 2>&1; then
		echo "BROKEN $name: mutant build failed"
		tail -n 20 "$dir/build.log" >&2
		missed=1
		return
	fi

	mkdir -p "$dir/out"
	if (cd "$dir/fuzz" && timeout $((secs + 30)) \
	    "build/asan/$target" -max_total_time="$secs" -seed=1 \
	    -artifact_prefix="$dir/out/$name-" > "$dir/run.log" 2>&1); then
		echo "MISSED $name: ran $secs s without failing"
		missed=1
		return
	fi

	if ! grep -Eq "$sig" "$dir/run.log"; then
		echo "MISSED $name: stopped but signature '$sig' not found in run.log"
		tail -n 15 "$dir/run.log" >&2
		missed=1
		return
	fi
	why=$(grep -m1 -E "$sig" "$dir/run.log" | cut -c1-140)
	saved=$(ls "$dir/out/$name"-crash-* "$dir/out/$name"-timeout-* "$dir/out/$name"-oom-* 2>/dev/null | head -n 1)
	if [ -z "$saved" ]; then
		echo "MISSED $name: stopped without saving reproducer artifact ($why)"
		missed=1
		return
	fi

	if (cd "$dir/fuzz" && timeout 30 "build/asan/$target" "$saved" > "$dir/replay.log" 2>&1); then
		echo "MISSED $name: saved $(basename "$saved") did NOT fail on replay"
		missed=1
		return
	fi
	echo "CAUGHT $name ($target): $why [saved $(basename "$saved"), fails on replay]"
}

# 1. fuzz_vmexec: disable NUL byte rejection in real qubes-vmexec.c
mutant vmexec-nul fuzz_vmexec \
	freebsd-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c \
	'if (v == 0) {' \
	'if (0 && v == 0) {' \
	'FUZZ_BUG\[vmexec_invalid_accepted\]'

# 2. fuzz_usbpolicy_import: break device descriptor type check in real usbpolicy.h
mutant usbpol-devtype fuzz_usbpolicy_import \
	freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/usbpolicy.h \
	'if (dev == NULL || dlen < 18 || dev[0] < 18 || dev[1] != 1) {' \
	'if (dev == NULL || dlen < 18 || dev[0] < 18 || dev[1] == 99) {' \
	'FUZZ_BUG\[usbpol_bad_devdesc_accepted\]'

# 3. fuzz_xnb_ring_obsd: allow undersized Ethernet frame (< 14 bytes) on TX
mutant xnb-tx-undersize fuzz_xnb_ring_obsd \
	fuzz/fuzz_xnb_ring_obsd.c \
	'if (req.txq_size < ETHER_HDR_LEN ||' \
	'if (req.txq_size < 1 ||' \
	'FUZZ_BUG\[xnb_tx_bad_size_enqueued\]'

# 4. fuzz_qvhci_proto: remove MIN_U clamp on IN transfer copy -> ASan heap overflow
mutant qvhci-in-overflow fuzz_qvhci_proto \
	fuzz/fuzz_qvhci_proto.c \
	'take = MIN_U(x->frlengths[n], rs.actual - off);' \
	'take = rs.actual;' \
	'ERROR: AddressSanitizer: heap-buffer-overflow'

# 5. fuzz_sio_qubes_audio: corrupt reported sample rate in real sio_qubes.c
mutant audio-rate fuzz_sio_qubes_audio \
	common/audio-sndio/libsndio/sio_qubes.c \
	'par->rate = QA_RATE;' \
	'par->rate = QA_RATE + 1;' \
	'FUZZ_BUG\[audio_getpar_corrupt\]'

# 6. fuzz_qrexec_errno_gnttab: corrupt ENAMETOOLONG mapping
mutant errno-nametoolong fuzz_qrexec_errno_gnttab \
	fuzz/fuzz_qrexec_errno_gnttab.c \
	'case OBSD_ENAMETOOLONG: return 36;' \
	'case OBSD_ENAMETOOLONG: return 37;' \
	'FUZZ_BUG\[errno_clean_roundtrip_broken\]'

# 7. fuzz_fstrim_obsd: disable read-write mount refusal in real qubes-fstrim.c
mutant fstrim-rw-mount fuzz_fstrim_obsd \
	openbsd/agent/qubes-vm-agent/src/fstrim/qubes-fstrim.c \
	'if (strcmp(mt[i].f_mntfromname, path) == 0 && !(mt[i].f_flags & MNT_RDONLY))' \
	'if (0 && strcmp(mt[i].f_mntfromname, path) == 0 && !(mt[i].f_flags & MNT_RDONLY))' \
	'FUZZ_BUG\[fstrim_rw_mount_trimmed\]'

# 8. fuzz_gui_helpers: drop monitor X offset in bounding-box width calculation
mutant gui-monlayout-bbox fuzz_gui_helpers \
	fuzz/fuzz_gui_helpers.c \
	'if (m[i].x + m[i].w > sw) sw = m[i].x + m[i].w;' \
	'if (m[i].x + m[i].w > sw) sw = m[i].w;' \
	'FUZZ_BUG\[monlayout_bbox_wrong\]'

# 9. fuzz_network_tray_control: break WPA_COMPLETED handling in real network-freebsd.h
mutant nettray-auth-done fuzz_network_tray_control \
	freebsd-src-snapshot/build/gui/network-freebsd.h \
	'if (state == WPA_COMPLETED) return AUTH_DONE;' \
	'if (state == WPA_COMPLETED) return AUTH_WAIT;' \
	'FUZZ_BUG\[netfbsd_auth_step_missed_done\]'

# 10. fuzz_net_arp_wifi_meminfo: drop passphrase wipe in real qubes-wifi-key.c
mutant wifikey-skip-wipe fuzz_net_arp_wifi_meminfo \
	openbsd/agent/qubes-vm-agent/src/wifi/qubes-wifi-key.c \
	'static void wipe(void) { explicit_bzero(name, sizeof(name)); explicit_bzero(pass, sizeof(pass)); }' \
	'static void wipe(void) { explicit_bzero(name, sizeof(name)); }' \
	'FUZZ_BUG\[wifikey_pass_not_wiped\]'

# 11. ubsan-save: signed integer overflow caught ONLY by UBSan; proves UBSan
# stops save a replayable reproducer artifact via libFuzzer death callback.
mutant ubsan-save fuzz_vmexec \
	freebsd-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c \
	'out = o = malloc((size_t)(e - s) + 1);' \
	'out = o = malloc((size_t)(e - s) + 1); if (e > s && s[0] == 0x55) { volatile int planted = 0x7fffffff; planted += 1; (void)planted; }' \
	'runtime error: signed integer overflow'

exit "$missed"
