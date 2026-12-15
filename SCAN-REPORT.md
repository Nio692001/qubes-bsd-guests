# Release scan report (OpenBSD tester drop 2 source snapshot)

Scanner: `release-scan.py` (the release copy that exempts the doas.conf marker), run on this tree. Scan date
2026-12-14.

Result: 13 hits in the source files (this report quotes three of them again), all in the classes below; no machine,
qube or tracker names, no lab paths or keys.

## Hits left, by class

| Class | Hits | Where | What it is |
|---|---|---|---|
| mac-address | 8 | `openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-setup-network` (6), `.../qubes-xnb-net` (1), `src/net/qubes-gw-arp.c` (1) | `fe:ff:ff:ff:ff:ff`, the fixed MAC every Qubes netvm uses for its clients' gateway (stock Qubes) |
| ula-ipv6 | 1 | `.../libexec/qubes/qubes-updates-proxy:26` | `fd09:24ef:4179::/48`, the stock Qubes IPv6 range |
| email | 3 | `openbsd/agent/qubes-vm-agent/build-pkg.sh`, `openbsd/kernel/build-kern.sh`, `common/gui-agent-bsd/0003` | the package MAINTAINER placeholder `qubes-bsd-guests@users.noreply.invalid` (not a mailbox) |
| secret-assign | 1 | `openbsd/agent/qubes-vm-agent/src/wifi/qubes-wifi-key.c:8` | a comment describing the WPA key derivation (no secret) |

Exempt, as in drop 1: the doas.conf marker of model A (`# Qubes model A (` with the id the owner kept), which
`qubes-user-calls-setup` matches to recognise its own doas.conf, and the stock `~/QubesIncoming` folder.

## What changed for publication (text only, plus the build-script settings)

- Kernel patches: the headers and descriptions of 0001-0033 are drop 1's; 0036-0038 got the same treatment
  (author line, numbered subject, no machine, qube or tracker names). Inside the diffs only comment lines differ from
  the series the kernel was built from (24 lines: copyright holder, tracker ids); every other line is byte-identical.
- `openbsd/agent/qubes-vm-agent/src/net/xnb-proxyarp.c`: line 1 (a comment) without the lab reference; build-pkg.sh
  pins the edited file.
- Build scripts are cleaned copies, as in drop 1: no build-machine names; `PREVPKG` is a required setting; the
  signing key an older package shipped is found in that package instead of named; the kernel's leftover-string check
  pattern is a setting (`LEAKRE`).
- The GUI patches carry drop 1's comment edits and the shipped package metadata.
