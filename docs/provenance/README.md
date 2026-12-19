# How the OpenBSD template was built: tools, record and sources

Written 18 December 2026, for OpenBSD Drop 2.2. It covers the OpenBSD work; FreeBSD and OPNsense have their own account in [freebsd-opnsense.md](freebsd-opnsense.md).

This answers four questions a reviewer asked: which tools, models and settings were used; whether the prompts and AI outputs can be seen; whether the commit history is a full record; and what source material the work relied on.

## 1. What is published and what is not, and why

1. The public repository holds release snapshots: each tester drop is one commit, built from a private development history.
2. The private history and the AI session records are not published in full. They contain internal privacy and security information: the names and layout of the build and test machines, test-bench logs, and in a few places real network details from the test site. Removing all of it from hundreds of commits and hundreds of megabytes of session logs would take a great deal of work and risk missing something, for little benefit to a reviewer. So we offer this account, three worked examples taken from the real records, and more examples on request.
3. Nothing in this document is invented or rewritten after the fact. Excerpts are quoted word for word, shortened where marked [...], with internal names replaced by a description in square brackets.

## 2. Tools, models and settings

1. **21 November to 6 December 2026.** Work was done mostly in claude.ai project chats (Claude by Anthropic). 11 development commits come from this period. The chat records do not name the model. The commits carry co-author lines naming Claude Opus 5.5 (8 commits) and Claude Fable 5.2 (2 commits); one has no such line.
2. **7 to 14 December 2026.** Work was done with Claude Code inside the Claude desktop app (version 2.1.330). Every AI reply in these records names its model: Claude Opus 5.5 wrote almost all of it, Claude Fable 5.2 a small part (343 replies), and Claude Haiku 5.5 ran 27 background tasks. 248 development commits come from this period, all with a co-author line naming Claude Opus 5.5. The tool adds that line itself, from the session's main model, so it does not show which model wrote a particular change; the session records do.
   2a. **How the sessions were organised.** The owner worked with one coordinating Claude session. It passed tasks to separate working sessions (networking, packaging, kernel, GUI and others) and relayed the owner's own messages word for word. The owner's decisions were taken on decision cards (a question plus fixed answers) in the coordinating chat.
   2b. **Permission settings.** Sessions ran in Claude Code's `default` (asks before acting), `acceptEdits` (may edit files without asking) or `auto` mode (actions checked by an automatic safety classifier). The two sessions that did most of the OpenBSD work ran in `auto` mode. The classifier did refuse actions; Example 2 shows one.
   2c. **Machines.** The AI ran commands on separate OpenBSD and FreeBSD build machines and on a test laptop running Qubes OS, each through a narrow command tool. It had no access to the owner's own Qubes OS administration domain (dom0).
3. **15 to 17 December 2026** (preparing Drop 2.2). Work moved to another agent workspace that runs Claude Code, OpenAI Codex and Google Antigravity side by side. The 8 commits that assembled Drop 2.2 were made by Codex (2) and Antigravity (6). The Codex records that survive name the models gpt-6.3-astra and gpt-6-luna. The Antigravity model is not recorded.
4. The security review so far was also done by AI. No independent human security audit has been done yet.

## 3. Is the commit history a full record?

1. **The development history, 21 November to 14 December:** 259 commits, all preserved.
   1a. Of 240 commits from 7 to 14 December checked against the session records, 227 appear in a session within three hours of being made. For the other 13, the records may not show the commit ID near the time (one of them, checked by hand, does appear in its session), a script may have made them, or the session is missing from the export.
   1b. The 11 earlier commits are covered by chat summaries only.
2. **What the history does not show:** proposals the AI made that were turned down, drafts that were never saved, and discussion in the coordinating chat. Where the session records survive, they fill much of that gap.
3. **The public repository:** six release commits. Of the 188 OpenBSD files in Drop 2.2:
   3a. 132 match a file in the development history (exactly, or once comments are removed).
   3b. All 31 kernel patches carry the same code as the development patch set.
   3c. The rest come through the release-packaging branches.

## 4. Source material

1. OpenBSD 8.0 sources and install sets, checked against OpenBSD's signatures. All kernel changes are patches on top of those sources and errata, listed in `openbsd/kernel-patches/SERIES`.
2. The Qubes OS sources the agents are ported from, at the versions pinned in `openbsd/pins/`.
3. Xen public headers and interface documents.
4. unman's OpenBSD template was **not** used or inspected. It was kept untouched as a reference, and a planned side-by-side comparison has not been run. One early chat (19 November) probably read unman's notes page on OpenBSD as a network qube. The record shows the link and a summary, but not whether the page was opened.

## 5. Worked examples

1. [Example 1: the uplink privacy scripts](example-1-uplink.md). A feature written, tested and then fixed when a later check showed a leak.
2. [Example 2: the Wi-Fi key helper](example-2-wifi-key.md). Code that handles a secret, and a test that proves it can catch the leak it is meant to catch.
3. [Example 3: the release scrub](example-3-release-scrub.md). Cleaning a package for release, where the AI's own check found leftovers in compiled files and it stopped to ask.

## 6. From 18 December 2026: recorded as it happens

Sections 1 to 5 reconstruct the earlier work from the records that survive. From 18 December
2026 the record is kept while the work is done, in the same way across this project and its
sister projects:

1. **Real commits.** Changes reach this repository as the actual development commits, not as one
   snapshot per drop. This replaces section 1, item 1, for new work.
2. **The model on every commit.** Each AI commit carries `AI-Model`, `AI-Harness` and
   `AI-Session` trailers. They are filled in automatically from the agent workspace's own record,
   not typed by the agent. A commit made by hand says `AI-Model: none (human)`. Run
   `git log --format='%h %s%n%(trailers)'` to see them.
3. **Session records** in [sessions/](sessions/): models, settings, prompts, main outputs,
   reviews, tests actually run, AI errors and the owner's edits. Each record carries the SHA-256 of
   the private full export.
4. **AI errors** are listed in [AI-ERRORS.md](AI-ERRORS.md), starting with those in the worked
   examples above.
5. **Privacy scan.** Every commit is checked for keys, tokens, email addresses, LAN and MAC
   addresses, and a private list of setup-specific names (`tools/provenance/`). Enable it in a
   clone with `git config core.hooksPath tools/provenance/hooks`.

**Limits.** The checks run on the developer's machine and can be bypassed. The records are
summaries, not full transcripts.
