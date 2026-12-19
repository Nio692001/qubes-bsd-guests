# Example 2: OPNsense as a PVH network qube

**What it is.** Getting OPNsense to boot in PVH mode (a lighter Xen guest type) and then to work as a Qubes network qube, with other qubes behind it. This took several rounds on the test laptop between 11 and 12 December. The result is in the OPNsense snapshot: the kernel package's `qubes-opn-kernel enable pvh` and the agent's `qubes-opn-netvm` switch.

**Who did what.** Claude Opus 5.5, in a "packaging" working session (Claude Code, `auto` mode), wrote each test job, the boot settings and the package changes. A separate session ran the jobs on the test laptop. The coordinating Claude session read each result back to the packaging session and set the next step. A third session (networking) owned the network script and confirmed how it was meant to work.

## 1. The rounds, as recorded

Each round is a bench job: start a copy of an OPNsense qube under PVH, check it, report.

1. **Rounds 3-5: getting it to boot.**
   1a. Round 3 stopped at the boot partition: "newfs_msdos: 15326 clusters too few clusters for FAT32". The fix was FAT16 for a small boot partition.
   1b. Round 4 hung at the FreeBSD boot menu. The fix was to skip the menu and boot verbose.
   1c. Round 5 first ran into the test runner's limit on step size, so the test script moved into a separate file. Then it booted further and stopped at `mountroot>`.
2. **Round 5's result, as the coordinating session passed it on (12 December, 01:58 UTC):**

> [The round 5 job] got further this time. [...] the kernel boots under PVH and sees xenstore, the balloon, xbd0/1/2 and pf. At 17:50:05 it stops at mountroot> with "Loader variables:" empty, so no vfs.root.mountfrom reached the kernel. [...]
> Fix it in [round 6]:
> - Set vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano", falling back to ufs:/dev/xbd0a, where the ESP loader will pass it on. [...] Also find out why the root's loader.conf.local values aren't reaching the kernel [...].
> - Check that hw.xnb.hotplug_wait=1 shows up in kenv after boot.

3. **Round 6** (commit at 02:00 UTC): the session set the root device both in the boot partition's `loader.env` and in `loader.conf.local`, and added a check of the kernel environment after boot. The result came back at 02:22 UTC:

> [Round 6] passed: the OPNsense PVH kernel v2 boots with qrexec up, root mounts, and hotplug_wait=1. [...] Full needs networking under PVH, so write [the round 7 job] [...]

## 2. Networking: a stall, a wrong guess, and the pair that works

4. **Round 7** put a client qube behind the PVH OPNsense. The client's network link attached but never came up. The coordinating session's summary:

> [Round 7] result [...]: pvhnet up=1, xn0=yes, pf=1, rules=61, hotplug_wait=1, fwenforce=no, cli=1, addr=yes, ping-gw=no. The OPNsense xnb attaches the client vif but stays at "frontend_state=Connected, xnb_state=InitWait" [...]. My reading: hotplug_wait=1 makes xnb wait for hotplug-status, and nothing writes it, because the copy's vif-route-qubes isn't the networking thread's v3.

   The cause was the project's own kernel patch 0007. It makes the network backend wait until the network script reports back. The wait was on, but the script installed on that copy never reported back. The kernel package built half an hour earlier (26.7_2) would have caused the same stall, because it switched the wait on unconditionally. The packaging session changed the package (26.7_3) to switch the wait on only when the installed script is one that reports back.

5. **Round 8** tested both combinations. Round A turned the wait off and was expected to pass traffic. Round B used the networking session's newer script (v4) with the wait on. The result:

> [Round 8] result [...]: vif-route-qubes v4 [...] plus hotplug_wait=1 is the working pair under PVH. The client vif connected, and gateway, upstream and TCP 80 all passed. Round A (hotplug_wait=0) got hotplug-status error, because v4 refuses without hotplug_wait, as designed.

   The expectation for round A, set before the networking session had explained the design, was wrong. The newer script deliberately refuses to work without the wait, so the two must always go together.

## 3. A safety rule before shipping

6. The same message set the rule that shaped the released design:

> SAFETY, which matters more than anything else here: [the owner's live OPNsense network qube] is a live net qube on the stock HVM kernel, and it will get the OPNsense agent package. If v4 became active there without hotplug_wait=1, it would refuse every client vif and cut the network off. So:
> - Ship v4 and the devd hook inactive [...].
> - `qubes-opn-kernel enable` installs them [...], keeping a backup of whatever was there, and sets hotplug_wait=1. `disable` or delete puts the backups back and sets hotplug_wait=0.
> - Installing or upgrading the agent or kernel package must never replace /etc/xen/scripts/vif-route-qubes or the devd hook on a qube where enable wasn't run.

   The session built that as kernel package 26.7_4 and agent 0.1.3.10. Rounds 9 to 11 then repeated the network test using the packages instead of hand-installed files.

## 4. A later fix, found during a review

7. A security review asked for several changes. Some of them came as code written by another session, which the packaging session folded in. Reporting back, it named a gap it had left in that code:

> **Gap I left in their code (low):** if `qubes-opn-netvm disable` runs on a live qube whose kernel has hotplug wait on, the old script comes back at once. New client network links then hang until the qube restarts. My version deferred this to the next boot; I suggest they do the same.

   The coordinating session answered:

> The disable gap is ours now. Make `qubes-opn-netvm disable` defer to the boot hook, the same way enable does. On a live qube whose running kernel has the wait on, disable only stages the change [...]. The live v4 script stays in place until that boot, so client vifs keep working. [...]
> - Build it as OPNsense 0.1.3.12, not as a rebuild of 0.1.3.11, so the hashes don't collide with the jobs already queued. [...]
> - Re-run [five builder test suites]. Add the case: on a live qube with the wait on, disable leaves v4 live until the boot hook, and the boot hook then restores the original.

8. The session's report, five minutes later, including a mistake in its own test:

> - `[the network-switch test]` passes 10/0. The three new cases are: disable with the wait on stages and keeps v4 live; the next boot restores the original; disable without the wait restores at once.
> - My first run failed one case because the test hadn't turned the wait back on before the live-enable check. The code was fine; I fixed the test.
> - The other reruns all pass: [four suites] 42/0, 9/0, 7/0 and 12/0, and the kernel package test 12/0 against the new netvm script.

   Round 11, now with agent 0.1.3.12, passed on the test laptop (3 of 3 checks).

## 5. What shipped

The released `qubes-opn-netvm` carries this history in its own comments:

```sh
disable)
	# 0.1.3.12 (follow-up): on a live qube whose RUNNING kernel has the wait on, the original script would make every
	# new client vif hang (it never writes hotplug-status) until the restart: disable then only stages (block out, switch
	# off) and leaves v4 live; 40-qubes-netvm (boot) puts the original back once the booted kernel has no wait. [...]
```

and the package still ships the network script inactive, switched on only by `enable`.

## 6. What the record does not show

1. The test commits for rounds 6 to 11 were made on a branch that, until 18 December, existed only in the working copy of the machine that made them. They are kept now, but they are not public.
2. The bench results arrived as summaries written by the coordinating session. The raw bench logs are not quoted here.
3. Who decided the safety rule in section 3, the owner or the coordinating session, is not shown in the record we quoted.

## 7. What this example shows

1. Each failure was read, a cause was named, and the next round tested exactly that.
2. Wrong guesses are on the record: the round A expectation, and the AI's own test mistake in section 4.
3. A safety rule protecting a live network qube came before the design was shipped.
4. A gap the AI spotted in another session's code was flagged, not silently changed, and was then fixed with tests.
