#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Native OpenBSD compilation and MALLOC_OPTIONS=CFGUJ corpus replay for all
# portable OpenBSD C fuzz drivers.
#
#   fuzz/replay-openbsd.sh [CORPUS_ROOT] [BUILD_DIR]
#
# Run from the repository root on OpenBSD. Compiles each driver with
# -std=gnu17 -Wall -Wextra -Werror -fstack-protector-strong against
# fuzz/common/replay_main.c and runs it under MALLOC_OPTIONS=CFGUJ on built-in
# seeds plus any corpus files under CORPUS_ROOT/<target>.corpus (or
# CORPUS_ROOT/<target>).
set -u

corpus_root=${1:-}
build_dir=${2:-fuzz/build/openbsd-replay}
cc_bin=${CC:-cc}
extra_cflags=${REPLAY_EXTRA_CFLAGS:--DFUZZ_CHECK_CLEAN_PATH}
clean_after=${REPLAY_CLEAN:-0}

BASE_FLAGS="-std=gnu17 -Wall -Wextra -Werror -fstack-protector-strong -O1 -g $extra_cflags"

mkdir -p "$build_dir"
failed=0

run_target() {
	name=$1
	shift
	flags="$*"
	bin="$build_dir/$name"

	echo "BUILD $name"
	# shellcheck disable=SC2086
	if ! "$cc_bin" $BASE_FLAGS $flags \
	    -o "$bin" "fuzz/${name}.c" fuzz/common/replay_main.c; then
		echo "FAIL-BUILD $name" >&2
		failed=1
		return 1
	fi

	set --
	if [ -d "fuzz/seeds/$name" ]; then
		set -- "$@" "fuzz/seeds/$name"
	fi
	if [ -n "$corpus_root" ]; then
		if [ -d "$corpus_root/${name}.corpus" ]; then
			set -- "$@" "$corpus_root/${name}.corpus"
		fi
		if [ -d "$corpus_root/$name" ]; then
			set -- "$@" "$corpus_root/$name"
		fi
	fi

	if ! MALLOC_OPTIONS=CFGUJ "$bin" "$@"; then
		echo "FAIL-REPLAY $name (MALLOC_OPTIONS=CFGUJ)" >&2
		failed=1
		return 1
	fi
	return 0
}

run_target fuzz_fstrim_obsd \
	-Ifuzz/common -Ifuzz/mocks/fstrim \
	-Iopenbsd/agent/qubes-vm-agent/src/fstrim

run_target fuzz_net_arp_wifi_meminfo \
	-Ifuzz/common -Ifuzz/mocks/netarp \
	-Iopenbsd/agent/qubes-vm-agent/src/net \
	-Iopenbsd/agent/qubes-vm-agent/src/wifi \
	-Ifreebsd-src-snapshot/guest/meminfo \
	-Iopenbsd/user-qrexec

run_target fuzz_usbpolicy_import \
	-Ifuzz/common -Ifreebsd-src-snapshot/pkg/qubes-vm-agent/src/usb

run_target fuzz_xnb_ring_obsd \
	-Ifuzz/common -pthread

run_target fuzz_qvhci_proto \
	-Ifuzz/common -Ifreebsd-src-snapshot/pkg/qubes-vm-agent/src/usb -pthread

run_target fuzz_sio_qubes_audio \
	-Ifuzz/common -Ifuzz/mocks/audio -Icommon/audio-sndio/libsndio -DUSE_QUBES

run_target fuzz_qrexec_errno_gnttab \
	-Ifuzz/common

run_target fuzz_network_tray_control \
	-Ifuzz/common -Ifuzz/mocks/gui -Ifuzz/mocks/nettray \
	-Ifreebsd-src-snapshot/build/gui

if [ "$clean_after" = 1 ]; then
	rm -rf "$build_dir"
fi

if [ "$failed" -eq 0 ]; then
	echo "OPENBSD-REPLAY-SUMMARY: 8/8 PASS (MALLOC_OPTIONS=CFGUJ, -Werror)"
else
	echo "OPENBSD-REPLAY-SUMMARY: FAILURES DETECTED" >&2
fi
exit "$failed"
