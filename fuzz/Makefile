# SPDX-License-Identifier: BSD-3-Clause
# Coverage-guided fuzzing and sanitizer test suite for the BSD guest repository.
#
#   gmake -C fuzz asan    libFuzzer + ASan + UBSan (-fno-sanitize-recover=all)
#   gmake -C fuzz tsan    ThreadSanitizer + standalone runner for concurrent drivers
#   gmake -C fuzz smoke   build asan and tsan and run a brief 3 s smoke pass
#   gmake -C fuzz clean   remove build artifacts
CC ?= cc
ROOT := ..
B := build
WARN := -std=gnu17 -Wall -Wextra -Werror
EXTRA_CFLAGS ?=

ASAN_FLAGS := -fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all \
	-g -O1 -fno-omit-frame-pointer $(WARN) $(EXTRA_CFLAGS)
TSAN_FLAGS := -fsanitize=thread -g -O1 -fno-omit-frame-pointer \
	$(WARN) -DFUZZ_TSAN $(EXTRA_CFLAGS)
TSAN_COV := -fsanitize-coverage=trace-pc-guard

TARGETS := fuzz_vmexec fuzz_usbpolicy_import fuzz_xnb_ring_obsd \
	fuzz_qvhci_proto fuzz_sio_qubes_audio fuzz_qrexec_errno_gnttab
TSAN_TARGETS := fuzz_xnb_ring_obsd fuzz_qvhci_proto

# Target 1: qubes-vmexec argument decoder
H_fuzz_vmexec := fuzz_vmexec.c
U_fuzz_vmexec :=
I_fuzz_vmexec := -Icommon -I$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src
C_fuzz_vmexec :=

# Target 2: usbpolicy.h and FreeBSD/OpenBSD qvhci-import USB/IP & descriptor checks
H_fuzz_usbpolicy_import := fuzz_usbpolicy_import.c
U_fuzz_usbpolicy_import :=
I_fuzz_usbpolicy_import := -Icommon -I$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb
C_fuzz_usbpolicy_import :=

# Target 3: OpenBSD xnb netback TX/RX rings and xnb_csum (ASan + TSan)
H_fuzz_xnb_ring_obsd := fuzz_xnb_ring_obsd.c
U_fuzz_xnb_ring_obsd :=
I_fuzz_xnb_ring_obsd := -Icommon
C_fuzz_xnb_ring_obsd := -pthread

# Target 4: FreeBSD/OPNsense and OpenBSD qvhci transfer state machine (ASan + TSan)
H_fuzz_qvhci_proto := fuzz_qvhci_proto.c
U_fuzz_qvhci_proto :=
I_fuzz_qvhci_proto := -Icommon -I$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb
C_fuzz_qvhci_proto := -pthread

# Target 5: sio_qubes.c sndio audio driver with host mocks
H_fuzz_sio_qubes_audio := fuzz_sio_qubes_audio.c
U_fuzz_sio_qubes_audio :=
I_fuzz_sio_qubes_audio := -Icommon -Imocks/audio -I$(ROOT)/common/audio-sndio/libsndio
C_fuzz_sio_qubes_audio := -DUSE_QUBES

# Target 6: OpenBSD qrexec errno maps, OpenBSD gnttab/gntshr, FreeBSD xenvchan close
H_fuzz_qrexec_errno_gnttab := fuzz_qrexec_errno_gnttab.c
U_fuzz_qrexec_errno_gnttab :=
I_fuzz_qrexec_errno_gnttab := -Icommon
C_fuzz_qrexec_errno_gnttab :=

DEPS := common/fuzz_util.h \
	$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c \
	$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/usbpolicy.h \
	$(ROOT)/freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/qvhci.h \
	$(ROOT)/common/audio-sndio/libsndio/sio_qubes.c \
	$(wildcard mocks/audio/*.h)

.PHONY: all asan tsan smoke clean
all: asan tsan

asan: $(addprefix $(B)/asan/,$(TARGETS))
tsan: $(addprefix $(B)/tsan/,$(TSAN_TARGETS))

.SECONDEXPANSION:
$(B)/asan/%: $$(H_%) $$(U_%) $(DEPS)
	@mkdir -p $(dir $@)
	$(CC) $(ASAN_FLAGS) $(I_$*) $(C_$*) -o $@ $(H_$*) $(U_$*)

$(B)/tsan/%: $$(H_%) $$(U_%) common/tsan_runner.c $(DEPS)
	@mkdir -p $(dir $@)
	$(CC) $(TSAN_FLAGS) $(TSAN_COV) $(I_$*) $(C_$*) -c $(H_$*) -o $@.driver.o
	$(CC) $(TSAN_FLAGS) -Icommon -c common/tsan_runner.c -o $@.runner.o
	$(CC) $(TSAN_FLAGS) $(C_$*) -o $@ $@.driver.o $@.runner.o $(U_$*)

smoke: asan tsan
	@mkdir -p $(B)/smoke
	for t in $(TARGETS); do \
		ASAN_OPTIONS=detect_leaks=0:symbolize=1 \
		UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=1 \
		$(B)/asan/$$t -max_total_time=3 -seed=1 -artifact_prefix=$(B)/smoke/$$t- || exit 1; \
	done
	for t in $(TSAN_TARGETS); do \
		TSAN_OPTIONS=halt_on_error=1:exitcode=66:second_deadlock_stack=1 \
		$(B)/tsan/$$t -max_total_time=3 -seed=1 -artifact_prefix=$(B)/smoke/$$t-tsan- || exit 1; \
	done

clean:
	rm -rf $(B)
