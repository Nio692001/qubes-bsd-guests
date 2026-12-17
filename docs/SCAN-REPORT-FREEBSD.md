# Release scan report (FreeBSD 15.1 public package and from-source snapshot)

Scan date: `2026-12-17`
Scope: `docs/FREEBSD-GUIDE.md`, `RELEASE-NOTES-FREEBSD.md`, `forum-post-freebsd.md`, `SCAN-REPORT-FREEBSD.md`, and `freebsd-src-snapshot/` (`150` regular files scanned including this report, `0` symlinks).

## Result

`0` forbidden hits across machine names, qube names, tracker identifiers, internal branch names, internal bench run identifiers, deployment-management paths, internal note names, internal review/script labels, internal host/build paths, placeholder author strings, signing keys, or private-key headers.

## Exempt stock Qubes, upstream, and runtime compatibility strings (`36` lines across `149` non-report files)

| Class | Lines | Where | Reason exempt |
| --- | ---: | --- | --- |
| `mac-address` | 7 | `guest/qubes-setup-network:4,9,33,47` (4), `pkg/qubes-vm-agent/flavor/freebsd/etc/xen/scripts/vif-route-qubes:8,23,51` (3) | Stock Qubes gateway Media Access Control (`MAC`) address `fe:ff:ff:ff:ff:ff` |
| `ula-ipv6` | 6 | `pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-updates-proxy:26` (1), `pkg/qubes-vm-agent/test/unit/test-firewall-pf-dns.py:36,37,187,188,195` (5) | Stock Qubes Unique Local Address (`ULA`) IPv6 prefix `fd09:24ef:4179::/48` and offline `fd09::` unit-test fixtures |
| `email` | 13 | `pkg/qubes-vm-agent/build-pkg.sh:184` (1), `pkg/qubes-vm-kernel-xen/build-kern-pkg.sh:48` (1), `pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/lib/python/qubesagent/firewall.py:7` (1), `series/freebsd-src/00{01,02,03,04,06,08,09,10,11}-*.patch:2` (9), `pins/files/xen-4.21.0.tar.gz.sig` (1) | Public placeholder package maintainer strings (`qubes-bsd-guests <qubes-bsd-guests@users.noreply.invalid>`), unchanged upstream Qubes `firewall.py` `GPLv2+` copyright (`1c7f00bc...`), upstream FreeBSD committer `From:` headers, and binary Xen OpenPGP signature UID packet |
| `patch-name` | 4 | `series/freebsd-src/series:12,13` (2), `pins/freebsd.sha256:7,8` (2) | Upstream patch filenames `0008-xen-gntdev-avoid-stale-gref_previous-roger-rp25.patch` and `0009-xen-gntdev-free-individual-gntdev-elements-roger-rp25.patch` (matched to exact files in `series/freebsd-src/`) |
| `runtime-marker` | 1 | `pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-user-calls-setup:21` (1) | Preserved runtime `MARK='# Qubes model A (bd-23,'` compatibility prefix so upgrades continue recognizing existing managed `/usr/local/etc/doas.conf` headers safely |
| `compat-alias` | 5 | `pkg/qubes-vm-agent/lib/build-lib.sh:21,36,74` (3), `pkg/qubes-vm-agent/test/unit/test-build-lib.sh:42,43` (2) | Backwards-compatibility `lab` alias for `XENVCHAN_PIN_MODE=pinned` and its unit test (`V6`) |

## What changed vs. source commit

1. Derived strictly from FreeBSD source commit `b2f82c6e2955332a6b921699a46b1cec824c7598` plus the audited `ovmfxen/build-ovmfxen.sh` (`edk2-stable202608`).
2. Omitted OPNsense-only agent/kernel packaging, internal test harnesses, internal release/bench scripts, internal extra-repository configuration and public key files, `rc.d/SOURCE.txt`, `src/usb/SOURCE.txt`, `guest/audio/{test,rc/openbsd,v3*.diff}`, build-host helper `kern-15.1.0.1.sh`, and legacy pre-package helpers `build/base/{template-rw.sh,time-service.sh}` (whose target trees were superseded by `qubes-vm-agent` `flavor/freebsd/`).
3. Scrubbed internal comments and test fixture labels across build, guest, packaging, and test scripts; stripped internal commit-message headers from `series/freebsd-src/0007-*` (byte-identical bare diff to OPNsense snapshot `0007`) and `0012-*` (identical unified diff hunks), updating `pins/freebsd.sha256` to match the bare diff digests while keeping all 9 upstream patches byte-identical.
4. Enabled clean-room defaults and provenance guards: `FROM_SOURCE=1` verifies `libxenvchan.so.4.21` against `BUILD-XENVCHAN.sha256` emitted by `build/build-agents-from-source.sh` (external `XENVCHAN` requires pinned hash match or `ALLOW_UNPINNED_XENVCHAN=1`), `LAB_REPO=0`, `PREVPKG=none`, `F3TAR=none`, explicit `QVHCI_SYSDIR`, `qubes-extra-repo.pub` in `mkimg-tmplx-freebsd-rel.sh` / `build-lib.sh` / `build-pkg.sh`, fresh checkout + `--ignored=matching` + submodule exit-status checks in `ovmfxen/build-ovmfxen.sh`, and matching recomputed `SHA-256` pins for scrubbed scripts in `build-pkg.sh` (`qubes-setup-network`, `rc.d/qubes_agent`, and `flavor/freebsd/`).
5. Disjoint equivalence checks across all `146` files in `freebsd-src-snapshot/` (`123` unchanged-logic files with zero category overlap plus `23` intentionally adapted or snapshot-only files; together with `4` top-level/docs files = `150` regular files) confirmed `113` shell/text/patch/data files (`54` byte-identical including the `5` `force-user='root'` `rpc-config` files, `54` full-line comment-stripped, `5` inline comment-stripped), `7` C/header files (`2` byte-identical, `5` comment-stripped), and `3` Python files (`1` byte-identical, `2` matching at AST level without docstrings) match commit `b2f82c6e` (`b2f82c6e2955332a6b921699a46b1cec824c7598`), and unified diff hunks in `0007` and `0012` match `b2f82c6e` byte-for-byte.
