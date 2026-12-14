# Release scan report (OpenBSD tester drop 1 source snapshot)

Scanner: `release-scan.py` (the release copy that exempts the doas.conf marker), run on this tree and, with
`--git`, on its single commit. Scan date 2026-12-13 (second round).

Result: the scanner does not print PASS. Every hit left is either one of the two allowed exceptions or sits in
a code line of a shipped file, which this snapshot does not change (comments and docs only). Those code hits
are listed below as "needs a decision".

## Allowed exceptions

(a) **The doas.conf marker of model A**, the text `# Qubes model A (` followed by the tracker id the owner decided
to keep. It is code: `qubes-user-calls-setup` matches it to recognise its own doas.conf. The release scanner
exempts exactly this text, so it does not appear in the counts. Where it is:

- `openbsd/user-qrexec/doas.conf.qubes.in:1` (the generated `doas.conf.qubes` line 1)
- `openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-user-calls-setup:14` (comment) and `:22` (`MARK=`)

(b) **The stock Qubes incoming-files folder** (`~/Qubes` + `Incoming`, one word), pending the owner's word. It is
where qvm-copy puts files on every Qubes system. 4 hits, rule `lab-path`:

- `openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.Filecopy:2` (comment; the file is hash-pinned by build-pkg.sh)
- `openbsd/user-qrexec/qvm-copy.in:3` (comment) and `:33` (code: the usage text)
- `docs/TESTER-GUIDE.md:48`

## Needs a decision (hits in code lines, left unchanged)

Code lines of build scripts and the template recipe (28):

| File:line | Rule | What it is |
|---|---|---|
| `openbsd/template/mkimg-tmplx-openbsd-rel.sh:19` | lab-path | default input dir of the X sets on the build machine (`IN=`) |
| `openbsd/template/mkimg-tmplx-openbsd-rel.sh:53` | lab-key-name | `rm -f` of the lab package-signing public key from the image |
| `openbsd/template/mkimg-tmplx-openbsd-rel.sh:58-68` | tracker-id (11), machine-name (1, line 66) | the `scrub` calls that remove tracker ids and a bench name from comments of the image's rc.local and qubes-xnb-net |
| `openbsd/template/mkimg-tmplx-openbsd-rel.sh:70-71` | tracker-id (2) | the check and perl edit that remove the tracker id from qubes-xnb-net's log string (line 122) in the image |
| `openbsd/template/mkimg-tmplx-openbsd-rel.sh:82` | machine-name (3), qube-name (3), lab-path (1) | the leftover-scan regular expression (`RE=`) |
| `openbsd/agent/qubes-vm-agent/build-pkg.sh:43-44` | tracker-id (2) | perl scrub of a comment line in qubes-sync-time and qubes.SetDateTime: the search text names the id it removes |
| `openbsd/agent/qubes-vm-agent/build-pkg.sh:175` | lab-path | default `PREVPKG`, a path in the build machine's Salt catalogue folder |
| `common/gui-agent-bsd/0002-...patch:29, :32` | lab-path | `build-openbsd.sh` defaults for `XROOT` and `OUT` |

Other code lines (1):

| File:line | Rule | What it is |
|---|---|---|
| `openbsd/agent/base/qubes-setup-network:21` | mac-address | `arp -s` of the gateway to the fixed Qubes vif MAC, the address every Qubes netvm uses (a false positive) |

Total: 33 hits = 4 (exception b) + 28 (build scripts and recipe) + 1 (other code).

Fixed in code on the owner's word ("Fix both", 2026-12-13): the log string at `openbsd/agent/base/qubes-xnb-net:122`
no longer ends with a tracker id; the GUI package maintainer (`bsd/pkg/build-pkg-openbsd.sh`, patch 0003) is now
the contributors placeholder address.

## Other code-line text the scanner does not flag, left unchanged

- `openbsd/agent/qubes-vm-agent/build-pkg.sh:159`: the package DESCR says it is a lab build from the lab git
  server's openbsd repo (heredoc text that goes into the package).
- `openbsd/kernel/build-kern.sh:23`: writes an `OWNER.txt` naming the packaging work and the assistant into the build
  work tree.
- Copyright holder in new kernel and Xen files: filled in as UberFubar (owner's choice, 2026-12-14).
- `FreeBSD` appears in code and comments of shipped files: shared BSD code paths (f3-build.sh's OS switch, the
  GUI port, sio_qubes.c), the Xen FreeBSD ioctl interface that xendev follows, and port history notes (qubes-xnb-net,
  qubes-firewall-pf, qubesdb.py, qubes-supervise). Docs mention FreeBSD only as a later drop.
- Files hash-pinned by `build-pkg.sh` or its `svc/SHA256SUMS` were not touched even where a comment has lab
  wording without a scanner hit (`qubes.ResizeDisk` line 2), so the tree stays byte-identical to what the
  release package was built from.

## What was fixed (text only)

- Patch author lines: the owner placeholder and "Claude (for the owner)" became
  `UberFubar <Nio692001@users.noreply.github.com>` in all patches; lab commit ids in the
  `From <sha>` lines became zeros.
- Kernel patch descriptions (0001-0033) rewritten without machine, qube, tracker and lab file names; five code
  comments inside 0020, 0025-0028 lost their tracker ids; a comment in 0016 writes the Qubes vif MAC with dashes.
- Comment lines in build-pkg.sh, qubes-xnb-net, qubes-setup-network, f3-build.sh and the four F3 templates (the
  same scrub the release build applied to the built F3 tree), the GUI package and build patches, the template
  recipe header, the audio build record.
- Pin files, the svc README, the qrexec series notes, the qvhci SOURCE note, the Xen patch description:
  rewritten.
