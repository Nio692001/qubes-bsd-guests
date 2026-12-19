# Example 3: the release scrub (agent 0.1.6.17 and the kernel)

**What it is.** Before the first public package, the agent package had to lose everything that belonged to the private build lab:
1. a lab package-signing key;
2. "lab" wording in the package description;
3. build-machine names in script comments;
4. build-machine paths inside compiled files.

**Who did what.** The task came from the coordinating session while the first public release was being prepared. Claude Opus 5.5 in the packaging session (Claude Code) did the work. A decision the AI could not make went back to the owner's side.

## 1. The task (14 December, about 19:45 UTC)

The coordinating session's instructions, as later carried in the session's own summary:

> B) Agent 0.1.6.17 release scrub on a new branch [...]:
> - remove the shipped lab public key and its @exec/@unexec lines; ship NO key file and no repo config naming a key (option a);
> - make share/examples/qubes/pkg-repo.conf generic, with placeholders and a pointer to the tester guide;
> - make +DESC, COMMENT and MAINTAINER neutral (no "(lab)", no "Lab build", no lab machine or builder names);
> - scrub lab machine and qube names from the comments in [four scripts];
> - add a build-pkg leak guard. It fails on [lab name patterns], on the lab pubkey base64, and on those strings in COMMENT/+DESC/maintainer. Run it with 0.1.6.16 as the failing control;

## 2. The guard found more than the task named

The session wrote `leak-guard.sh` and ran it first against the previous package as a control. As intended, that run failed. Then it ran the guard on the new package. That also failed, and the reason was not on the task list. The compiled programs still contained the build machine's source paths, which the compiler embeds for debug information and error messages:

```
== libexec/qubes/qrexec-agent
   1 [build-dir]/agents
   1 [build-dir]/agents/compat/strchrnul.c
   2 [build-dir]/agents/qubes-core-qrexec/agent/qrexec-agent.c
```

Stripping debug information removed most of these, but not all. The session posted this progress update:

> ✓ Leak guard written; 0.1.6.16 control fails as expected
> ✱ Guard finds [build-dir] paths in agent binaries: fixing

The fix replaced the leftover path prefix in place with a neutral one of the same length, so no code or offsets changed. The build recipe explains it in a comment.

## 3. Where the AI stopped and asked

The same guard failed on the kernel package. Unlike the agent binaries, the kernel could not be patched after the fact, so the session asked instead of choosing:

> I need a decision on the kernel repack (C). The leak guard can't pass while bsd.xen stays at [kernel hash].
>
> The kernel binary carries the build host and its paths. `sysctl kern.version` and dmesg show this on every qube [...]. The binary also holds hundreds of [build-dir] source-file strings.
>
> So "bsd.xen unchanged" and "guard passes" can't both hold. Options: [...]

The answer was a rebuild. The next kernel, 8.0.35.11, was built from the same sources, errata and patch series, with neutral paths, and the guard was run on both kernels:

```
OpenBSD 8.0 (GENERIC.MP) #0: Mon Dec 14 20:02:46 UTC 2026
    build@build:/usr/src/sys/arch/amd64/compile/GENERIC.MP
lab strings: 0
LEAK-GUARD OK qubes-vm-kernel-xen-8.0.35.11.tgz (7 files searched)
LEAK-GUARD FAIL qubes-vm-kernel-xen-8.0.35.10.tgz 9 hit(s)
```

## 4. Tests after the scrub

The package's builder tests were run again afterwards: `TEST-PKG: 67 pass, 0 fail`, and the network unit tests (uplink secret 12/0, Wi-Fi MAC secret 8/0, proxy ARP 18/0, gateway ARP 12/0). The published build recipe (`build-pkg.sh`) refuses to build without the guard, but the guard script itself is not yet in the public tree. That gap will be closed in the next drop.

## 5. What this example shows

1. The AI built the check before doing the clean-up, and proved the check could fail.
2. The check found a problem nobody had listed.
3. Where two requirements clashed, the AI stopped and asked instead of quietly choosing.
4. This scrub step is also the reason the development history isn't published as it stands: the private records still contain what was scrubbed from the release.
