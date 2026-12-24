# Post-Phase-4 Clean Fuzzing Campaigns and OpenBSD Evolved-Corpus Replay

Date: 2026-12-24 (UTC campaign window `2026-12-24T10:16:09Z` to `2026-12-24T10:36:11Z`)

1. **Outcome:** All 14 timed 600-second clean campaigns (10 AddressSanitizer (ASan) plus UndefinedBehaviorSanitizer (UBSan) C targets, 2 ThreadSanitizer (TSan) concurrent C targets, and 2 Python/shell differential fuzzers) finished with zero crashes, zero sanitizer findings, zero data races, zero timeout artifacts, and zero differential findings. All 8 portable OpenBSD C drivers compiled cleanly with `-Werror` and replayed the minimized evolved corpora natively on OpenBSD 8.0 under `MALLOC_OPTIONS=CFGUJ` (`8/8 PASS`).

## 1. Campaign Metadata and Build Configuration

1. **Baseline commit:** `7d617528dd7432d43cfc1663980a1c998db40222` on branch `t3/bsd-review-fuzz-20261223` (clean working tree; minimal source archive Secure Hash Algorithm 256-bit (SHA-256) `ca094065975c58c0186734d99c94e454bdbfd309e79e01cb95b3dee852a6f58c`, 150,336 bytes).
2. **Build and execution hosts:**
   2a. FreeBSD 15.1 build host (`FreeBSD 15.1-RELEASE GENERIC amd64`, 8 central processing units (CPUs), 8,548,802,560 bytes RAM, `FreeBSD clang version 19.1.7`, GNU Make `gmake`) ran both 6-worker parallel batches of 600-second C campaigns and `-merge=1` corpus minimization.
   2b. OpenBSD 8.0 build host (`OpenBSD 8.0 GENERIC.MP#3 amd64`, `OpenBSD clang version 22.1.6`) compiled and ran the native `MALLOC_OPTIONS=CFGUJ` evolved-corpus replay.
   2c. Linux development host ran both 600-second Python 3 differential fuzzers (`PYTHONDONTWRITEBYTECODE=1 python3 -B`).
3. **Full-invariant compilation (no clean-path skips):**
   3a. FreeBSD 15.1 ASan plus UBSan and TSan builds used `EXTRA_CFLAGS=""` so `FUZZ_CHECK_CLEAN_PATH` remained undefined across all 12 targets (`gmake -C fuzz -j6 EXTRA_CFLAGS="" asan tsan`). All 12 targets compiled with zero warnings under `-std=gnu17 -Wall -Wextra -Werror`.
   3b. OpenBSD 8.0 replay passed `REPLAY_EXTRA_CFLAGS="-DFUZZ_FULL_INVARIANTS=1" REPLAY_CLEAN=1` to `fuzz/replay-openbsd.sh`, overriding its `${REPLAY_EXTRA_CFLAGS:--DFUZZ_CHECK_CLEAN_PATH}` default so `FUZZ_CHECK_CLEAN_PATH` remained genuinely undefined during compilation and execution.
4. **Campaign runner parameters:** `fuzz/run.sh BINARY 600 OUTDIR 1 1` (600-second wall-clock budget, pseudo-random number generator (PRNG) seed `1`, max failures `1`). Every C target exited `0` with `failures=0` and zero files in its `.artifacts` directory.
5. **Schedule:** Batch 1 (6 ASan plus UBSan targets) ran `2026-12-24T10:16:09Z` to `2026-12-24T10:26:10Z` (`rc=0`); Batch 2 (4 remaining ASan plus UBSan targets and 2 TSan targets) ran `2026-12-24T10:26:10Z` to `2026-12-24T10:36:11Z` (`rc=0`). No fuzz processes remained afterward.
6. **Sanitizer log scan:** Searching all 12 C logs for `ERROR: AddressSanitizer`, `ERROR: ThreadSanitizer`, `runtime error:`, `SUMMARY:`, `ABORTING`, `WARNING: ThreadSanitizer`, and `data race` returned `CLEAN`.

## 2. ASan + UBSan `libFuzzer` 600-Second Campaigns (FreeBSD 15.1)

1. The `DONE` coverage (`cov`), feature count (`ft`), execution rate (`exec/s`), `libFuzzer` in-memory corpus report (`libFuzzer corp`), and resident set size (`rss`) come verbatim from each target's final `DONE` log line. Disk corpus files and bytes measure the files saved in `<target>.corpus/` on exit.
2. Total across all 10 targets: **376,793,002 runs**, **2,447 disk corpus files** (**137,205 bytes**), **0 failures**, and **0 artifacts**.

| Target | Batch | Elapsed (s) | Total Runs | `exec/s` | `cov` | `ft` | `libFuzzer corp` | Disk Corpus (files / bytes) | Peak `rss` | Failures / Artifacts |
|---|---|---:|---:|---:|---:|---:|---|---|---:|---|
| `fuzz_vmexec` | 1 | 601 | 25,493,171 | 42,417 | 150 | 820 | `225/7063b` | 214 / 6,973 | 655Mb | 0 / 0 |
| `fuzz_usbpolicy_import` | 1 | 601 | 4,784,791 | 7,961 | 266 | 657 | `282/20Kb` | 280 / 21,201 | 149Mb | 0 / 0 |
| `fuzz_xnb_ring_obsd` | 1 | 601 | 13,501,398 | 22,464 | 214 | 900 | `278/11106b` | 266 / 11,041 | 553Mb | 0 / 0 |
| `fuzz_qvhci_proto` | 1 | 601 | 5,573,806 | 9,274 | 222 | 693 | `194/5632b` | 193 / 5,631 | 1050Mb | 0 / 0 |
| `fuzz_sio_qubes_audio` | 1 | 601 | 11,104,536 | 18,476 | 302 | 1,098 | `310/6038b` | 308 / 6,024 | 511Mb | 0 / 0 |
| `fuzz_qrexec_errno_gnttab` | 1 | 601 | 157,279,945 | 261,697 | 121 | 185 | `68/1006b` | 67 / 1,005 | 550Mb | 0 / 0 |
| `fuzz_fstrim_obsd` | 2 | 601 | 21,548,696 | 35,854 | 139 | 259 | `92/1310b` | 91 / 1,309 | 404Mb | 0 / 0 |
| `fuzz_gui_helpers` | 2 | 601 | 34,834,152 | 57,960 | 334 | 866 | `288/11051b` | 286 / 11,049 | 544Mb | 0 / 0 |
| `fuzz_network_tray_control` | 2 | 601 | 38,860,582 | 64,659 | 353 | 1,262 | `617/68Kb` | 616 / 69,697 | 840Mb | 0 / 0 |
| `fuzz_net_arp_wifi_meminfo` | 2 | 601 | 63,811,925 | 106,176 | 234 | 395 | `128/3277b` | 126 / 3,275 | 548Mb | 0 / 0 |

## 3. TSan 600-Second Concurrent Campaigns (FreeBSD 15.1)

1. Both concurrent targets ran in Batch 2 using the standalone `trace-pc-guard` runner (`fuzz/common/tsan_runner.c`) with `TSAN_OPTIONS="halt_on_error=1:exitcode=66:second_deadlock_stack=1"`.
2. Total across both targets: **323,264 concurrent runs**, **0 data races**, **0 failures**, and **0 artifacts**.

| Target | Batch | Elapsed (s) | Seed | Initial `cov` | Final `cov` | In-Memory Corpus | Total Runs | Data Races / Failures / Artifacts |
|---|---|---:|---:|---:|---:|---:|---:|---|
| `fuzz_xnb_ring_obsd-tsan` | 2 | 600.0 | 1 | 79 | 202 | 33 | 167,296 | 0 / 0 / 0 |
| `fuzz_qvhci_proto-tsan` | 2 | 600.0 | 1 | 88 | 164 | 28 | 155,968 | 0 / 0 / 0 |

## 4. Python and Shell 600-Second Differential Fuzzers (Linux Development Host)

1. Both differential fuzzers exited `0` with `"findings": {}` in their JavaScript Object Notation (JSON) summaries.
2. Total across both fuzzers: **71,353 iterations**, **0 distinct findings**.

| Target | Elapsed (s) | Seed | Iterations | Distinct Findings | Exit Code |
|---|---:|---:|---:|---:|---:|
| `fuzz_firewall_pf.py` | 600.0 | 1 | 69,300 | 0 | 0 |
| `fuzz_shell_parsers.py` | 600.07 | 1 | 2,053 | 0 | 0 |

## 5. OpenBSD 8.0 Native `MALLOC_OPTIONS=CFGUJ` Evolved-Corpus Replay

1. Evolved disk corpora for the 8 portable OpenBSD drivers were minimized on FreeBSD 15.1 using `libFuzzer -merge=1`, producing **1,682 files** (**102,241 bytes** raw; `min-corpora.tar.xz` 74,656 bytes, SHA-256 `f676e539d0f53455eb0d6be9a811f6fbdcd6fb548f68642a155f87af80e1ad89`).
2. Both archives were transferred to OpenBSD 8.0 as gzip-compressed tarballs with matching SHA-256 checksums (`src.tar.gz`: 200,998 bytes, `094fb872bd2f67eb95e848324b44fda53e1082a6ce4b2c37da765de42f9f8d0a`; `min-corpora.tar.gz`: 95,572 bytes, `f6e201fbbbd81c2b1247b4cbb1463e395bb82a83e7bc1fff695e948424fc693c`) because base OpenBSD 8.0 ships `gzip` without `xz`.
3. Every target compiled with `-std=gnu17 -Wall -Wextra -Werror -fstack-protector-strong -O1 -g -DFUZZ_FULL_INVARIANTS=1` and replayed every minimized corpus input plus built-in seeds and deterministic PRNG smoke inputs (`fuzz/common/replay_main.c`) under `MALLOC_OPTIONS=CFGUJ` (canary, free-junk, guard pages, uninitialized-junk, and junk-fill checks).
4. Exact summary line: `OPENBSD-REPLAY-SUMMARY: 8/8 PASS (MALLOC_OPTIONS=CFGUJ, -Werror)`. Total replayed: **3,742 inputs**, **609,201 bytes**.

| Target | Minimized Corpus (files / bytes) | Total Replayed Inputs (incl. built-in seeds) | Total Replayed Bytes | Result |
|---|---:|---:|---:|---|
| `fuzz_fstrim_obsd` | 80 / 1,180 | 337 | 64,518 | PASS |
| `fuzz_net_arp_wifi_meminfo` | 123 / 3,231 | 380 | 66,569 | PASS |
| `fuzz_usbpolicy_import` | 251 / 18,201 | 508 | 81,539 | PASS |
| `fuzz_xnb_ring_obsd` | 194 / 9,074 | 453 | 72,572 | PASS |
| `fuzz_qvhci_proto` | 168 / 4,979 | 427 | 68,413 | PASS |
| `fuzz_sio_qubes_audio` | 271 / 5,242 | 528 | 68,580 | PASS |
| `fuzz_qrexec_errno_gnttab` | 61 / 932 | 318 | 64,270 | PASS |
| `fuzz_network_tray_control` | 534 / 59,402 | 791 | 122,740 | PASS |

## 6. Harness Self-Test Cross-Reference and Cleanup

1. Prior to these 600-second campaigns, the same baseline commit (`7d617528dd7432d43cfc1663980a1c998db40222`) passed static harness validation (`fuzz/test_fuzz_link.py`, `6/6 OK`) and planted-bug mutation testing (`fuzz/check-harness.sh`, `11/11` planted mutants caught across all 10 C drivers plus the UBSan-only `ubsan-save` mutant).
2. Temporary build, corpus, and staging directories were removed from all three hosts after completion (FreeBSD `/build` returned to 41G used / 12G available, 77%; OpenBSD `/` and `/tmp` returned to 2.0G used / 2.9G available, 41%).
