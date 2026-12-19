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
