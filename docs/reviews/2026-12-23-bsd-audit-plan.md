# BSD Guest Code Review, Coverage-Guided Fuzzing, and HVM/PVH Hardening Plan (2026-12-23)

## 1. Baseline and Scope

1. **Canonical commit:** `122ec2c` (`main` branch, published 2026-12-22), covering OpenBSD 8.0 Drop 3 (`8.0.3-1`), FreeBSD 15.1 Release 2 (`15.1.1-1`), and OPNsense 26.7.11 (agent `0.1.3.20` and kernel `26.7.11_4`).
2. **Repository size:** 530 tracked files and 51,405 lines across `openbsd/`, `freebsd-src-snapshot/`, `opnsense-src-snapshot/`, `common/`, documentation, and tooling.
3. **Boot modes covered:** Hardware Virtual Machine (HVM) and Paravirtualized Hardware (PVH) across all three operating systems.
   3a. Because Xen and Qubes OS Peripheral Component Interconnect (PCI) passthrough restricts physical network-card qubes (`sys-net`) to HVM, physical network-card `sys-net` testing stays HVM-only.
   3b. Virtualized network qube (`NetVM`), firewall (`sys-firewall`), application qube (`AppVM`), and template qube (`TemplateVM`) roles are reviewed and tested in both HVM and PVH.
4. **Methodology:** modeled directly on the Unikraft Milestone 4 review and hardening approach:
   4a. Independent cross-model code reviews to avoid single-model blind spots (prior code was largely written by Claude Opus).
   4b. Coverage-guided fuzzing under AddressSanitizer (ASan), UndefinedBehaviorSanitizer (UBSan), and ThreadSanitizer (TSan) for concurrent code, plus native OpenBSD heap hardening replay.
   4c. Planted-bug self-testing (`check-harness.sh`) and compiler-free static link verification (`test_fuzz_link.py`).
   4d. Consolidated cross-model triage, test-driven fixes (Red-Green-Refactor), cross-model re-review to zero blocker and zero major findings, and live HVM plus PVH hostile-input verification on the hardware test machine.

## 2. Verified Build and Fuzzing Hosts

1. **FreeBSD 15.1 build host:** `clang 19.1.7`, `llvm-symbolizer`, GNU Make (`gmake`), and Python 3. Verified at runtime with `cc -fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all` (automatic crash artifact saving, including UBSan stops), `cc -fsanitize=thread`, and `cc -fsanitize-coverage=trace-pc-guard`, with Xen, Graphical User Interface (GUI), kernel, and audio headers present.
2. **OpenBSD 8.0 build host:** `clang 22.1.6` and Perl, without compiler sanitizers. Used for native OpenBSD compilation (`-Wall -Wextra -Werror -fstack-protector-strong`), `MALLOC_OPTIONS=CFGUJ` corpus replay, and native Korn shell (`ksh`) fuzzing.
3. **Control workstation:** Python 3.14 only (no C compiler). Used for static checks, shell and Python differential fuzzing, and orchestration.
4. **Hardware test machine:** reserved for Phase 5 after Phase 4 fixes pass re-review and only when no other bench job holds the machine.

## 3. Phase 1: Four-Wave Independent Multi-Model Code Review

1. **Reviewers per wave:** three independent passes run in parallel starting fresh from commit `122ec2c`, with zero edits to the source tree:
   1a. **Astra (`gpt-6.3-astra`, high reasoning):** engineering correctness, memory and bounds safety, integer arithmetic, locking and concurrency, error handling, resource lifecycle, HVM versus PVH invariants, and cross-operating-system parity.
   1b. **Neon high (`gemini-4-neon`, high reasoning):** independent trust-boundary, security, concurrency, memory safety, and correctness audit.
   1c. **Fable (`claude-fable-5-2`, high effort):** independent adversarial, trust-boundary, concurrency, memory safety, and correctness audit.
2. **Report format:** every statement marked `OBSERVED` (read at file and line, or executed) or `CLAIMED` (inferred). Each report includes a severity table (`blocker`, `high`, `medium`, `low`, `info`), unique finding identifier (`A-W1-1`, `N-W1-1`, `F-W1-1`, and so on), exact file paths and line numbers, affected operating system or systems, affected boot mode (`HVM`, `PVH`, or `Both`), concrete triggering input or sequence, recommended fix, Red-test-first specification, and discovered fuzzing invariants.
3. **Wave 1 — Kernel Patches, Xen Transport, HVM/PVH Boot, and Core Agent Bridges (~13,500 lines):**
   3a. OpenBSD kernel patches and Universal Serial Bus (USB) host controller driver: `openbsd/kernel-patches/0001..0040`, `openbsd/kernel-patches/SERIES`, `openbsd/kernel/qvhci/qvhci.c`, `openbsd/kernel/qvhci/qvhcivar.h`, and `openbsd/kernel/build-kern.sh`.
   3b. FreeBSD 15.1 and OPNsense 26.7.11 kernel patches and USB driver: `freebsd-src-snapshot/series/freebsd-src/*`, `opnsense-src-snapshot/pkg/opn-kernel/series/*`, `opnsense-src-snapshot/pkg/opn-kernel/SMP`, `freebsd-src-snapshot/pkg/qubes-vm-agent/src/usb/{qvhci.c,qvhci.h,usbpolicy.h}`, and the OPNsense copy.
   3c. Xen userland libraries, virtual channel (`vchan`), remote execution (`qrexec`), configuration database (`qubesdb`), and user remote execution patches: `common/qrexec-bsd/*`, `openbsd/agent-build/*`, `openbsd/user-qrexec/*`, `{freebsd,opnsense}-src-snapshot/pkg/qubes-vm-agent/xenvchan/*`, `{freebsd,opnsense}-src-snapshot/series/qubes-agents/*`, and `{freebsd,opnsense}-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c`.
   3d. HVM and PVH boot, firmware (`OvmfXen`), and kernel mode switches: `freebsd-src-snapshot/pkg/qubes-vm-kernel-xen/*`, `opnsense-src-snapshot/pkg/opn-kernel/*`, and `{freebsd,opnsense}-src-snapshot/ovmfxen/build-ovmfxen.sh`.
4. **Wave 2 — Userspace C Tools, GUI Agent, Xorg Drivers, Wi-Fi/Ethernet Tray, Audio, USB Import, and Memory Info (~13,800 lines):**
   4a. `common/gui-agent-bsd/0001..0006` (`vmside.c`, `dummy_driver.c`, `xf86-input-mfndev/qubes.c`, `bsd-input-compat.h`, `qubes-icon-sender.c`, `qubes-img-rgba.c`, `qubes-set-monitor-layout.c`, `qubes-network-tray.c`, `qubes-network-control.c`, `network-control.h`, and GUI helper scripts).
   4b. `freebsd-src-snapshot/build/gui/` (`network-freebsd.h`, `qubes-network-prompt.c`, `qubes.StartApp`, `qubes-desktop-run`, `qubes-keymap`, `qubes-run-xorg`, `qubes.WaitForSession`, `fortune-guard.sh`, `xorg-qubes.conf.template`, and `pkg/`).
   4c. `common/audio-sndio/` and `freebsd-src-snapshot/guest/audio/` (`sio_qubes.c`, `sndio-qubes-device.patch`, and `qubes_audio`).
   4d. `openbsd/agent/qubes-vm-agent/src/{usb/qvhci-import.c,net/qubes-gw-arp.c,net/xnb-proxyarp.c,wifi/qubes-wifi-key.c,fstrim/qubes-fstrim.c}`, `{freebsd,opnsense}-src-snapshot/pkg/qubes-vm-agent/src/usb/qvhci-import.c`, `{freebsd,opnsense}-src-snapshot/guest/meminfo/meminfo-writer.c`, and `openbsd/user-qrexec/gui-fatal-stderr.c`.
5. **Wave 3 — Networking, Packet Filter (PF) Firewall, Domain Name System (DNS), Wi-Fi/Uplink, and OPNsense PHP/NetVM Hooks (~5,200 lines):**
   5a. All three Python firewall and QubesDB stacks (`firewall.py`, `qubesdb.py`, and `qubes-firewall-pf` across OpenBSD, FreeBSD, and OPNsense, checking drift between copies).
   5b. OPNsense PHP and NetVM hooks (`opnsense-src-snapshot/guest/{qubes.inc,50-qubes-newwanip,30-qubes,50-qubes,qubes-netvm-setup-opnsense,qubes-opnsense-wan}` and `flavor/opnsense/`).
   5c. OpenBSD and FreeBSD NetVM, uplink, Wi-Fi, and privacy daemons (`qubes-setup-network`, `qubes-netvm-setup`, `qubes-xnb-net`, `vif-route-qubes`, `qubes-dns-watch`, `qubes-uplink`, `qubes-wifi-join`, `qubes-wifi-mac`, `qubes-ipv6-privacy`, and `dhclient-exit-hooks.qubes`).
6. **Wave 4 — Remote Procedure Call (RPC) Services, Daemon Supervision, Updates Proxy, Storage/RW, Time, Packaging, and Template/Image Builders (~9,200 lines):**
   6a. All `etc/qubes-rpc/*`, `etc/qubes/rpc-config/*`, `post-install.d/*`, `overlay-0618/*`, and `doas.conf.qubes`.
   6b. `qubes-user-*`, `qubes-supervise`, `qubes-adopt`, `qubes-preadopt`, `qubes-rw-setup`, `qubes-update-*`, `qubes-sync-time`, `qubes-clock-setup`, `qubes-set-timezone`, `quiet-login.sh`, and `rc.d/*`.
   6c. `mkimg-tmplx-*-rel.sh`, `build-pkg*.sh`, `build-agents-from-source.sh`, `legacy-manifest.sh`, and `leak-guard.sh`.

## 4. Phase 2: Coverage-Guided Fuzzing Suite

1. **Ten C `libFuzzer` + ASan + UBSan (`-fno-sanitize-recover=all`) drivers** built and run on the FreeBSD 15.1 build host (with TSan enabled on concurrent ring and state drivers, and native `MALLOC_OPTIONS=CFGUJ` corpus replay on the OpenBSD build host):
   1a. `fuzz_xnb_ring_obsd`: extracted OpenBSD `xnb` netback transmit and receive ring and grant-copy validator (ASan, UBSan, and TSan).
   1b. `fuzz_xenvchan_ring`: `libxenvchan` ring, initialization, and unmap patch paths (ASan, UBSan, and TSan).
   1c. `fuzz_qvhci_import_fbsd` and `fuzz_qvhci_import_obsd`: USB over Internet Protocol (USB/IP) wire frames, USB 3 descriptors, and `usbpolicy.h`.
   1d. `fuzz_qvhci_kernel_proto`: extracted OpenBSD and FreeBSD `qvhci.c` input/output control (`ioctl`), USB Request Block (URB), and descriptor validation (ASan, UBSan, and TSan).
   1e. `fuzz_sio_qubes_audio`: `sio_qubes.c` audio protocol, framing, and ring geometry (ASan, UBSan, and TSan if threaded).
   1f. `fuzz_gui_helpers`: `qubes-img-rgba.c`, `qubes-set-monitor-layout.c`, `qubes-icon-sender.c`, and patched `vmside.c` plus `bsd-input-compat.h`.
   1g. `fuzz_network_tray_control`: `qubes-network-control.c`, `qubes-network-tray.c`, `network-freebsd.h`, and `qubes-network-prompt.c` (untrusted network names, scan lines, and inter-process communication messages).
   1h. `fuzz_net_arp_wifi_trim`: `qubes-gw-arp.c`, `xnb-proxyarp.c`, `qubes-wifi-key.c`, `qubes-fstrim.c`, and `meminfo-writer.c`.
   1i. `fuzz_vmexec`: `qubes-vmexec.c` service argument decoder.
   1j. `fuzz_qfile_qrexec_bsd`: `qfile-unpacker`, `unpack.c`, `pack.c`, and patched `qrexec-agent` command, Unix socket, and user-switching paths.
2. **Two Python and shell structure-aware and differential fuzzers:**
   2a. `fuzz_firewall_pf.py`: all three `firewall.py`, `qubes-firewall-pf`, and `qubesdb.py` copies (PF syntax injection, fail-closed guarantees, and cross-operating-system parity).
   2b. `fuzz_shell_parsers.py`: `quiet-login.sh`, `qubes-desktop-run`, `qubes.GetAppmenus`, `qubes-fbsd-kernel`, `qubes-opn-kernel`, and NetVM, Wide Area Network (WAN), uplink, Wi-Fi, and RPC scripts under mocked commands.
3. **Mandatory validation gates:**
   3a. `fuzz/check-harness.sh`: planted-bug self-test with at least one mutant per major driver plus a UBSan-only `ubsan-save` mutant confirming reproducer artifact saving; every mutant must be caught and replayed within 60 seconds.
   3b. `fuzz/test_fuzz_link.py`: static target and link check runnable without a C compiler.
   3c. Clean campaign target: 10 to 15 minutes per C driver, with execution counts, corpus sizes, and coverage recorded in `docs/reviews/`.

## 5. Phase 3: Triage and AI Error Logging

1. Merge all Wave 1 through Wave 4 review reports and Phase 2 fuzzing artifacts into `docs/reviews/2026-12-23-triage.md`, deduplicating overlapping findings across models and assigning fix priority (`blocker`, `high`, `medium`, `low`, `info`).
2. Append every confirmed AI-introduced mistake (with model, how it was caught, and the fix reference) to `docs/provenance/AI-ERRORS.md` without altering or softening earlier entries.

## 6. Phase 4: Test-Driven Fixes and Cross-Model Re-Review

1. Fix confirmed findings using Red-Green-Refactor: add a failing regression test first, make the smallest code fix, verify the test passes, and run all affected unit, fuzz smoke, and native build checks.
2. Re-review every fix with a different model than the fixer until zero `blocker` and zero `major` findings remain.
3. Keep each Git repository commit separate, preserve provenance hooks, and run `docs/provenance/` scans on every added document.

## 7. Phase 5: Rebuilt Artifacts and Live HVM/PVH Hardware Verification

1. Rebuild affected packages and template images cleanly from the committed sources on the OpenBSD and FreeBSD build hosts (checking free disk space first and cleaning scratch trees afterward).
2. Run live hostile-input and regression checks on the hardware test machine across OpenBSD 8.0, FreeBSD 15.1, and OPNsense 26.7.11 in both HVM and PVH modes (keeping physical network-card `sys-net` HVM-only):
   2a. Trickle, flood, and large-stream `qrexec` callers and concurrent caller responsiveness.
   2b. Hostile `xnb` ring sequences, malformed `qfile` transfers, USB descriptor edge cases, and firewall rule mutations.
   2c. Daemon termination fail-closed recovery and clean shutdown.
   2d. HVM to PVH and PVH to HVM boot, kernel switch, and rollback invariants.
   2e. `sys-net` (HVM) plus `sys-firewall` and `AppVM` (PVH) end-to-end networking checks.
