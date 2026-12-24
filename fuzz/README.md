# BSD Guest Fuzzing and Sanitizer Suite

Coverage-guided C fuzz drivers (libFuzzer + AddressSanitizer + UndefinedBehaviorSanitizer,
plus ThreadSanitizer for concurrent state machines) and structure-aware Python/shell
differential fuzzers for the BSD guest agents, drivers, firewall scripts, and boot helpers.

## Targets

| Target | Mode | Code Under Test | Primary Invariants |
|---|---|---|---|
| `fuzz_vmexec` | ASan+UBSan | `freebsd-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c` | Independent grammar model parity for `+`, `--`, `-HH`, NUL refusal, empty command refusal |
| `fuzz_usbpolicy_import` | ASan+UBSan | `usbpolicy.h` plus FreeBSD/OpenBSD `qvhci-import.c` wire and descriptor checks | Symlink/dir/permission/line-length checks, descriptor bounds, truncation fail-closed, `adapt_device_desc`, `rq->len` bounds |
| `fuzz_xnb_ring_obsd` | ASan+UBSan, TSan | Extracted OpenBSD `if_xnb.c` TX/RX ring and `xnb_csum` (`0016` + `0018`) | `mbuf` alloc/free balance, `xnb_csum` within `off + hlen + plen`, zero ring writes after `sc_fatal`, private vs shared `r_rsp_prod` |
| `fuzz_qvhci_proto` | ASan+UBSan, TSan | Extracted FreeBSD/OPNsense and OpenBSD `qvhci.c` transfer state machines | `id != 0` on wrap, `sent` restoration on `EMSGSIZE`/`EFAULT`, concurrent `write`/timeout/unplug safety |
| `fuzz_sio_qubes_audio` | ASan+UBSan | `common/audio-sndio/libsndio/sio_qubes.c` with host mocks | Handshake error propagation, control commands, frame alignment, `avail == -1`, `qa_drop_rec` iteration bound, empty xid, ring geometry |
| `fuzz_qrexec_errno_gnttab` | ASan+UBSan | OpenBSD `errno_to_linux`/`errno_from_linux`, `osdep_gnttab_*`/`osdep_gntshr_*`, FreeBSD `libxenvchan_close` | `EAGAIN`/`EDEADLK` round-trip, negative errno rejection, `domid >= 0x7FF0` rejection, `count == 0`, 32-bit `count * 4096` overflow, shift UB |
| `fuzz_fstrim_obsd` | ASan+UBSan, OpenBSD `CFGUJ` | `openbsd/agent/qubes-vm-agent/src/fstrim/qubes-fstrim.c` with mocked `disklabel`, `pread`, `SCIOCCOMMAND`, `getmntinfo` | Partition boundary clamping, 4Kn sector round-down vs live fragments, `cg_freeoff`/`cg_ndblk`/`fs_cgsize` bounds, `secsize == 0`, `getmntinfo() <= 0`, invalid 4th arg, read-write mount refusal |
| `fuzz_gui_helpers` | ASan+UBSan | Extracted `qubes-img-rgba.c`, `qubes-set-monitor-layout.c`, `qubes-icon-sender.c`, and `vmside.c` patches (`0001`..`0006`) | XPM `ncolors` and scaling bounds, monitor bounding-box overflow and `nouts == 0`, `_NET_WM_ICON` wrap/truncation, `icon_mask` dims, `bsd-input-compat.h` ABI, clipboard refusal and docked click bounds |
| `fuzz_network_tray_control` | ASan+UBSan, OpenBSD `CFGUJ` | `qubes-network-control.c`, `qubes-network-tray.c`, `network-control.h`, real `network-freebsd.h` and `qubes-network-prompt.c` | Virtual interface blocklist, hostile SSIDs and control chars, FreeBSD `parse_nodes`/`wpa_line`/`auth_step`, IPC `struct result` NUL termination, keystroke prompt bounds and secret zeroing |
| `fuzz_net_arp_wifi_meminfo` | ASan+UBSan, OpenBSD `CFGUJ` | Real `qubes-gw-arp.c`, `xnb-proxyarp.c`, `qubes-wifi-key.c`, `meminfo-writer.c`, and `gui-fatal-stderr.c` | `sdl_alen` bounds, `AF_ROUTE` buffer/index bounds, stdin framing (NUL/`\r`) and secret zeroing, `strtol`/`useconds_t` narrowing, negative `used`, `saved_errno` preservation |
| `fuzz_firewall_pf.py` | Python 3 | All three copies of `firewall.py`, `qubes-firewall-pf`, and `qubesdb.py` | Malformed records, UTF-8 safety, PF metacharacter/injection checks, CIDR/port/ICMP bounds, `resolv.conf` whitespace, fail-closed, cross-OS parity |
| `fuzz_shell_parsers.py` | Python 3 + `sh` | `quiet-login.sh`, `qubes-desktop-run`, `qubes-{fbsd,opn}-kernel`, `qubes-uplink`, `qubes-netvm-setup*`, `qubes-rw-setup`, `fortune-guard.sh`, `qubes-update-run`, `qubes.ConnectTCP`, `qubes.USBDetach`, `qubes.SetDateTime`, `qubes.PostInstall`, `qubes-home-fill`, `qubes-supervise` | Command/PF injection, symlink/home overwrite safety, failed/short `dd` refusal, rollback on rejected package, unclosed block recovery, arithmetic safety, fail-closed guarantees |

## Build Flags

1. `gmake -C fuzz asan`: builds all ten C drivers with
   `-fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all -g -O1 -fno-omit-frame-pointer -Wall -Wextra -Werror`.
2. `gmake -C fuzz tsan`: builds `fuzz_xnb_ring_obsd` and `fuzz_qvhci_proto` with
   `-fsanitize=thread -g -O1 -fno-omit-frame-pointer -Wall -Wextra -Werror -DFUZZ_TSAN`
   and `-fsanitize-coverage=trace-pc-guard`, linked against `fuzz/common/tsan_runner.c`.
3. `fuzz/replay-openbsd.sh [CORPUS_ROOT] [BUILD_DIR]`: builds the eight portable OpenBSD C
   drivers natively with `cc -std=gnu17 -Wall -Wextra -Werror -fstack-protector-strong` against
   `fuzz/common/replay_main.c` and replays seeds and corpora under `MALLOC_OPTIONS=CFGUJ`.
4. `gmake -C fuzz smoke`: builds both variants and runs a 3-second smoke check per target.
5. `gmake -C fuzz clean`: removes `fuzz/build/`.

## Running Campaigns

1. Timed C campaign (preserves saved crash and timeout artifacts):
   ```sh
   fuzz/run.sh fuzz/build/asan/fuzz_vmexec 60 /tmp/fuzz-out
   fuzz/run.sh fuzz/build/tsan/fuzz_xnb_ring_obsd 60 /tmp/fuzz-out
   ```
2. Replay a saved artifact:
   ```sh
   fuzz/build/asan/fuzz_vmexec /tmp/fuzz-out/fuzz_vmexec.artifacts/crash-...
   fuzz/build/tsan/fuzz_xnb_ring_obsd /tmp/fuzz-out/fuzz_xnb_ring_obsd.artifacts/crash-...
   ```
3. Python and shell differential fuzzers (no C compiler needed):
   ```sh
   python3 -B fuzz/fuzz_firewall_pf.py --secs 30 --seed 1 --out /tmp/fuzz-py
   python3 -B fuzz/fuzz_shell_parsers.py --secs 30 --seed 1 --out /tmp/fuzz-sh
   ```

## Validation Gates

1. Static link and target sanity check (runs locally with Python 3 only):
   ```sh
   python3 -B -m unittest fuzz/test_fuzz_link.py -v
   ```
2. Planted-bug self-test (copies sources into a scratch directory, proves a clean control
   baseline for all ten C drivers, plants one known bug per C driver plus a UBSan-only
   `ubsan-save` signed-overflow mutant — 11 mutants total — verifies each stops within 60
   seconds, saves a reproducer artifact, and replays that artifact to failure):
   ```sh
   fuzz/check-harness.sh /tmp/fuzz-scratch 60
   ```
