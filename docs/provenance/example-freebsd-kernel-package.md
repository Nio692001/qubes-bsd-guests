# Example 1: the FreeBSD kernel package (qubes-vm-kernel-xen)

**What it is.** A package that installs the FreeBSD template's Xen kernel (FreeBSD 15.1 plus the patch series) and keeps the kernel it replaces as a fallback, so a bad update can be rolled back. Its recipe and tests are in release 1 under `freebsd-src-snapshot/pkg/qubes-vm-kernel-xen/`.

**Who did what.** Claude Opus 5.5, in a "packaging" working session (Claude Code, `auto` mode), proposed the package, built it and wrote its tests. The coordinating Claude session approved it with conditions and later passed on a defect found on OpenBSD. Another working session (networking) had built the kernel being packaged.

## 1. The proposal (14 December, 06:14 UTC)

Until then, a new FreeBSD kernel meant a new template image. The packaging session proposed a package instead:

> **Proposal for 286a227b:** ship it as a pkg, **qubes-vm-kernel-xen 15.1.0.1**, the FreeBSD counterpart of the OpenBSD kernel package.
> - **What the package does:**
>   - installs /boot/kernel.qubes/kernel;
>   - before overwriting, copies the running kernel to /boot/kernel.qubes.prev/kernel, so the loader can fall back to it;
>   - adds share/qubes/kernel/BUILD.txt and SERIES, naming releng/15.1 and patches 0001-0004 and 0006-0012 with their hashes.
> [...]
> Say if you want this.

## 2. Approved, with conditions

The coordinating session's answer, quoted as received:

> Approved: ship 286a227b as pkg qubes-vm-kernel-xen-15.1.0.1, as you proposed. Two conditions:
> (1) It must refuse to install on OPNsense, which has its own kernel package: check the ABI or flavor in pre-install.
> (2) Its deinstall must restore kernel.qubes.prev, the way the OPNsense kernel's disable was fixed. Test this.
> Build it from the series reproducibly, from a recipe like the OpenBSD one, not the loose binary. Record whether the result matches 286a227b in code [...].

## 3. The build: reproducible, bit for bit (07:26 UTC)

The session's report:

> **Reproducible build, bit for bit:** recipe kern-15.1.0.1.sh builds from the signed src.txz (cf5762da, matching the signed ISO MANIFEST) plus [the development branch]'s series (11 patches, hashes in SERIES), GENERIC, in a swap md. Result: kernel **286a227b**, byte-identical to networking's 286a227b, so no function-level comparison was needed.
> - **Two issues fixed while getting there:**
>   - [the build machine's source tree] is not pristine. It already has old patches in place (gntdev.c carries a pre-swap fix), so series 0001 would not apply there. The recipe uses src.txz.
>   - Building in the kernel directory outside buildkernel leaves SRCTOP empty [...]. The recipe passes SRCTOP now.

The package test, run on the FreeBSD build machine, covered both conditions:

```
PASS A: installed over the image's kernel, image's kept as prev (9721bbf1)
PASS A: the image's modules in kernel.qubes untouched
PASS A: modes 555 kernel, 444 SERIES
PASS B: upgraded to 15.1.0.2, prev = 15.1.0.1's (286a227b)
PASS C: deinstalled, kernel.qubes/kernel = prev again (286a227b)
PASS C: package and its files gone
PASS C: loader.conf untouched
PASS D: refused on OPNsense, nothing touched [...]
PASS E: fresh install, no prev made
PASS E: deinstall without prev says so
TEST-KERN-PKG: 11 pass, 0 fail
```

## 4. Never shipped, and a defect carried across (08:45 UTC)

Two hours later, the coordinating session sent two points:

> (a) FreeBSD kernel package 15.1.0.1 is gate-only and will never ship: its series still has 0007 v1, and the integrator is building 15.1.0.2 [...]. Don't cut or catalogue 15.1.0.1 for Salt. (b) Check the FreeBSD kernel package's install script for the same defect we found on OpenBSD, where two kernel updates without a restart leave .prev on a never-booted kernel [...]. If it's affected, fix it [...] so 15.1.0.2 carries the fix, add a builder unit test, and tell me the commit.

The OpenBSD defect had come to light on the test bench that morning: after two kernel updates with no restart in between, the "previous" kernel kept for rollback was one the qube had never booted. The FreeBSD package had the same flaw. The session reasoned that a file's change time (`ctime`) can't be set back by any program, so comparing it with the boot time shows whether the installed kernel is still the one that booted. It fixed the install script that way, recording the boot time alongside the kept kernel:

```diff
-k="\$R/boot/kernel.qubes/kernel"
+k="\$R/boot/kernel.qubes/kernel"; pd="\$R/boot/kernel.qubes.prev"
+# prev is the kernel this qube BOOTED: kernel.qubes is that kernel only if it has not been written since this boot (ctime,
+# which nothing can set back); BOOTTIME in the prev directory says which boot's kernel prev holds. Two updates without a
+# restart keep the first one's prev (the OpenBSD package left prev on a never-booted kernel that way, 2026-12-14).
```

Three new test cases joined the eleven:

```
PASS F: two updates without a restart: prev is still the booted image kernel (9462b7cd)
PASS G: after a restart the next update keeps the kernel that ran (15.1.0.2, f2702b81)
PASS H: neither is the booted kernel: no error, prev = the replaced kernel, no BOOTTIME claimed
TEST-KERN-PKG: 15 pass, 0 fail
```

## 5. What shipped

1. The version proposed here, 15.1.0.1, was never released. Its bench test stopped at the start on an unrelated template problem and was then dropped along with the version.
2. The recipe, the refusal on OPNsense, the restore on removal and the boot-time fix all carried forward. The install script in release 1 has the same checks, slightly refined later (for example, the boot-time match was tightened).

## 6. What this example shows

1. The AI proposed a design and asked before building it. Conditions were added before approval.
2. "Reproducible" was checked, not assumed: the kernel rebuilt from the signed sources and the patch series came out byte-identical.
3. A defect found in one operating system was checked for, and fixed, in another, with a test for the exact failing case.
