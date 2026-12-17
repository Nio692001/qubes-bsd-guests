# Release scan report (OPNsense 26.7.11 from-source public package)

Scan date: `2026-12-16`
Scope: `docs/OPNSENSE-GUIDE.md`, `forum-reply-opnsense.md`, and `opnsense-src-snapshot/` (`133` regular files scanned including this report stored at `docs/SCAN-REPORT-OPNSENSE.md`, plus symlink `etc/qubes-rpc/qubes.ConnectTCP -> /dev/tcp/127.0.0.1`).

## Result

`0` forbidden hits across machine names, qube names, tracker identifiers, internal branch names, internal bench run identifiers, deployment-management paths, internal note names, internal review/script labels, internal host/build paths, signing keys, or private-key headers.

## Exempt stock Qubes, upstream copyright/fixture, and negative guard strings (`30` lines across `132` non-report files)

| Class | Lines | Where | Reason exempt |
| --- | ---: | --- | --- |
| `mac-address` | 7 | `guest/50-qubes` (2), `pkg/qubes-vm-agent/opn-guest/50-qubes` (2), `pkg/qubes-vm-agent/flavor/opnsense/usr/local/share/qubes/netvm/vif-route-qubes` (3) | Stock Qubes gateway Media Access Control (`MAC`) address `fe:ff:ff:ff:ff:ff` |
| `ula-ipv6` | 16 | `pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-updates-proxy:26` (1), `pkg/qubes-vm-agent/test/unit/test-firewall-pf-dns.py` (5), `tests/test-opnsense-netvm.sh:235–301` (10) | Stock Qubes Unique Local Address (`ULA`) IPv6 range `fd09:24ef:4179::/48` and offline `fd09::` test fixtures |
| `email` | 3 | `pkg/qubes-vm-agent/build-pkg.sh:358` (1), `pkg/opn-kernel/pkg/build-kernel-pkg.sh:53` (1), `pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py:7` (1) | Two public placeholder package maintainer strings (`qubes-bsd-guests@users.noreply.invalid`), plus one unchanged upstream Qubes OS Project `GPLv2+` copyright line in `firewall.py` (pinned `SHA-256` `1c7f00bc60cbb5b6d240e46fa70815665607ccc0cb4e8f8f96eb90005c75396d`) |
| `patch-name` | 4 | `pkg/opn-kernel/series/series` (2), `pins/opnsense.sha256` (2) | Upstream patch filenames `0008-xen-gntdev-avoid-stale-gref_previous-roger-rp25.patch` and `0009-xen-gntdev-free-individual-gntdev-elements-roger-rp25.patch` (matched to exact files in `pkg/opn-kernel/series/`) |

Also note: `build/test-build-from-source.sh:47` retains negative `! grep -q` assertions (`opn-650e2ee-sys.diff`, `opnk-pvhr`) solely to verify clean-room script hygiene, and `pkg/qubes-vm-agent/lib/build-lib.sh` + `test/unit/test-build-lib.sh` retain `lab` solely as a backwards-compatibility alias for `XENVCHAN_PIN_MODE=pinned`.

## What changed vs. source commits

1. Derived strictly from FreeBSD `b42bbe18aa25099fa4d6503f8b8aa322ca07ea7b` and OPNsense `c6bf137a3bc6dfaaf5c9e703abc266d04489370d`.
2. Omitted FreeBSD-only `rc.d/*`, `qubes-user-calls-setup`, and internal repository key/config files (`qubes.conf`, extra repo key).
3. Scrubbed internal comments, internal defaults (internal build-directory fallbacks, internal maintainer emails), and added clean-room provenance controls: `FROM_SOURCE=1` verifies `libxenvchan.so.4.21` against `BUILD-XENVCHAN.sha256` emitted by `build/build-agents-from-source.sh` (both `XENVCHAN_PIN_MODE=unpinned` and unpinned external overrides require explicit `ALLOW_UNPINNED_XENVCHAN=1`), `LAB_REPO=0`, `PREVPKG=none`, explicit `QVHCI_SYSDIR`, fresh-checkout and clean-working-tree/submodule (`--ignored=matching`) checks in `ovmfxen/build-ovmfxen.sh`, restored `opn-kernel-allow-hvm` legacy fixtures in kernel tests, and matching recomputed `SHA-256` pins in `lib/build-lib.sh`, `build-pkg.sh`, `qubes-opn-netvm`, `guest/meminfo/SHA256SUMS`, `test-kernel-pkg.sh`, and `test-build-lib.sh`.
4. Comment-stripped executable equivalence checks confirmed zero unintended executable code changes across all scrubbed runtime, guest, and kernel helper files.
