# How the FreeBSD and OPNsense guests were built: tools, record and sources

This covers FreeBSD 15.1 tester release 1 and the OPNsense 26.7.11 from-source guide and snapshot. It answers the same four questions as the OpenBSD account: which tools, models and settings were used; whether the prompts and AI outputs can be seen; whether the commit history is a full record; and what source material the work relied on.

## 1. What is published and what is not, and why

1. The public repository holds release snapshots. FreeBSD release 1 and the OPNsense from-source snapshot were each published as one commit, built from private development histories.
2. The private histories and the AI session records are not published in full. They contain internal privacy and security information: the names and layout of the build and test machines, test-bench logs and internal tracker references. Removing all of it from hundreds of commits and hundreds of megabytes of session logs would take a great deal of work and risk missing something, for little benefit to a reviewer. So we offer this account, two worked examples taken from the real records, and more examples on request.
3. Nothing in this document is invented or rewritten after the fact. Excerpts are quoted word for word, shortened where marked [...], with internal names replaced by a description in square brackets.

## 2. Tools, models and settings

The FreeBSD and OPNsense work ran in the same workspace and at the same time as the OpenBSD work, so the tools are the same.

1. **Up to 6 December 2026.** Work was done mostly in claude.ai project chats (Claude by Anthropic). Only 3 development commits come from this period: 2 for FreeBSD (one with a co-author line naming Claude Opus 5.5, one with none) and 1 for OPNsense (Claude Opus 5.5). The chat records do not name the model.
2. **7 to 14 December 2026.** Work was done with Claude Code inside the Claude desktop app (version 2.1.330), in the same organisation as for OpenBSD: a coordinating Claude session passed tasks to separate working sessions (packaging, networking, kernel and others) and relayed the owner's decisions; a further session ran the jobs on the test laptop. Every AI reply in these records names its model: Claude Opus 5.5 wrote almost all of it, with Claude Fable 5.2 and Claude Haiku 5.5 used occasionally.
   2a. FreeBSD: 273 development commits; 265 carry a co-author line naming Claude Opus 5.5, 5 Claude Fable 5.2, and 3 none.
   2b. OPNsense: 41 development commits, all with a line naming Claude Opus 5.5.
   2c. The tool adds that line itself, from the session's main model, so it does not show which model wrote a particular change; the session records do.
   2d. Permission settings and machine access were as described in the OpenBSD account: Claude Code's `default`, `acceptEdits` or `auto` mode, commands on separate FreeBSD and OPNsense build machines and a test laptop through narrow command tools, and no access to the owner's Qubes OS administration domain (dom0).
3. **15 to 17 December 2026** (preparing the releases). Work moved to another agent workspace that runs Claude Code, OpenAI Codex and Google Antigravity side by side. FreeBSD has 38 development commits from these days and OPNsense 3. None carries a co-author line. They are recorded as Antigravity (15 FreeBSD, 1 OPNsense), Codex (3 FreeBSD, 1 OPNsense), or under a workspace identity that does not name the agent (20 FreeBSD, 1 OPNsense). The Codex records that survive name the models gpt-6.3-astra and gpt-6-luna. The Antigravity model is not recorded, and no Antigravity session records survive.
4. The security review so far was also done by AI. No independent human security audit has been done yet.

## 3. Is the commit history a full record?

1. **The development history:** FreeBSD 313 commits and OPNsense 45, all preserved.
   1a. Of the 273 FreeBSD commits from 7 to 14 December, 264 appear in a session within three hours of being made. For OPNsense it is 38 of 41.
   1b. For 15 to 17 December the record is thin: 6 of 38 FreeBSD commits and 1 of 3 OPNsense commits appear in a surviving session, all of them Codex sessions.
   1c. The 3 earlier commits are covered by chat summaries only.
2. **Release preparation was done outside git.** Unlike OpenBSD, the scrubbed release trees were assembled in plain folders and published as single commits, with no commit history of the preparation step. The published scan reports (`docs/SCAN-REPORT-FREEBSD.md`, `docs/SCAN-REPORT-OPNSENSE.md`) are its record: they name the development commits each snapshot was derived from and list what was changed or left out.
3. **The public files against those commits:**
   3a. FreeBSD release 1, 147 files: 119 match the named source commit exactly or once comments are removed, 1 matches a file elsewhere in the history, and 25 were adapted for release (pins, build and packaging scripts, tests), as the scan report lists.
   3b. OPNsense, 132 files: 107 match the two named source commits (one OPNsense, one FreeBSD) and 23 were adapted.
   3c. In each, two files have no development history: the from-source guide and the firmware build script `ovmfxen/build-ovmfxen.sh`, both written during release preparation.
4. **What the history does not show:** proposals that were turned down, drafts that were never saved, and discussion in the coordinating chat. Where the session records survive, they fill much of that gap.

## 4. Source material

1. **FreeBSD:** the FreeBSD 15.1-RELEASE sources (`src.txz`), checked against the release's signed checksum and manifest files, which are pinned in `freebsd-src-snapshot/pins/files/`.
2. **OPNsense:** the OPNsense 26.7 release images, checked against OPNsense's signed checksums and public key (`opnsense-src-snapshot/pins/opnsense-26.7-image/`), and the OPNsense 26.7.11 kernel sources at the pinned revision.
3. **Xen kernel fixes.** Most of the kernel patch series is upstream FreeBSD work. Patches 0001-0004, 0006, 0010 and 0011 are fixes that landed in FreeBSD main; 0008 and 0009 are Roger Pau Monné's grant-device fixes. Patches 0007 (netback waits for the network script) and 0012 (disk discard for TRIM) are this project's own. The series file names each one.
4. **Qubes OS sources** the agents are ported from, at the versions pinned in `pins/`, and Xen's public interface (the Xen 4.21 source signature is pinned).
5. **Firmware for PVH mode:** EDK2 (OvmfXen), tag `edk2-stable202608`, built unpatched by `ovmfxen/build-ovmfxen.sh` (`pins/ovmfxen.pin`).

## 5. Worked examples

1. [Example 1: the FreeBSD kernel package](example-freebsd-kernel-package.md). A proposal, conditions set before approval, a bit-for-bit reproducible build, and a defect found on OpenBSD carried across.
2. [Example 2: OPNsense as a PVH network qube](example-opnsense-pvh.md). Six bench rounds, each failure read and fixed, then a safety rule and a later fix found during review.
