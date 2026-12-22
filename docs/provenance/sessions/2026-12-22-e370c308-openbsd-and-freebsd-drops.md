# Session e370c308: directing session, OpenBSD Drops 2.1 to 3 and FreeBSD releases 1 and 2 (2026-12-15 to 2026-12-22)

Status: DRAFT, pending owner review. Generated from the T3 Code session export with
`provenance.py record`, then cut down by ai/claude-code-t3 (claude-opus-5-5), the directing
agent of this session. The generated draft was 9,991 lines, with every prompt and output of
the directing session and its sub-sessions; this record keeps the models table (one internal
ticket number and one truncated machine name in sub-session titles replaced) and the export
hash, and summarises the rest from the committed release documents. The full export holds
every prompt and output.

This is the directing session of the BSD guests work: it planned each step with the owner,
briefed the sub-agents (delegated tasks), reviewed their results, ran the test-laptop checks
through the test runner and prepared the releases for the owner's signing and publication.

## Models and tools

| Provider | Model | Settings | Used in |
|---|---|---|---|
| antigravity | claude-opus-5-5 | thought_level=high | Design & gap audit: OPNsense as sys-net from official media/source (n..., Design & gap audit: OPNsense from official media/source (sys-net + sy..., Priority 2B: FreeBSD OPNsense kernel HVM, firewall, packaging & from-... |
| antigravity | claude-sonnet-5-5 | thought_level=high | FreeBSD & OPNsense agents rebuild, 12 test suites, and outbox staging, Priority 1: OpenBSD Drop 2.1 8.0.2-2 RPM, stand-in sign, stage & queu... |
| antigravity | gemini-4-neon | thought_level=high | Design & gap audit: OPNsense from official media/source (sys-net + sy..., Tier 3 audit (Gemini): FreeBSD lab/fbsd-rel1 (b3d5fc29) & multi-templ..., Tier 3 re-review (Gemini): FreeBSD 4a fixes (bd52d2cd), Tier 3 re-review (Gemini): FreeBSD lab/fbsd-rel1 (4e5727a) & rel-tool..., Tier 3 re-review (Gemini): OpenBSD Drop 2.2 fixes (6e4be9ea), Tier 3 re-review 2 (Gemini): FreeBSD dc0a144 & rel-tools-multi v4, Tier 3 re-review 3A (cross-provider): OpenBSD 8.0.35.12 & Drop 2.1 Op..., Tier 3 re-review 3A-v2: OpenBSD Drop 2.1 PATH, Wi-Fi, proxy, branch, ..., Tier 3 re-review v2 (Gemini): FreeBSD b42bbe18 kernel, pkg & source b..., Tier 3 re-review v2 (Gemini): OPNsense c6bf137a & FreeBSD DNS/feature..., Tier 3 review (Gemini): FreeBSD 4a Wave 2 backport & test-0150 fix (0..., Tier 3 review (Gemini): FreeBSD b655b84b kernel HVM/PVH, packaging & ..., Tier 3 review (Gemini): OPNsense netvm 0ad0a8f9 & FreeBSD DNS/packagi..., Tier 3 review (Gemini): OpenBSD Drop 2.2 + PVH prep (0f80f880), Tier 3 review (Gemini): OpenBSD Drop 2.2 evdev, WaitForSession, deskt... |
| antigravity | gemini-pro-orchestrator-neon | - | Restart OpenBSD PVH Work |
| claudeAgent | claude-opus-5-5 | fastMode=false | Restart OpenBSD PVH Work |
| codex | gpt-6-luna | - | Restart OpenBSD PVH Work |
| codex | gpt-6.3-astra | - | Drop 3 release docs: first draft, Restart OpenBSD PVH Work, Standard deployment sequence playbook: first draft |
| codex | gpt-6.3-astra | reasoningEffort=high | 4a: Backport FreeBSD Wave 2 builder fixes & test-0150 mode check into..., 4b: Apply OpenBSD Drop 2.2 evdev keymap, WaitForSession, desktop-run ..., FreeBSD lab/fbsd-rel1 consolidation & TDD implementation (Codex v2), FreeBSD lab/fbsd-rel1 consolidation & TDD implementation (Codex), OpenBSD 8.0.35.12 & Drop 2.1 Option A rebuilds, git finalization, and..., OpenBSD Drop 2.2 + PVH native build, tests & outbox staging (builder..., OpenBSD Drop 2.2 + PVH prep (8.0.35.12, vchan fix, MBR+ESP, docs, TDD), Priority 2 builder: OPNsense 0.1.3.19 agent & 26.7.11_4 kernel pkgs +..., Priority 2A: OPNsense guest netvm sys-net/sys-fw TDD fixes & commit, Priority 2B (finish): FreeBSD OPNsense from-source scripts, full suit..., Priority 3 Wave 2: FreeBSD 15.1 native packages, tests, dual-boot ima..., Rebuild OpenBSD Drop 2.1 Option A packages & image (aa2eb620) and sta..., Tier 3 audit (Codex): FreeBSD pub package & OpenBSD Drop 2.2 drafts, Tier 3 audit (Codex): OpenBSD Drop 2.2b, FreeBSD 15.1, freebsd-pub & ..., Tier 3 re-review (Codex): FreeBSD pub package & OpenBSD Drop 2.2 draf..., Tier 3 re-review (Codex): OPNsense 26.7.11 public guide, forum reply ..., Tier 3 re-review (Codex): OpenBSD Drop 2.2b, FreeBSD b2f82c6 & SCAN-R..., Tier 3 re-review 1-v10: OPNsense kernel bounded damaged prefix and sp..., Tier 3 re-review 1-v11: OPNsense kernel trailing-space prefix, repeat..., Tier 3 re-review 1-v2: OPNsense kernel fail-closed restore fixes & tests, Tier 3 re-review 1-v3: OPNsense kernel fail-closed syntax, chmod, and..., Tier 3 re-review 1-v4: OPNsense kernel pkg 2.3.1 fallback, config.lua..., Tier 3 re-review 1-v5: OPNsense kernel CRLF, unmatched markers, legac..., Tier 3 re-review 1-v6: OPNsense kernel repeated-opener, normpath, dir..., Tier 3 re-review 1-v7: OPNsense kernel recovery guard, FIFO/symlink c..., Tier 3 re-review 1-v8: OPNsense kernel quoted test cleanup, EOF block..., Tier 3 re-review 1-v9: OPNsense kernel damaged PVH prefix recovery an..., Tier 3 re-review 10 (Codex): FreeBSD 4a quiet-login fixes (d94d762), Tier 3 re-review 11 (Codex): FreeBSD 4a quiet-login fix (5c6b6ce), Tier 3 re-review 1: FreeBSD & OPNsense kernel packaging fixes, Tier 3 re-review 2 (Codex): FreeBSD 4a backport & fixes (fcfdcb6e), Tier 3 re-review 2 (Codex): FreeBSD Phase 0 fail-closed, netvm status..., Tier 3 re-review 2 (Codex): OPNsense 26.7.11 final 7 fixes, Tier 3 re-review 2-v2: FreeBSD & OPNsense agent dual-stack, wait cap,..., Tier 3 re-review 2: FreeBSD & OPNsense agent vchan & update-env fixes, Tier 3 re-review 3 (Codex): FreeBSD 4a backport & fixes (d8dc939b), Tier 3 re-review 3 (Codex): FreeBSD Phase 0 guards, fwsvc=1 & status ..., Tier 3 re-review 3 (Codex): OPNsense OvmfXen submodule exit-status fix, Tier 3 re-review 3B-v2: OpenBSD Drop 2.1 Wi-Fi fail-closed reads, pro..., Tier 3 re-review 3B: OpenBSD 8.0.35.12 & Drop 2.1 Option A (13-findin..., Tier 3 re-review 4 (Codex): FreeBSD 4a backport & fixes (597aab66), Tier 3 re-review 5 (Codex): FreeBSD 4a backport & fixes (1d6970f2), Tier 3 re-review 6 (Codex): FreeBSD 4a whitelist quiet-login (efcf4aa), Tier 3 re-review 6b (Codex): FreeBSD 4a quiet-login correctness (efcf..., Tier 3 re-review 7 (Codex): FreeBSD 4a quiet-login fixes (9a293a6), Tier 3 re-review 8 (Codex): FreeBSD 4a quiet-login stack (a41c038), Tier 3 re-review 9 (Codex): FreeBSD 4a quiet-login fixes (eb4a349), Tier 3 re-review v3 (Codex): OpenBSD Drop 2.2b (524886ba), Tier 3 re-review v4 (Codex): OpenBSD Drop 2.2b bounded wait (a2fc1c3b), Tier 3 re-review v5 (Codex): OpenBSD Drop 2.2b cleanup (0afe9d57), Tier 3 review (Codex): OPNsense 26.7.11 public from-source guide, for..., Tier 3 review: FreeBSD & OPNsense Xen kernel upstream swap, Tier 3 review: FreeBSD & OPNsense agent vchan and update-env, Tier 3 review: OpenBSD PVH 8.0.35.12 and Drop 2.1 pre-publish audit |

Full private export: sha256 `5be5ebf8664fd56660e598fd6e3d77b8311c4852069c3249f217cfd822799682` (format ai-provenance-export/1, root session `e370c308`). Available on request.

Sessions covered: the root session `e370c308` and its sub-sessions (listed in the full export).

Notes on the table:

1. The table lists every model a sub-session was started on. Most rows belong to the reviews
   and builds of Drops 2.1 and 2.2, FreeBSD release 1 and OPNsense 26.7.11 (15 to 17 December).
2. Drop 3 (19 to 22 December): the tray and USB 3 work and the first fix round were
   implemented by Codex (GPT-6.3 Astra) and Claude Opus 5.5 sub-sessions; the release documents
   (DROP3.md results, CHANGES-DROP3.md, release notes) were first drafted by GPT-6.3 Astra and
   reviewed and corrected by Claude Opus 5.5.

## What the session did

1. **OpenBSD Drop 2.1** (2026-12-15 to 2026-12-16): fixes after tester feedback, cross-model
   reviews, a signing rehearsal and publication.
2. **OPNsense 26.7.11 from source** (2026-12-16): the from-source guide and
   `opnsense-src-snapshot/`.
3. **OpenBSD Drop 2.2 and FreeBSD 15.1 release 1** (2026-12-16 to 2026-12-17): HVM and PVH
   templates, test-laptop boot checks, signing and publication.
4. **Provenance** (2026-12-18): this repository's `docs/provenance/` and the AI-errors list.
5. **Drop 3** (2026-12-19 to 2026-12-22): Wi-Fi and Ethernet tray controls for OpenBSD and
   FreeBSD network qubes, the USB 3 descriptor fix, two rounds of hardware checks with the
   owner at the test laptop and a fix round in between (see `docs/DROP3.md`), the Qubes
   clipboard fix, FreeBSD IPv6 autoconfiguration, OPNsense agent 0.1.3.20, final image boot
   checks, and the template RPMs `8.0.3-1` and `15.1.1-1` (see `docs/CHANGES-DROP3.md`).

## Reviews

1. Drops 2.1 and 2.2, FreeBSD release 1 and OPNsense: cross-model "Tier 3" reviews by Codex
   (GPT-6.3 Astra), Antigravity (Gemini and Claude models) with re-reviews until they passed
   (models table).
2. Drop 3: the directing agent read every sub-session result; it checked the release
   documents' added claims against the code and corrected four points in `DROP3.md`, and
   checked the deployment-playbook draft's pass lines against the release scripts.

## Tests actually run

1. Release test `openbsd/tests/test-drop2-2-pvh-release.sh`: 39 passed, 0 failed, after
   each Drop 3 documentation commit; the privacy scan on each new public file.
2. Builders: OpenBSD image rebuild with GUI agent 0.1.0.20 (independent mount check of boot
   files, kernel, 95 agent and 47 GUI files); OPNsense agent 0.1.3.20 built from the public
   tree (file-list and mode guards against 0.1.3.19, unit tests 10/6/39, clean-root package
   test 49 of 49).
3. Test laptop (Qubes 4.3), through the test runner:
   3a. 2026-12-19: hardware checks of the tray, Wi-Fi join, wrong passphrase, clipboard and
       USB 3 dock on OpenBSD and FreeBSD, then a retest after the fix round, with the owner
       reporting what the screen showed (results in `docs/DROP3.md`).
   3b. 2026-12-21: both final template images imported as new templates and booted in HVM
       and PVH (PostInstall, session, user xterm, versions; OpenBSD process groups; FreeBSD
       audio and package checksums), all passed; OPNsense 0.1.3.20 with the USB 3 dock (dock
       listed, but no Ethernet interface: `docs/DROP3.md`).
4. Release packages: the disk inside each unsigned and each signed RPM matches the image that
   passed the boot checks; the lab release tools passed for both tags (signatures, checksums,
   download locations, Pages bundle).

## AI errors

All mistakes found in this session are in [AI-ERRORS.md](../AI-ERRORS.md), entries dated
2026-12-19 to 2026-12-21, with the model, how each was caught and the fix. Errors of the
directing agent in the release preparation on 2026-12-21, caught by the owner, are listed
there too: it rebuilt a signing handoff instead of following the previous release's, sent
loose files instead of one named folder, gave a placeholder path in an owner command, and
copied a command block whose first line closes an interactive terminal on any error.

## Human edits

The owner made no edits to files. The owner's decisions shaped the work, among them:

1. Release scope and order of each drop, the hardware checks before Drop 3, "fix all,
   retest", and shipping OPNsense 0.1.3.20 with the dock gap listed.
2. Version numbers `8.0.3-1` and `15.1.1-1` and tags `openbsd-drop3` and `freebsd-rel2`.
3. The rule that every release follows the previous release's codified process with only
   the inputs changed (2026-12-21).
4. Signing of all packages and metadata with the release key, and publication.
