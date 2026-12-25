# AI errors

An append-only list of mistakes made by AI agents in this project. Nothing is removed or softened
once listed. If an entry turns out to be wrong, a correction is added below it.

Each entry gives: date, model, what was wrong, how it was caught, the effect and the fix. Entries
before 18 December 2026 are taken from the worked examples in this folder, which quote the session
records; the model is named only where those records name it.

## Before 18 December 2026 (from the worked examples)

### 13 December: Wi-Fi MAC script exposed the network name and the qube's secret (OpenBSD)

1. **Model:** Claude Opus 5.5 (Claude Code), networking session.
2. **What was wrong:** the script hashed the network name with the qube's MAC secret using
   `printf`. On OpenBSD that is a separate program, so both briefly showed in the process list
   (`ps`) to any user of the qube.
3. **How it was caught:** the next day, a second session checking the Wi-Fi join script for the
   same kind of leak.
4. **Fix:** 14 December. The name now comes on stdin and is hashed with a shell builtin.
   See [Example 1](example-1-uplink.md).

### 14 December: Wi-Fi join script passed the passphrase as an argument (OpenBSD)

1. **Model:** not established in the worked example. The leak was in the existing join script.
2. **What was wrong:** the script handed the Wi-Fi passphrase to `ifconfig ... wpakey` as a
   command-line argument, readable with `ps`.
3. **How it was caught:** a deliberate check for argument leaks by Claude Opus 5.5, packaging session.
4. **Fix:** a small C helper that reads the name and passphrase from stdin.
   See [Example 2](example-2-wifi-key.md).

### 14 December: release packages carried build-machine paths (OpenBSD)

1. **Model:** not established. The paths come from how earlier builds were made.
2. **What was wrong:** compiled programs in the agent package still contained the build machine's
   source paths, which the compiler embeds for debug information.
3. **How it was caught:** a leak guard written for the release by Claude Opus 5.5 (packaging
   session). The guard found more than the task listed. For the kernel, the AI stopped and asked.
4. **Fix:** see [Example 3](example-3-release-scrub.md).

### 14 December: kernel package rollback kept a kernel that had never booted (OpenBSD, then FreeBSD)

1. **Model:** the OpenBSD package's author is not established in the example. The FreeBSD package
   with the same flaw was written by Claude Opus 5.5 (Claude Code), packaging session.
2. **What was wrong:** after two kernel updates with no restart in between, the "previous" kernel
   kept for rollback was one the qube had never booted.
3. **How it was caught:** on the test bench for OpenBSD. The coordinating session then asked for
   the FreeBSD package to be checked, and it had the same flaw.
4. **Fix:** FreeBSD kernel package 15.1.0.2, with three new test cases. Version 15.1.0.1 never
   shipped. See [the FreeBSD kernel package example](example-freebsd-kernel-package.md).

### 11 to 12 December: OPNsense kernel package stalled client networking (OPNsense)

1. **Model:** Claude Opus 5.5 (Claude Code), packaging session.
2. **What was wrong:** kernel package 26.7_2 switched the network backend's hotplug wait on
   unconditionally. With a network script that never reported back, client qubes' links attached
   but never came up.
3. **How it was caught:** test round 7 on the test laptop.
4. **Fix:** package 26.7_3 switches the wait on only when the installed script reports back.
   See [the OPNsense PVH example](example-opnsense-pvh.md).

### 11 to 12 December: wrong expected result for a test round (OPNsense)

1. **Model:** Claude (coordinating session). The record does not separate its model per reply here.
2. **What was wrong:** round A was expected to pass traffic with the wait off. The newer network
   script deliberately refuses to work without the wait.
3. **How it was caught:** the round failed as designed, and the networking session explained why.
4. **Fix:** none needed in code. The expectation was corrected.

### December (after a security review): disabling the OPNsense network switch on a live qube hung new client links

1. **Model:** written by another session and folded in by Claude Opus 5.5 (packaging session),
   which reported the gap itself.
2. **What was wrong:** `qubes-opn-netvm disable` on a live qube with the wait on restored the old
   script at once, so new client links hung until a restart.
3. **How it was caught:** the packaging session named it in its report after a security review.
4. **Fix:** OPNsense agent 0.1.3.12. Disable is deferred to the boot hook, and three new test
   cases were added. The session's own first test run also had a mistake (it hadn't turned the
   wait back on); it fixed the test, not the code.

## From 18 December 2026

New entries are added as they are found. Each names the model from the commit's `AI-Model`
trailer or the session record, and links the session record in [sessions/](sessions/).

### 19 December: Drop 2.2 and 2.2b shipped a GUI agent built without part of published patch 0001 (OpenBSD)

1. **Model:** not established. The builds came from a development tree on the build machine.
2. **What was wrong:** the shipped `qubes-gui` was compiled from a source tree that lacked the
   clipboard timestamp hunks of patch 0001, so the binary did not match the published patches.
3. **How it was caught:** the first clean Drop 3 build from the published tree, by Claude Opus 5.5
   (build session), compared the builder's source with the patch.
4. **Fix:** Drop 3 builds only from the published patches, applied to pristine source.

### 19 December: copying out of a BSD qube sent dom0 nothing (OpenBSD, FreeBSD)

1. **Model:** not established for the original port; the 13 December clipboard fix (patch 0001)
   covered only the paste-in direction.
2. **What was wrong:** without a virtual input device the agent's X timestamp only moves with the
   events it sees. A copy request (Ctrl+Shift+C) went out with an old time, the owning program
   refused it, and the agent never answered dom0, so dom0 showed the wrong notice.
3. **How it was caught:** the owner's hardware test of Drop 3, with a Linux qube on the same dom0
   as a control. The cause was then shown red/green under a private X server by Claude Opus 5.5.
4. **Fix:** patch 0006 takes a fresh server timestamp for copy requests.

### 19 December: Drop 3 tray faults found on hardware (OpenBSD, FreeBSD)

1. **Model:** Codex (the 17 December tray sessions); the model is not recorded in this tree.
2. **What was wrong:**
   2a. OpenBSD reported a join as successful as soon as the key was stored, so a wrong passphrase
       gave no failure notice. FreeBSD waited at "Authenticating..." with no time limit.
   2b. FreeBSD started an active scan when the Wi-Fi window opened while associated. The Intel
       card leaves the network to scan, so the link dropped shortly after a join while the old
       address stayed and the icon still looked connected (cause inferred from code and timing).
   2c. The FreeBSD passphrase prompt never took keyboard focus, so Connect could do nothing.
   2d. FreeBSD never sent an IPv6 router solicitation, so it had no IPv6 address.
3. **How it was caught:** the owner at the test laptop, 19 December, working through the pending
   hardware checks; readings from inside the test qubes by Claude Opus 5.5.
4. **Fix:** bounded join with a clear failure message on both systems, no active scan while
   associated, focus handling in the prompt, IPv6 autoconfiguration after DHCP (fix round
   commits of 19 December). Still to be confirmed on hardware.

### 19 December: release build faults in the Drop 3 FreeBSD recipes

1. **Model:** Codex (17 December) for the image assembler; Claude Opus 5.5 (19 December build
   session) for the GUI package recipe.
2. **What was wrong:** the image assembler's tray step copied `qubes-run-xorg` into a directory
   that does not exist and overwrote a packaged file; the first GUI package build declared a
   library dependency that nothing provides; the Drop 3 notes named the test hardware.
3. **How it was caught:** the clean release build (image install refused the package) and the
   release test's hygiene check.
4. **Fix:** commits `ee8d758`, the recipe's library setting, and a renamed heading.

### 19 December: a test helper restarted a test qube after cleanup

1. **Model:** Claude Opus 5.5 (directing session).
2. **What was wrong:** to help with the clipboard check, the session opened a terminal in the test
   network qube with `qvm-run` but without `--no-autostart`. When the test job's cleanup stopped
   that qube, the waiting command started it again, and the owner's real network qube came back
   without its Wi-Fi card.
3. **How it was caught:** the session's own check of the test machine after the job ended.
4. **Fix:** the helper was stopped and the three network qubes were restarted; the test job now
   opens that terminal itself with `--no-autostart`. Only test machines were affected.

### 20 December: wrong reading of a forum debate on OpenBSD and Linux as HVM `sys-net` (analysis only)

No released file was affected. These errors were made in a chat that analysed a public Qubes
forum thread ("OpenBSD 8.0", posts 48 to 50) on whether an OpenBSD `sys-net` exposes more
attack surface than a Linux one. The forum page and the Qubes 4.3 "Standalones and HVMs" page
were read directly on 20 December to check them.

1. **Model:** Codex `gpt-6-luna` (first three answers of the chat).
2. **What was wrong:**
   2a. Post 50 was presented as a correction by the OpenBSD template's author. It is the
       other way round: post 50 is the reply of the poster who raised the QEMU concern. It
       quotes that author on PV network drivers, accepts the point for networking, and keeps
       the claim that an OpenBSD HVM needs much more QEMU than a Linux HVM (graphics).
   2b. The Linux baseline was given as PVH ("Linux qubes are generally PVH; a Linux HVM is a
       special case"). A qube with a PCI device defaults to HVM in Qubes (`_default_virt_mode`
       in qubes-core-admin), so a stock Linux `sys-net` is also an HVM with a QEMU stubdomain.
   2c. Better OpenBSD PVH support was offered as a way to remove QEMU from this comparison. Xen
       gives PCI passthrough only to PV and HVM guests and Qubes refuses PCI devices in PVH mode,
       so a `sys-net` with a real network card stays HVM whatever its OS. PVH was also called a
       longer-term target, though this project already boots OpenBSD in PVH.
   2d. `xnf` and `xbf` were described as coming from this project's kernel series. They are
       stock OpenBSD drivers; the series only patches them. Only `xnb` (netback) is new.
   2e. The lab `xnb` driver was used to dismiss the forum point that stock OpenBSD has no netback.
       The forum is about stock OpenBSD, and `xnb` is new, unreviewed lab code, so it replaces
       Linux's reviewed netback with unreviewed code rather than removing a netback.
3. **Model:** Claude Opus 5.5 (Claude Code), reviewing the answers above in the same chat.
4. **What was wrong:**
   4a. It doubted that the poster Codex named existed, from a top-posters list, without cause.
   4b. It repeated error 2a, naming the template author as the writer of post 50.
   4c. It said a QEMU break-in "still has to break out of Xen", understating the risk. The Qubes
       page says the stubdomain itself carries significant attack surface against the
       hypervisor, with more hypercalls than a plain PV domain.
   4d. It said OpenBSD has no Qubes GUI agent, so its display runs through QEMU's emulated VGA.
       There is no *official* agent, but this project ships one (`qubes-vm-gui-agent`, in the
       OpenBSD templates since Drop 2.1), which draws windows through the Qubes GUI protocol.
       The emulated VGA is still configured unless `video-model` is `none`. Caught by the owner.
5. **How it was caught:** 2b to 2e by Claude Opus 5.5, checking the answers against this
   project's source, Qubes' source and earlier findings. 2a and 4a to 4c when the forum page and
   the Qubes page were read directly, once the owner allowed those sites through the
   development qube's firewall (both models had first relied on search tools: Codex's ran on
   its provider's servers, Claude's page fetch was blocked).
6. **Fix:** corrected in the chat and in the project's notes. No code or release change.

### 21 December: the published OPNsense source missed five root-only service settings

1. **Model:** not recorded. The fix was made on 17 December by Antigravity in the development
   repository; the public FreeBSD 15.1 release 1 commit `a9d04ce`, which predates the provenance
   trailers, carried it into `freebsd-src-snapshot` but not into `opnsense-src-snapshot`.
2. **What was wrong:** the released `qubes-vm-agent-opnsense` 0.1.3.19 package ships five
   `rpc-config` files with `force-user='root'` (`qubes.InstallUpdatesGUI`, `qubes.PostInstall`,
   `qubes.SetDateTime`, `qubes.USBAttach`, `qubes.USBDetach`), but the published OPNsense source
   did not have them. A package built from the public source by following the OPNsense guide ran
   those five services as the normal user, so they failed. The release checks built and tested
   the package from the development repository, not from the published snapshot, so they did
   not see the gap.
3. **How it was caught:** by Claude Opus 5.5 while building OPNsense 0.1.3.20 from the public
   tree for Drop 3: the package build's file-list guard refused the result because files of
   0.1.3.19 were missing.
4. **Fix:** commit `4b9e482` adds the five files and the shared-list line. The 0.1.3.20 build from
   the public tree then had every 0.1.3.19 file with unchanged modes and passed the package test
   (49 of 49). The other differences from 0.1.3.19 are comments and docstrings that were removed
   for the public tree, and one hash pin that follows them.

### 21 December: release preparation did not follow the previous release's steps

1. **Model:** Claude Opus 5.5 (directing session).
2. **What was wrong:**
   2a. It wrote a new signing handoff from an older one instead of following the previous
       release's steps as recorded, and told the owner to copy files by hand.
   2b. It sent the packages to the signing qube as loose files instead of one uniquely named
       folder, as earlier releases did; the copy stopped on a file left from the last release.
   2c. It gave the owner a command with a placeholder path to fill in.
   2d. It copied a command block whose first line, `set -eu`, closes an interactive terminal
       at the first error, so the owner saw only a flash of output.
   2e. It copied the returned signed packages instead of moving them and filled the release
       lab's disk.
   2f. Its first cut of the session record kept an internal ticket number and a truncated
       machine name from two sub-session titles, and it committed that before reading the
       release test's result, which its command chain had hidden.
3. **How it was caught:** 2a to 2d by the owner while running the steps; 2e by the session's
   own disk check after the copy; 2f by the release test's hygiene check, before any push.
4. **Fix:** the steps were redone the earlier way (one named folder each way, real paths, the
   block wrapped so an error does not close the terminal), the duplicate copies were removed
   after a byte comparison, and the owner made "follow the previous release's process with only
   the inputs changed" a standing rule. No released file was affected.

### 23 December: Drop 3 installer, leak-guard, tray, clipboard, and USB 3 regressions (OpenBSD, FreeBSD, OPNsense)

1. **Model:**
   1a. Claude Opus 5.5 (`claude-opus-5-5`, `AI-Model` trailer on commits `63b3293`, `521b42b`, `9d10d93`, `c4ce5a2`, `834821d`, `29a546c`, `c1f9643`, `7fb55cf`, `fda2deb`, `a8c5d9d`, and `0ef1d0e`) for `fortune-guard.sh`, `leak-guard.sh`, `mkimg-tmplx-freebsd-rel.sh` stock restoration, clipboard patch `0006`, the 19 December tray fix round, and the OPNsense USB 3 port.
   1b. Codex (`ai/codex-t3`, 17 December sessions; recorded in commit messages `e3fd34e` and `cb556b1`, which note that their `AI-Model` trailers name the committing Claude Code session rather than the author; exact Codex model not recorded in those commit messages) for the initial Wi-Fi/Ethernet tray (`0004`, `network-freebsd.h`, `qubes-network-prompt.c`) and the initial USB 3 `bMaxPacketSize0` change in `qvhci-import.c`.
2. **What was wrong:**
   2a. FreeBSD `fortune-guard.sh` (`521b42b`, `T-047`) runs as root during Graphical User Interface (GUI) package install or upgrade, follows symbolic links inside unprivileged `/home/*/` directories (`.profile`, `.profile.g10b`, `.profile.pre-gui10b`), allowing local root file overwrite, and leaves `$D` unquoted (word-splitting).
   2b. OpenBSD `leak-guard.sh` (`63b3293`, `T-106`) merges builder patterns with built-ins in one piped `grep`, discarding `grep` exit status `2` on an invalid regular expression so a broken pattern file reports `LEAK-GUARD OK` (exit `0`) even when build paths or private-key headers are present; `grep -r` also follows symlinks, temp directories lack signal cleanup traps, and OpenBSD `signify` secret keys are not checked.
   2c. FreeBSD `mkimg-tmplx-freebsd-rel.sh` (`c4ce5a2`, `T-108`) restores stock skeleton files with symlink-following `cat > "$M$f"` before `quiet-login.sh` checks symlinks, runs `quiet-login.sh` after stock verification so older `.pre-gui10b` backups can overwrite verified stock files, and leaks its temporary checksum file on early error.
   2d. Network tray and controller (`e3fd34e` plus 19 December fixes, `T-063`, `T-064`): `allowed()` in `qubes-network-control.c` rejects only `\r` and `\n`, accepting control bytes `0x01..0x1f` and `0x80..0xff` in Inter-Process Communication (IPC) network names; OpenBSD `JOIN` skips `qubes-wifi-mac` and leaves failed Wi-Fi keys set after `AUTH_TIMEOUT`; tray and prompt omit `RLIMIT_CORE=0` and `SIGTERM` secret wiping; `struct result` padding is not cleared with `memset`; the idle tray ignores controller disconnect; FreeBSD `supplicant()` lacks `alarm(12)` and `EINTR` `waitpid` retries; and `build-pkg-freebsd.sh` resets `qubes-network-control` mode to `0555` instead of `0500`.
   2e. Clipboard patch `0006` (`9d10d93`, `T-073`) sends an empty `MSG_CLIPBOARD_DATA` reply on an unsolicited `SelectionNotify(None)` without checking whether a copy request is open.
   2f. USB 3 adaptation (`cb556b1`, `0ef1d0e`, `T-058`) rewrites only `bMaxPacketSize0` while leaving `bcdUSB`, 1024-byte bulk endpoints, and SuperSpeed companion descriptors unchanged, and masks short OUT transfer lengths.
3. **How it was caught:** twelve independent cross-model code review passes across four waves (Astra `gpt-6.3-astra`, Neon high `gemini-4-neon`, and Fable `claude-fable-5-2`) plus Phase 2 coverage-guided C and shell fuzzing (`fuzz_network_tray_control` and `fuzz_shell_parsers.py`) on commit `122ec2c`.
4. **Effect:** local user-to-root file overwrite during FreeBSD GUI package upgrades (`T-047`), fail-open release leak gate (`T-106`), unverified skeleton files in FreeBSD template images (`T-108`), and tray/controller credential and input-validation gaps (`T-063`, `T-064`).
5. **Fix:** planned in Phase 4 on branch `t3/bsd-review-fuzz-20261223` (see [2026-12-23-triage.md](../reviews/2026-12-23-triage.md)). Implemented across commits `58cbfc1`, `613f946`, `cc28580`, `2ca0086`, `48ae53f`, `8c23f04`, `c28b070`, and `e0de1d9`.

### 23 December: kernel, Xen transport, USB host-controller, and core qrexec bugs (OpenBSD, FreeBSD, OPNsense)

1. **Model:** not established in this tree (these files entered in bulk snapshot commits `2394eb6`, `7824c4d`, `aa2eb62`, `06406c0`, `59a7bd8`, and `a9d04ce` before per-commit `AI-Model` trailers; [session e370c308](sessions/2026-12-22-e370c308-openbsd-and-freebsd-drops.md) records mixed Claude Opus 5.5, Codex GPT-6.3 Astra, and Antigravity sub-sessions without file-level attribution).
2. **What was wrong:**
   2a. OpenBSD `xbf(4)` discard patch `0036.patch` (`T-001`) skips assigning `dreq->req_id` and zeroing `req_pad` before `goto queue;`, leaving stale response bytes from prior ring slots in block request identifiers.
   2b. OpenBSD `qvm-move` (`qvm-copy.in`, `T-002`) passes `--ignore-symlinks` and then runs `rm -rf` on original source arguments while ignoring removal errors, deleting excluded symlinks and newly created files.
   2c. OpenBSD `xnb(4)` (`0016`, `0018`, `T-003` to `T-006`, `T-020`, `T-021`) destroys live client interfaces on transient XenStore listing errors, deletes reactivated backends from stale removal timers, disestablishes and closes the event channel before `ifq_barrier()`, leaks up to 31 `mbuf` clusters on a mid-batch fatal transmit flag, overwrites Ethernet padding in `xnb_csum()`, and flushes rings after `xnb_fatal()`.
   2d. OpenBSD `xnf(4)` (`0029`, `0030`, `T-007`, `T-008`) invokes lockless `xnf_txeof()` from the watchdog beside the interrupt task (double Direct Memory Access (DMA) unload / double free) and revokes receive grants on backend `CLOSING`/`CLOSED` instead of using non-panicking `xen_bus_dmamap_tryunload`; `xbf(4)` (`0022`, `0037`, `T-009`, `T-010`) bypasses `xbf_ring_release()` on init-abort and omits cancelling `sc_keep_task` on `systq`.
   2e. FreeBSD and OPNsense `0007-xen-netback` (`T-014`) calls sleeping `xenbus_get_otherend_state()` while holding non-sleepable mutex `sc_lock` and races `xnb_shutdown()`.
   2f. OpenBSD `qvhci(4)` (`T-011`) drops `splx(s)` before `qvhci_complete()` and leaves `sc_rbuf`/`sc_wbuf` unlocked; all three `qvhci(4)` drivers (`T-012`, `T-013`) mark `sent = 1` before `EMSGSIZE`/`EFAULT` checks and fail to wake sleeping readers on detach; FreeBSD/OPNsense `qvhci.c` (`T-028`) wraps transfer IDs to sentinel `0`.
   2g. OpenBSD `libxengnttab` backend (`T-026`) truncates 32-bit `domid` to 16 bits, reads `domids[0]` on `count == 0`, and overflows 32-bit `count * 4096` in `munmap`; FreeBSD/OPNsense/OpenBSD `libxenvchan_close()` (`T-033`) computes signed `1 << (order - PAGE_SHIFT)` undefined behavior when `order >= 43`; `qrexec-lib` (`T-036`) puts `code <= 34` before `switch`, making `case 11: return EAGAIN` dead code and passing negative error codes through; `0008` (`T-015`) ignores `setsid()` failure and inherits unsanitized root daemon `environ`; OpenBSD `xendev` (`T-016`) overwrites unread XenStore replies on pipelined writes; and OPNsense/FreeBSD kernel rollback and mode scripts (`T-017` to `T-019`, `T-030` to `T-032`) clobber booted `.prev` kernels, omit modules, or mishandle interrupted switches.
3. **How it was caught:** Wave 1 three-model peer reviews (`2026-12-23-w1-{astra,neon,fable}.md`) and Phase 2 Batch 1 C fuzzing under AddressSanitizer (ASan), UndefinedBehaviorSanitizer (UBSan), and ThreadSanitizer (TSan) (`fuzz_xnb_ring_obsd`, `fuzz_qvhci_proto`, `fuzz_qrexec_errno_gnttab`).
4. **Effect:** potential data loss during `qvm-move` (`T-002`), block completion corruption during discard (`T-001`), kernel panics or use-after-free races in Xen PV drivers and `qvhci`, and broken kernel rollback.
5. **Fix:** planned in Phase 4 on branch `t3/bsd-review-fuzz-20261223` (see [2026-12-23-triage.md](../reviews/2026-12-23-triage.md)). Implemented in commits `606a7b0`, `df75fe6`, `92d814a`, and `2ca0086`.

### 23 December: userspace C memory-safety, USB policy, audio, and GUI stack defects (OpenBSD, FreeBSD, OPNsense)

1. **Model:** not established in this tree (pre-trailer snapshot commits `2394eb6` through `a9d04ce`; see [session e370c308](sessions/2026-12-22-e370c308-openbsd-and-freebsd-drops.md) for the period's models).
2. **What was wrong:**
   2a. OPNsense and FreeBSD Universal Serial Bus (USB) Human Interface Device (HID) deny policy (`usbpolicy.h` + `qvhci-import.c`, `T-045`, `T-048`) has four bypasses: pre-attach versus kernel-enumeration descriptor Time-Of-Check-to-Time-Of-Use (TOCTOU) swap, `bNumConfigurations > 8` clamping, `wTotalLength > 4096` truncation, and short/zero config replies returning allow; `usbpolicy_load()` also fails open on a root-owned directory, and `qvhci-import.c` has `rq->len` static-buffer over-read, negative `npackets` bypass, 127-byte banner truncation, root `system("kldload")`, and `SA_RESTART` blocking detach (`T-056`).
   2b. OpenBSD `qubes-fstrim.c` (`T-046`) issues raw-disk SCSI `WRITE SAME(16) UNMAP` without checking partition bounds, rounds down start sectors on 4 KiB-sector disks into live 2 KiB fragments, divides by unchecked `dl.d_secsize == 0` (confirmed UBSan crash at line 146), indexes cylinder-group bitmaps with unchecked fields, fails open on `getmntinfo() <= 0`, and treats unrecognized fourth arguments as destructive discard.
   2c. OpenBSD `xnb-proxyarp.c:88` (`T-057`) copies `ifsdl->sdl_alen` into 24-byte `sdl.sdl_data` without checking `IFT_ETHER` or `ETHER_ADDR_LEN`, producing a confirmed ASan `stack-buffer-overflow` crash.
   2d. Both `sndio-qubes-device.patch` files embed stale v3.0 `sio_qubes.c` (missing v3.4 whole-frame capture alignment) while build scripts omit copying standalone v3.4 (`T-049`); `sndiod` runs with `--privsep-user=root` (`T-050`); and `sio_qubes.c` (`T-051`) casts `avail == -1` to `size_t`, loops unbounded in `qa_drop_rec()`, parses empty audio-domain xid as dom0 (`0`), and ignores handshake command failures.
   2e. `qubes-desktop-run` (`T-052`) passes `.desktop` `Exec=` values to `/bin/sh -c` (shell injection) and FreeBSD uses `nohup ... &` (breaking Disposable VM lifetime); OpenBSD `qubes-run-xorg` (`T-053`, `T-055`) leaks read-write `/dev/xen/gntdev` fd 9 without `FD_CLOEXEC` to Xorg children and tracks `head -n 1000` instead of `su`; root diagnostics `qubes-gui-svccheck` and `qubes-gui-selftest` (`T-054`) write, `chown`, and read user-controlled paths; `qubes-icon-sender.c` (`T-060`) has a confirmed 64-bit wrap infinite loop in `_NET_WM_ICON`; `qubes-set-monitor-layout.c` (`T-061`) and `qubes-img-rgba.c` (`T-062`) have signed-overflow and `setjmp` bugs; `qubes-wifi-key.c` (`T-066`) accepts NUL/`\r` and leaves secrets in `stdin` stdio buffers; and `meminfo-writer.c` (`T-072`) accepts trailing text in `strtol`, narrows `delay` to 32-bit `useconds_t` (`0` spin), and drops negative `used`.
3. **How it was caught:** Wave 2 three-model reviews (`2026-12-23-w2-{astra,neon,fable}.md`) and Phase 2 Batch 1 and Batch 2 fuzzing (`fuzz_usbpolicy_import`, `fuzz_sio_qubes_audio`, `fuzz_fstrim_obsd`, `fuzz_gui_helpers`, `fuzz_net_arp_wifi_meminfo`, `fuzz_shell_parsers.py`).
4. **Effect:** HID policy bypass on OPNsense (`T-045`), potential cross-partition or 4Kn live-data destruction (`T-046`), stack buffer overflow (`T-057`), local user-to-root exposure in diagnostic scripts (`T-054`), and audio/GUI reliability and isolation defects.
5. **Fix:** planned in Phase 4 on branch `t3/bsd-review-fuzz-20261223` (see [2026-12-23-triage.md](../reviews/2026-12-23-triage.md)). Implemented across commits `58cbfc1`, `0a3a559`, `48ae53f`, `8c23f04`, `c28b070`, `e0de1d9`, `613f946`, and `2ca0086`.

### 23 December: Packet Filter firewall isolation, resolver parsing, and NetVM defects (OpenBSD, FreeBSD, OPNsense)

1. **Model:** not established in this tree (pre-trailer snapshot commits `2394eb6` through `a9d04ce`).
2. **What was wrong:**
   2a. All three BSD NetVMs (`qubes-xnb-net`, `qubes-netvm-setup`, `qubes-netvm-setup-opnsense`, `T-077`) block `<qubes_downstream>` only outbound, allowing Packet Filter (PF) inbound `pass in quick` inside `qubes-firewall/*` to insert state before outbound drop so two cooperating clients establish bidirectional traffic.
   2b. OpenBSD `qubes-firewall-pf` inherits unvalidated `firewall.py:dns_addresses()` (tabs raise `IndexError`, `resolvd` comments turn IPv4 into IPv6 `/128`, metacharacters inject PF syntax), while FreeBSD `qubes-netvm-setup` inserts IPv6 nameservers into IPv4 `rdr` rules, causing `pfctl` load failure and a full `block drop all` outage (`T-078`).
   2c. OpenBSD `qubes-firewall-pf` and FreeBSD `qubes-netvm-setup` emit load-time static `to self` (exposing NetVM services on post-boot `xnb` `169.254`/link-local, DHCP-changed, secondary-card, and rotating RFC 8981 temporary IPv6 addresses, `T-079`).
   2d. All three BSD `qubesdb.py` adapters raise `Error('...')` instead of `Error(0, 'Error')`, defeating `firewall.py:175` and crashing `qubes-firewall-pf` in an infinite loop whenever any `dsthost` rule creates a `/dns/<src>/<host>` path longer than 64 bytes (`T-080`).
   2e. Shared `firewall.py:251` performs lexicographical string comparison on port ranges (`'80' <= '90' <= '100'` evaluates `False` in `is_blocked`, `T-086`); unknown `specialtarget` values fail open to `to any` (`T-087`); uncaught parse/UTF-8/`log_error()` errors crash the firewall worker instead of failing closed (`T-085`); unvalidated `source`, `multiread` newlines, and `vif-route-qubes` XenStore fields permit PF injection or anti-spoofing bypass (`T-088`); FreeBSD filters only the single default-route NIC (`T-081`) and turns the `none` sentinel into `nat on none` (`T-082`); UDP port 68/546 drops sit after `qubes-firewall/*` (`T-090`); Wi-Fi `#` comment stripping downgrades WPA joins to open and brings Wi-Fi `up` before MAC randomization (`T-092`); and OPNsense `qubes-opn-netvm` uses `[ \t]` in BSD `sed`, truncating kernel names containing `t` (`T-097`).
3. **How it was caught:** Wave 3 three-model reviews (`2026-12-23-w3-{astra,neon,fable}.md`) and Phase 2 Batch 1 differential fuzzing (`fuzz_firewall_pf.py` and `fuzz_shell_parsers.py`).
4. **Effect:** inter-client isolation bypass (`T-077`), NetVM service exposure (`T-079`), firewall crash loops (`T-080`, `T-085`), wrong port-range verdicts (`T-086`), and dual-stack NetVM lockouts (`T-078`).
5. **Fix:** planned in Phase 4 on branch `t3/bsd-review-fuzz-20261223` (see [2026-12-23-triage.md](../reviews/2026-12-23-triage.md)). Implemented in commits `e8732c8`, `0a3a559`, and `8c23f04`.

### 23 December: updates, private-storage formatting, RPC services, supervision, and template-builder defects (OpenBSD, FreeBSD, OPNsense)

1. **Model:** not established in this tree (pre-trailer snapshot commits `2394eb6` through `a9d04ce`).
2. **What was wrong:**
   2a. OpenBSD `qubes-preadopt` (`T-100`) downloads and parses `+CONTENTS` from an unsigned remote `.tgz` without `signify` verification or path allowlisting (allowing arbitrary unowned base `/` files to be moved aside), and `qubes-update-run` exits `24` on signature rejection without calling `unadopt`.
   2b. OpenBSD `qubes-rw-setup` (`T-101`) formats `/dev/rsd1` when `dd` errors or returns 0 bytes and lacks an already-mounted guard (re-running `fsck -y` and `qubes-fstrim` on mounted `/rw`), while FreeBSD `qubes-rw-setup` honors ungated unquoted `D`/`M`/`H` environment variables and hides failed home mounts.
   2c. `qubes-updates-proxy` on all three OSes (`T-102`) allocates unbounded `Content-Length` into RAM via `readexactly()`, allows bare CR/LF request/header and log injection, fails to unwrap IPv4-mapped IPv6 (`::ffff:127.0.0.1`) and local NetVM interface addresses in `DENY_NETS`, and runs as root.
   2d. Fixed-column `sockstat`/`fstat` root-ownership checks on port `8082` (`T-103`) are bypassed by a space in a local non-root process name, and OpenBSD `/etc/profile` plus all three `qubes.UpdatesProxy` Remote Procedure Call (RPC) scripts omit root-ownership checks on `:8082`.
   2e. `qubes.USBAttach` and `qubes.USBDetach` (`T-104`) allow leading `-` option injection into root `qrexec-client-vm`, accept missing `busid`, call `read` without `-r`, collide on `-` in statefile names, and drop statefiles on detach timeout while the bridge is still alive.
   2f. OpenBSD `qubes-supervise` (`T-105`) launches a duplicate `qrexec-agent` on supervisor restart, checks liveness without UID-0 scoping or reaping zombies, and clobbers symlinked Process Identifier (PID) files; FreeBSD/OPNsense `upgrades-installed-check` and `qubes-update-run` (`T-107`) leak permanent `pkg lock` state on `SIGTERM` and report failed general checks as up to date; `quiet-login.sh` (`T-109`) accepts indirect variable concatenation (`${f}${u}`) exiting `0`; `qubes.PostInstall` (`T-112`) executes matching directories (`[ -x ]` without `[ -f ]`) and swallows earlier hook failures; `qvm-features-request` (`T-114`) accepts embedded newlines in feature names; `qubes.SetDateTime` (`T-115`) omits a floor date check and `IFS=` on OpenBSD; and both template image builders (`T-110`) omit per-instance secret scrubbing (Secure Shell (SSH) host keys, entropy seeds, `/etc/hostid`, `/etc/soii.key`) and use lexicographic `ls | tail -1` package selection on OpenBSD.
3. **How it was caught:** Wave 4 three-model reviews (`2026-12-23-w4-{astra,neon,fable}.md`) and Phase 2 Batch 1 and Batch 2 shell fuzzing (`fuzz_shell_parsers.py`).
4. **Effect:** unsigned-package base-file removal (`T-100`), potential private-disk formatting on I/O error (`T-101`), updates-proxy DoS and local-interface reachability (`T-102`), local port-8082 interception (`T-103`), and shared per-instance secrets in template images (`T-110`).
5. **Fix:** planned in Phase 4 on branch `t3/bsd-review-fuzz-20261223` (see [2026-12-23-triage.md](../reviews/2026-12-23-triage.md)). Implemented across commits `cc28580`, `48ae53f`, `c28b070`, `e0de1d9`, `9bdb07e`, `1ad2504`, `62343df`, `4b9e796`, and `123369f`.

### 24 December: Phase 4 over-strict symlink rejection blocked full-module OPNsense kernel packaging

1. **Model:** Codex `gpt-6.3-astra` (Phase 4 Wave `4A-2`, commit `92d814a`) and Phase 4 cross-model re-reviews (did not test against a full `make install` module tree containing alias symlinks).
2. **What was wrong:** `opnsense-src-snapshot/pkg/opn-kernel/pkg/build-kernel-pkg.sh` (line 33) and `freebsd-src-snapshot/pkg/qubes-vm-kernel-xen/build-kern-pkg.sh` (line 34) checked `[ ! -L "$m" ]` on every `*.ko` entry. Real FreeBSD/OPNsense `make install` creates two legitimate relative same-directory module symlinks (`if_igb.ko -> if_em.ko` and `if_ixlv.ko -> if_iavf.ko`), causing `BUILD-KPKG FAIL: no modules in .../root/boot/kernel.pvh`.
3. **How it was caught:** Phase 5A-1 native OPNsense `26.7.11_5` full-module kernel build (859 modules) on the FreeBSD 15.1 build host.
4. **Fix:** both kernel packagers now allow only single-component relative same-directory `*.ko` alias symlinks whose target is an existing non-empty regular non-symlink `*.ko` file, recreate the symlink cleanly in the stage, list symlinks properly in the package plist, and exclude symlinks from mode checks. Regression tests cover valid alias preservation and rejection of escaping, absolute, non-`.ko`, and chained symlinks. The same over-strict `[ ! -L "$x" ]` check on `*.ko` entries was also found in both byte-identical copies of `kernel-rollback.sh` (caught by `test-kpkg-hvm.sh` on the 859-module OPNsense `26.7.11_5` reinstall `PRE-INSTALL` check) and fixed with the same `safe_ko_link()` helper, preserving symlinks across save, check, and restore with regression coverage. Commits: `886026e` and `a23e3e6`.

### 24 December: Wave 4D OpenBSD image builder omitted chroot `REPO_KEY` staging

1. **Model:** Gemini (`gemini-pro-orchestrator-neon`, Phase 4 Wave `4D`, commit `cc28580`) and Phase 4 cross-model re-reviews (tested helpers offline, not a full signed chroot image build).
2. **What was wrong:** `openbsd/template/mkimg-tmplx-openbsd-rel.sh` removed `-D unsigned` from the `qubes-adopt` calls and added host-side `signify` verification when `REPO_KEY` is set, but never installed `$REPO_KEY` temporarily into `$M/etc/signify/` for the chroot `pkg_add` calls. As a result, even properly signed packages failed adoption inside the image chroot unless the key already existed in the base image.
3. **How it was caught:** Phase 5A-2 OpenBSD dual-boot template image build (`adopt-agent` failed because the hardened `qubes-adopt` rejected the unsigned package).
4. **Fix:** `mkimg-tmplx-openbsd-rel.sh` now resolves and validates `REPO_KEY` (`validate_repo_key()` rejects symlinks, non-`-pkg.pub` names, `openbsd-*` names, and unexpected characters), installs a temporary `0444` copy in `$M/etc/signify/` solely during `qubes-adopt`, removes it immediately afterward (and inside `fail()`), and keeps the final non-`openbsd-*` sweep. Added `openbsd/agent/qubes-vm-agent/tests-w4d/test-mkimg-repo-key.sh` covering valid and rejected keys. Commit: `7b6e6d5`.

### 24 December: Wave 4D OpenBSD image builder failed when base `/etc/profile` was absent

1. **Model:** Gemini (`gemini-pro-orchestrator-neon`, Phase 4 follow-up commit `48ae53f`).
2. **What was wrong:** commit `48ae53f` replaced `grep -q ... $M/etc/profile 2>/dev/null || printf ... >> $M/etc/profile` with `sed ... "$M/etc/profile" > "$_ptmp"`, which fails with `No such file or directory` when the base image has no `/etc/profile` yet.
3. **How it was caught:** Phase 5A-2 OpenBSD dual-boot template image build (`MKIMG-TMPLX: FAIL profile`, immediately after all three signed packages adopted cleanly).
4. **Fix:** `mkimg-tmplx-openbsd-rel.sh` now runs `sed` only when `[ -e "$M/etc/profile" ]` (requiring `[ -f "$M/etc/profile" ]`), otherwise creates an empty `0644` file via `mktemp` before appending the updates-proxy block. Commit: `1a8d1da`.

### 24 December: FreeBSD `build-pkg.sh` did not strip `F3TAR` binaries before `bl_release_guard`

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D`, commit `cc28580`) and Phase 4 cross-model re-reviews (did not test `bl_release_guard` against a live `F3TAR` package build).
2. **What was wrong:** `r06-f3-freebsd.tar` contains `qfile-agent`, `qopen-in-vm`, and `qubes-fs-tree-check` compiled with `-O2 -g` and unstripped, so DWARF debug info carries `/build/` paths; `bl_release_guard` rejected the staged FreeBSD `qubes-vm-agent-0.1.4.19.pkg`.
3. **How it was caught:** Phase 5A-2 native FreeBSD `qubes-vm-agent-0.1.4.19.pkg` build (`BUILD-PKG FAIL: package content guard`).
4. **Fix:** `freebsd-src-snapshot/pkg/qubes-vm-agent/build-pkg.sh` now strips those three ELF binaries immediately after extracting `F3TAR`, keeping the `F3TAR` hash pin intact and `bl_release_guard` at full strictness. Commit: `dafd548`.

### 24 December: Wave 4D `clean_instance()` hit `ENOTDIR` on OpenBSD `/boot` bootloader file

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D`, commit `cc28580`) and Phase 4 cross-model re-reviews (unit test omitted regular-file `/boot` and directory `/var/db/entropy` cases).
2. **What was wrong:** `clean_instance()` in both `mkimg-tmplx-openbsd-rel.sh` and `mkimg-tmplx-freebsd-rel.sh` ran `rm -f "$M/boot/entropy"` and `"$M"/var/db/entropy/*` unconditionally, failing with `ENOTDIR` (`Not a directory`) on OpenBSD where `/boot` is a regular file.
3. **How it was caught:** Phase 5A-2 OpenBSD dual-boot template image build (`MKIMG-TMPLX: FAIL instance-cleanup`).
4. **Fix:** both copies of `clean_instance()` now guard child removals with `[ -d ... ]` (preserving OpenBSD's `/boot` file while removing `/boot/entropy` and `/var/db/entropy/*` when those are directories), and `test-mkimg-secrets.sh` covers both layouts. Commit: `760d6a4`.

### 24 December: Wave 4D FreeBSD image builder used OpenBSD-only `sha256 -C`

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D`, commit `cc28580`) and Phase 4 cross-model re-reviews (did not run `mkimg-tmplx-freebsd-rel.sh` natively on FreeBSD 15.1).
2. **What was wrong:** `freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh` (lines 36 and 98) invoked `sha256 -C SHA256`, an OpenBSD-only flag; FreeBSD's `sha256(1)` fails with `sha256: invalid option -- C`.
3. **How it was caught:** Phase 5A-2 native FreeBSD dual-boot template image build on FreeBSD 15.1 (`MKIMG-FBSD-REL FAIL: unverified package`).
4. **Fix:** added strict `verify_sha256_entry()` using literal `LC_ALL=C awk` matching (requiring exactly one 64-hex entry, rejecting symlinked catalogues/targets, supporting BSD-tag, `sha256 -r`, and two-space formats) plus `test-mkimg-fbsd-sha256.sh`. Commit: `396d3bf`.

### 24 December: Phase 5A-1 FreeBSD `sndio` build omitted `--enable-static`

1. **Model:** Gemini (`gemini-flash-worker-agy`, Phase 5A-1 native FreeBSD audio build).
2. **What was wrong:** FreeBSD `sndio` was configured without `--enable-static`, linking `fbsd-qubes-audio-agent-v34` and `aucat` dynamically against `libsndio.so.9.0`, which is absent in FreeBSD guest images.
3. **How it was caught:** Phase 5A-2 `mkimg-tmplx-freebsd-rel.sh` (`pkg -r "$M" add -f qubes-vm-agent-0.1.4.19.pkg` failed with `Missing shlib libsndio.so.9.0`).
4. **Fix:** rebuilt FreeBSD `sndiod` and `aucat` with `./configure --enable-static --enable-qubes --prefix=/usr/local` (`_sndio` privsep user kept), verified zero `libsndio`/missing entries in `ldd` and clean `bl_release_guard`, and updated the two audio SHA-256 pins in `freebsd-src-snapshot/pkg/qubes-vm-agent/build-pkg.sh`. Commit: `ff9dc4a`.

### 24 December: Wave 4D `qubes-updates-proxy` used CPython `socket.recv_fds` (`CMSG_LEN` instead of `CMSG_SPACE`)

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D`, commit `cc28580`) and Phase 4 cross-model re-reviews (unit test `test_worker_handoff` ran on Linux where `CMSG_LEN(4)` is tolerated instead of natively on 64-bit BSD).
2. **What was wrong:** All three copies of `qubes-updates-proxy` called CPython's `socket.recv_fds(channel, 1, 1)`, which passes `CMSG_LEN(4) = 20` bytes instead of `CMSG_SPACE(4) = 24` bytes to `recvmsg(2)`. On 64-bit FreeBSD 15.1 (and OPNsense 26.7.11 / OpenBSD 8.0), the kernel drops the `SCM_RIGHTS` file descriptor, crashing the unprivileged worker with `IndexError: list index out of range` on the first client connection and returning empty bytes (`b''`).
3. **How it was caught:** Phase 5B live OPNsense Hardware Virtual Machine (HVM) NetVM benching (`B5-09` returned `b''` on `http://[::ffff:127.0.0.1]/`), then reproduced natively on FreeBSD 15.1 with `IndexError: list index out of range` at `client = socket.socket(fileno=fds[0])`.
4. **Fix:** replaced `socket.recv_fds` in all three byte-identical copies of `qubes-updates-proxy` with `recv_fd(channel)` using `channel.recvmsg(1, socket.CMSG_SPACE(fds.itemsize), getattr(socket, 'MSG_CMSG_CLOEXEC', 0))`, safe non-inheritable fallback and cleanup on truncation/empty-fd/error paths, updated both SHA-256 pins (`build-pkg.sh` and `build-lib.sh`), and expanded `test-updates-proxy-filter.py` with byte-parity, burst handoff, non-inheritable, EOF, and `MSG_CTRUNC`/empty-fd leak checks. Commits: `b8b3c4c` and `57e4fb4`.

### 24 December: Wave 4D OpenBSD `qubes-supervise` and `qubes-update-run` used `exec 9>` (`FD_CLOEXEC` in OpenBSD `ksh`)

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D` delegated implementation; committed by the directing Antigravity `gemini-pro-orchestrator-neon` session in commit `cc28580`, which carries `AI-Model: gemini-pro-orchestrator-neon` in its trailer) and Phase 4 cross-model re-reviews (offline tests ran `test-services.py` under Linux `bash`/`sh` instead of OpenBSD `/bin/ksh`).
2. **What was wrong:** `openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-supervise` (lines 44–45) and `openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-run` (lines 29–30) ran `exec 9>"$lockfile"` followed by `perl -MFcntl=:flock -e 'open my $fh, ">&=9" ...'`. OpenBSD `/bin/ksh` (and `/bin/sh`) sets `FD_CLOEXEC` on descriptors `>= 3` opened via `exec N>`, so `perl` exited immediately with `open: Bad file descriptor` (exit code `9`) before `qubesdb-daemon` or `qrexec-agent` ever started.
3. **How it was caught:** Phase 5B live OpenBSD 8.0 HVM AppVM boot timed out after 240 seconds waiting for `qrexec-agent` (`vchan connection timeout`), then reproduced natively on OpenBSD 8.0 `/bin/ksh` (`RC=9`, `open: Bad file descriptor`).
4. **Fix:** replaced `exec 9>` in both scripts with a compound block redirection `{ ...; } 9>>"$lockfile" || exit ...` (verified on OpenBSD 8.0 `/bin/ksh` to keep descriptor 9 open across `perl` `flock`, preserve `trap EXIT`/`INT`/`TERM` and `set -o monitor`, return `24`/`1` on lock-open failure, and release on exit), added symlink/directory refusal on both lockfiles, kept singleton locking fail-closed when `perl` is unavailable in `qubes-supervise`, closed descriptor 9 across background children, `sleep 2`/`sleep 5`, and pipelines in both scripts, and expanded `test-services.py` for lockfile symlink/directory/open-failure refusal, missing-`perl` refusal, contention, and immediate post-exit release. Commits: `58cbc95`, `f505daf`, `b5e547c`, and `25185dc`.

### 24 December: Wave 4D OpenBSD `qubes-supervise` selected newest forked `qrexec-agent` child via `pgrep | head -1`

1. **Model:** Codex (`gpt-6.3-astra`, Phase 4 Wave `4D` delegated implementation; committed by the directing Antigravity `gemini-pro-orchestrator-neon` session in commit `cc28580`, which carries `AI-Model: gemini-pro-orchestrator-neon` in its trailer) and Phase 4 cross-model re-reviews (offline tests returned a single mocked Process Identifier (PID) from `pgrep` instead of OpenBSD's newest-first list containing forked per-call children).
2. **What was wrong:** `openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-supervise` replaced tracked `$qa` liveness checks with `first=$(printf '%s\n' "$live" 9>&- | head -1 9>&-)`. Because `qrexec-agent` forks a root child also named `qrexec-agent` for each active call and OpenBSD `pgrep` prints newest PIDs first, `head -1` overwrote `/var/run/qubes/qrexec-agent.pid` and `$qa` with a transient child PID whose process group belongs to the master. If the master crashed or became a zombie while any child remained, the supervisor adopted the child instead of restarting the master.
3. **How it was caught:** Phase 5B live OpenBSD 8.0 Hardware Virtual Machine (HVM) AppVM bench check `B5-06` stopped silently because `qrexec-agent.pid` pointed to a child PID whose `pgid` did not equal its `pid`, then reproduced live on OpenBSD 8.0 (`pidfile=10393`, `pgrep` returned `6601` before `10393` with `6601` having `ppid=10393` and `pgid=34505`).
4. **Fix:** added POSIX `in_list()` and `pick_master()` helpers to `qubes-supervise` to track the spawned `$child` or adopted master `$qa` across ticks, skip zombies and forked children whose parent is in `live`, prioritize genuine process-group leaders (`pgid == pid`, preferring the saved non-symlink PID file among eligible leaders) and refuse non-group-leader orphaned children of dead masters even if recorded in `qrexec-agent.pid`, reject PID-file directories before launching daemons, restart when the master exits or becomes a zombie even while children remain, close descriptor 9 on every external command inside the lock block (and remaining external commands in `qubes-update-run`), and expanded regression coverage in `openbsd/agent/qubes-vm-agent/tests-w4d/test-services.py`. Commits: `c621530`, `c1d8045`, and `a2e3c9a`.

### 24 December: Wave 4C OpenBSD `qubes-xnb-net` `find_py()` preferred `/usr/bin/python3` over `/usr/local/bin/python3`

1. **Model:** Gemini (`gemini-4-neon`, Phase 4 Wave `4C` delegated implementation; committed by the directing Antigravity `gemini-pro-orchestrator-neon` session in commits `e8732c8` and `0a3a559`, both carrying `AI-Model: gemini-pro-orchestrator-neon` in their trailers) and Phase 4 cross-model re-reviews (offline tests passed `QUBES_PY=/usr/local/bin/python3` or placed versioned `python3.12` outside `$PATH`, without modeling a `/usr/bin/python3` wrapper ahead of `/usr/local/bin/python3`).
2. **What was wrong:** `openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-xnb-net` sets `PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin:/usr/local/sbin`, putting `/usr/bin` before `/usr/local/bin`. Commit `e8732c8` retained the `PATH`-first `python3` lookup (already present in `7824c4d`) and introduced the anchored, unescaped `FW_PAT`/`UPX_PAT` patterns; commit `0a3a559` then introduced `find_py()` keeping `command -v python3` ahead of `QUBES_PY_DIR` (`/usr/local/bin`) and adding a versioned-binary fallback with lexicographic `sort -r`. In the OpenBSD template image, `/usr/bin/python3` resolves to `/usr/local/bin/python3`, so running `qubes-firewall-pf` and `qubes-updates-proxy` processes show `/usr/local/bin/python3` in `ps`/`pgrep` while `FW_PAT` and `UPX_PAT` anchored `^/usr/bin/python3`. `pgrep -U 0 -f` returned `1` forever, causing `qubes-xnb-net` to flush firewall rules and spawn duplicate workers on each loop iteration (observed roughly every 3 seconds in live benching; the loop sleeps up to 2 seconds per iteration plus command overhead).
3. **How it was caught:** Phase 5B live OpenBSD 8.0 Hardware Virtual Machine (HVM) NetVM bench check `B5-03` (`fw-handled` jumped `33 -> 40` and worker PID rotated `1099 -> 98803`), then confirmed by diagnostic inspection showing `find_py()` returned `/usr/bin/python3` while running daemons carried `/usr/local/bin/python3` and `pgrep` exited `1` for both patterns.
4. **Fix:** updated `find_py()` in `qubes-xnb-net` to check `QUBES_PY`, then `QUBES_PY_DIR/python3` (executable non-directory), then `QUBES_PY_DIR/python3.[0-9]+` sorted numerically with `sort -t. -k2,2nr` (executable non-directory), and only then `command -v python3` (executable non-directory); added `re_escape()` so `FW_PAT` and `UPX_PAT` escape regex metacharacters in resolved paths; updated the SHA-256 pin in `openbsd/agent/qubes-vm-agent/build-pkg.sh`; and expanded regression coverage in `openbsd/agent/qubes-vm-agent/tests/test-openbsd-netvm-wifi.sh`. Commits: `aee1f2b`, `2f778de`, and `823ee90`.

### 24 December: FreeBSD `T-113` `DOAS_DEFAULT=1` assumed `security/doas` was installed in the FreeBSD base image

1. **Model:** Directing Antigravity (`gemini-pro-orchestrator-neon` / execution model, commits `4c5206b` and `a045b52`) and Codex (`gpt-6.3-astra`, offline reviews of `4c5206b` and `a045b52`, which mocked `/usr/local/bin/doas` without checking the template base image).
2. **What was wrong:** `4c5206b` enabled `DOAS_DEFAULT=1` in FreeBSD `qubes-user-calls-setup` and updated `docs/FREEBSD-GUIDE.md` as if graphical FreeBSD AppVMs would run outgoing user-level calls out of the box. In reality, the FreeBSD template base image (`fbsd-img-tmplx.raw`) never installed FreeBSD `security/doas` (`doas-6.4_1.pkg`), so `qubes-user-calls-setup:57` exited `0` with `off (service on but /usr/local/bin/doas is not installed)` without creating `/usr/local/etc/doas.conf`.
3. **How it was caught:** Phase 5 live FreeBSD bench run `20261224-142842-p5b-fbsd` (board `677`) stopped at `fbsd-app-tmpl-hvm-pvh.sh:76` (`CHECK T-113 doas-default-on-hvm`) when `/usr/local/etc/doas.conf` was absent; read-only inspection of `fbsd-img-tmplx.raw` confirmed `/usr/local/bin/doas` and the `doas` package were missing.
4. **Fix:** per owner decision (`1a`), added `doas:6.4_1` and `verify_doas_install()` (non-symlink parent directories `usr`, `usr/local`, `usr/local/bin`, `usr/local/etc`; regular executable `4755:root:wheel` `/usr/local/bin/doas`; no `/usr/local/etc/doas.conf` or symlink; `pkg -r "$M" check -s doas`) to `freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh`, added `test-mkimg-fbsd-doas.sh` (13/13 checks, 16/16 review mutations killed), aligned `docs/FREEBSD-GUIDE.md` Release 3 versions and Track 2 prerequisites (`pkg install doas` plus `F3TAR=/path/to/user-tools.tar`, pin `3981af1c`), rebuilt FreeBSD `p5d` with `doas-6.4_1.pkg`, and passed live HVM and PVH bench run `20261224-153931-p5b-fbsd` (board `678`, `PASS 2 FAIL 0 ERROR 0`). Commits: `2f85a1a`, `2548f4b`, and `0a0647a`.
