# Phase 5 Live Hardware Virtual Machine (HVM) and Paravirtualized Hardware (PVH) Bench Report

Date: 2026-12-24 (branch `t3/bsd-review-fuzz-20261223`, baseline `122ec2cf065a7457a4d541e9f7c7450be2365e1c`, final tested code commit `823ee909fca2c2f2863d9b1a36a4702fb29dbb98`)

1. **Outcome:** All three BSD guest systems (OPNsense 26.7.11, FreeBSD 15.1, and OpenBSD 8.0) passed live Hardware Virtual Machine (HVM) and Paravirtualized Hardware (PVH) testing on the test laptop across core networking, Packet Filter (PF) isolation, hostile QubesDB ruleset handling, updates-proxy hardening, Remote Procedure Call (RPC) supervision, storage safety, graphical sessions, and Universal Serial Bus (USB) passthrough checks.
2. **Scope note:** Physical Peripheral Component Interconnect (PCI) passthrough `sys-net` stays HVM-only because Xen and Qubes disallow PCI passthrough in PVH mode. Virtualized network qubes (`sys-net`, `sys-firewall`), AppVMs, and TemplateVMs were tested in both HVM and PVH.

## 1. Final Built Artifacts and SHA-256 Checksums

| Operating System | Artifact Batch | Version / File | Secure Hash Algorithm 256-bit (SHA-256) |
|---|---|---|---|
| OPNsense 26.7.11 | `p5-20261224b-opn-pkgs` | `qubes-vm-kernel-opnsense-26.7.11_5.pkg` (859 modules) | `bffa41852f63449b3cab8bbc9b2f27db9f9ab14ddef23c2ce863b9b30c587e21` |
| OPNsense 26.7.11 | `p5-20261224b-opn-pkgs` | `qubes-vm-agent-opnsense-0.1.3.21.pkg` (1,824,075 B) | `bdc52b9547aa6a4d14ea69f7db52221de088fbbacc4d4fa54ba4e67d2be2c6f4` |
| OPNsense 26.7.11 | `p5-20261224b-opn-pkgs` | `p5-opn-pkgs.SHA256` | `dd8030fc458e61c85e6d162b8bb3e4cc47967d1e0cb74d9f457b563e7676e2a5` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-pkgs` | `qubes-vm-kernel-xen-15.1.0.5.pkg` | `8f7e7575d44c36fbdd7267dd0c3430383e0c7132282e524f4f9228e3e78d2351` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-pkgs` | `qubes-vm-agent-0.1.4.19.pkg` (377,904 B) | `deccc1b98f5759cada5058ad73e7d7439c3f6b7406161c408c700a0ebef58552` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-pkgs` | `qubes-vm-gui-agent-0.1.0.13.pkg` | `a62a18e1c5249cf68b027f11533e077b920a507db27e89153dc2849aea0c7569` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-pkgs` | `p5-fbsd-tray.tgz` | `97cf9d9fea427c8581678c8ba78bd6ac2c47aab661c475abb9316420c63e03a9` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-pkgs` | `p5-fbsd-pkgs.SHA256` | `fdb4ac9f9d024ab1ffa52e8f2d2c98f1c8e0d9f80b50e4ff1bf00ed6dea42176` |
| FreeBSD 15.1 | `p5-20261224b-fbsd-img` | `p5-fbsd.raw` | `d28d03837214354c5ae037fb954c4e4e70a428c269dc798ec6411b90bb3b0f3d` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `qubes-vm-agent-0.1.6.24.tgz` (unsigned, 96 files) | `571a0e8cdb133c51a8e07302a8aa4eae048c01c3007f51a4a824be3359be409d` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `qubes-vm-agent-0.1.6.24.tgz` (signed) | `a0428e2b005812e54ab8492139b8d4d2bebbdb9b87c58199c4f6a324c6fdb371` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `qubes-vm-gui-agent-0.1.0.21.tgz` (signed) | `9d42d4639e7e8f511be424e8ff7bf39828575f9b91d2e7241633316063b27ff4` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `qubes-vm-kernel-xen-8.0.35.13.tgz` (signed, `bsd.xen` `aff962e9e32e99ef0c1854857fb7f3a94e08a86f51b9fcc6e4445b6ae7884f83`) | `5c021b6a9d828b36fd8bfa944b706f5bb09bb8484f0f9366b90f136cd0c329ae` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `p5e-obsd-pkgs.tar` (21,606,400 B) | `2f39a8f4b4f0ec853c24f0d41a503743d92a18ea6c093ab0221cb4fbedb1d450` |
| OpenBSD 8.0 | `p5-20261224e-obsd-pkgs` | `p5e-obsd-pkgs.SHA256` (606 B, `signify -C` 6/6 OK) | `229afd1e37404fe617d594466aadf96afd7ecb533cef4bd53a9f9598c6ff12e5` |
| OpenBSD 8.0 | `p5-20261224e-obsd-img` | `p5e-obsd-img.gz.part-aa` (450,000,000 B) | `e6a7d7c4c0347e9445b7c965a6d08c1afa6898b724a6f753f9e88dae38c15c63` |
| OpenBSD 8.0 | `p5-20261224e-obsd-img` | `p5e-obsd-img.gz.part-ab` (321,821,923 B) | `4a9c7aa06f206e90f3c2f9d2041684640833f92ce1cc7007ea4a46bf981dc117` |
| OpenBSD 8.0 | `p5-20261224e-obsd-img` | `p5-obsd.raw` | `ba777333031fe7ced19590ab5d766f67ae320f34e548fd2d07d117776db457d8` |

## 2. Live Bench Runs Summary

| Run ID | Board | Job | Duration | Result | Key Verified Steps |
|---|---:|---|---|---|---|
| `20261224-051631-p5b-opn` | 666 | `p5b-opn` | 16m46s | `PASS 2 FAIL 1` | `prep-imgs` PASS; `opn-usb3-hid-pvh` PASS (`OPN_HID_DENIED=yes`, `OPN_HVM_UE_OK=3/3`, `OPN_PVH_UE=yes`, `FBSD_HVM_UE=yes`, `FBSD_PVH_UE=yes`, `opn-hvm-pvh-roundtrip OK`); `opn-netvm-fw-hvm-pvh` failed test-harness race (fixed before run 668) |
| `20261224-055113-p5b-opn-net` | 668 | `p5b-opn-net` | 7m37s | `PASS 1 FAIL 0 ERROR 0` | OPNsense HVM and PVH `B5-01`, `B5-02`, `B5-03` (`fw-handled 4->5->6->7->8`, `wcnt=1`, HVM pid `12328`, PVH pid `89287`), `B5-04`, `B5-05`, `B5-09` (`PROXY_HOSTILE_OK`) |
| `20261224-062744-p5b-fbsd` | 670 | `p5b-fbsd` | 9m55s | `PASS 2 FAIL 0 ERROR 0` | FreeBSD HVM and PVH `B5-08`, `B5-05`, `B5-07`, `B5-10`, `B5-01` (`dl=10 < al=16`), `B5-02`, `B5-03` (`2->3->4->5->6`, `wcnt=1`, HVM pid `688`, PVH pid `670`), `B5-04`, `B5-09` (`PROXY_HOSTILE_OK`) |
| `20261224-083037-p5b-obsd` | 675 | `p5b-obsd` | 11m06s | `PASS 1 FAIL 1 ERROR 0` | OpenBSD `p5e` AppVM/TemplateVM PASS in both HVM and PVH (`B5-08`, `B5-05`, `B5-06`, `B5-07`, `B5-09`); NetVM `B5-01`, `B5-02`, `fw=1 up=1`, and `B5-03` sub1/sub2 passed; sub3 hit missing `/etc/hosts` in bench script (fixed before run 676) |
| `20261224-084441-p5b-obsd-net` | 676 | `p5b-obsd-net` | 7m49s | `PASS 1 FAIL 0 ERROR 0` | OpenBSD `p5e` HVM and PVH `B5-01` (`dl=22 < al=24`), `B5-02`, `fw=1 up=1`, `B5-03` (`3->4->5->6->7`, `wcnt=1`, HVM pid `46221`, PVH pid `23640`), `B5-04`, `B5-09` (`PROXY_HOSTILE_OK`) |

1. Earlier diagnostic runs on OpenBSD isolated the three live OpenBSD defects before `p5e`: run `669` caught `ksh` `exec 9>` `FD_CLOEXEC`, run `671` caught `pgrep | head -1` in `qubes-supervise`, and runs `672` (`20261224-073754-p5b-obsd`, `obsd-app-tmpl-hvm-pvh` PASS), `673`, and `674` isolated `find_py()` in `qubes-xnb-net`.
2. In run `675`, `obsd-app-tmpl-hvm-pvh` printed `/usr/local/libexec/qubes/qubes-desktop-run[102]: /usr/bin/true;: not found` on standard error during the `B5-05`/`B5-08` `Exec=/usr/bin/true; touch /tmp/p5-evil` injection test, confirming the shell metacharacter was not interpreted by `/bin/sh -c` and `/tmp/p5-evil` was not created.

## 3. Live HVM and PVH Verification Matrix (`B5-01` to `B5-11`)

| Check | Description | OPNsense HVM | OPNsense PVH | FreeBSD HVM | FreeBSD PVH | OpenBSD HVM | OpenBSD PVH |
|---|---|---|---|---|---|---|---|
| `B5-01` | PF inbound `<qubes_downstream>` drop strictly before `qubes-firewall/*` | PASS (`vl=2 < al=3`) | PASS (`vl=2 < al=3`) | PASS (`dl=10 < al=16`) | PASS (`dl=10 < al=16`) | PASS (`dl=22 < al=24`) | PASS (`dl=22 < al=24`) |
| `B5-02` | Client-to-client User Datagram Protocol (UDP)/Transmission Control Protocol (TCP) isolation and `to (self)` block | PASS (`SELF_BLOCKED_OK`) | PASS (`SELF_BLOCKED_OK`) | PASS (`SELF_BLOCKED_OK`) | PASS (`SELF_BLOCKED_OK`) | PASS (`SELF_BLOCKED_OK`) | PASS (`SELF_BLOCKED_OK`) |
| `B5-03` | Hostile rules (`443-`, `80-100`, `specialtarget=bogus`, >=64-byte `/dns/` path), recovery, single watcher | PASS (`pid=12328`, `wcnt=1`) | PASS (`pid=89287`, `wcnt=1`) | PASS (`pid=688`, `wcnt=1`) | PASS (`pid=670`, `wcnt=1`) | PASS (`pid=46221`, `wcnt=1`, `fw=1 up=1`) | PASS (`pid=23640`, `wcnt=1`, `fw=1 up=1`) |
| `B5-04` | Client virtual interface churn (halt and restart client) | PASS | PASS | PASS | PASS | PASS | PASS |
| `B5-05` | Concurrent `qrexec`, newline rejection in `qvm-features-request`, desktop-run injection guard | PASS | PASS | PASS | PASS | PASS | PASS |
| `B5-06` | Process-group isolation, `qrexec-agent.pid` stability across calls, mounted `/rw` `qubes-rw-setup` and `qubes-fstrim` refusal | Not applicable (no `/rw` AppVM) | Not applicable | Covered in Phase 4 unit tests | Covered in Phase 4 unit tests | PASS (`qa=3715`, `fstrim rc=1`) | PASS (`qa=18767`, `fstrim rc=1`) |
| `B5-07` | USB HID deny (`248a:8073` Telink mouse) and Ethernet dock attach/detach (`0b95:1790` ASIX) | PASS (`OPN_HID_DENIED=yes`, `3/3` `ue0`) | PASS (`OPN_PVH_UE=yes`) | PASS (`FBSD_HVM_UE=yes`) | PASS (`FBSD_PVH_UE=yes`) | PASS (`axen0`) | PASS (`axen0`) |
| `B5-08` | Graphical session, `qubes.StartApp+xterm`, no tray in plain qube, `gntdev` fd 9 clean, audio user, log flood | Not applicable (headless router) | Not applicable | PASS | PASS | PASS (`FD9_CLEAN`, `_sndiop`) | PASS (`FD9_CLEAN`, `_sndiop`) |
| `B5-09` | `qubes-updates-proxy` hostile requests (`[::ffff:127.0.0.1]`, gateway, `127.0.0.1:8082`, negative/duplicate `Content-Length`, `chunked`) and `qubes-preadopt` refusal | PASS (`PROXY_HOSTILE_OK`) | PASS (`PROXY_HOSTILE_OK`) | PASS (`PROXY_HOSTILE_OK`) | PASS (`PROXY_HOSTILE_OK`) | PASS (`PROXY_HOSTILE_OK`) | PASS (`PROXY_HOSTILE_OK`) |
| `B5-10` | HVM to PVH to HVM kernel mode round-trip | PASS | PASS | PASS | PASS | PASS (`p5b-obsd` HVM+PVH boots) | PASS (`p5b-obsd` HVM+PVH boots) |
| `B5-11` | Physical PCI-passthrough `sys-net` | Hardware reserved; HVM-only by Xen/Qubes design | Not applicable (Xen/Qubes forbids PCI in PVH) | Hardware reserved | Not applicable | Hardware reserved | Not applicable |

## 4. OPNsense USB 3 `axge` Physical Layer (PHY) Diagnostic Matrix

1. Measured in run `20261224-051631-p5b-opn` (board `666`) with ASIX AX88179 Gigabit Ethernet dock (`0b95:1790`, `bcdUSB=0x0320`, `bMaxPacketSize0=0x0040`, `wTotalLength=0x0046`, 3 configurations) and Telink mouse (`248a:8073`):
   1a. `OPN_HID_DENIED=yes`: attaching the Telink mouse was refused (`rc=1`, configuration 0 interface 0 class `03`).
   1b. `OPN_HVM_DEFAULT_UE=yes` and `OPN_HVM_UE_OK=3/3`: three consecutive attach/detach cycles enumerated `ue0` on `axge0` cleanly (Ethernet address verified; omitted from public report).
   1c. `OPN_PVH_UE=yes`: OPNsense PVH enumerated `ue0` on `axge0` cleanly.
   1d. `FBSD_HVM_UE=yes` and `FBSD_PVH_UE=yes`: FreeBSD 15.1 control enumerated `ue0` on `axge0` in both HVM and PVH.
   1e. `OPN_HVM_EMPTY_POLICY_UE=skipped`: empty-policy diagnostic was skipped once default policy succeeded `3/3`.

## 5. Defects Caught During Phase 5 Build and Live Testing

| # | Defect | Caught By | Fixing Commit(s) |
|---|---|---|---|
| 1 | Over-strict `[ ! -L ]` blocked legitimate same-directory `*.ko` alias symlinks in kernel packagers and `kernel-rollback.sh` | Phase 5A-1 OPNsense 859-module build and `test-kpkg-hvm.sh` | `886026e`, `a23e3e6` |
| 2 | OpenBSD `mkimg-tmplx-openbsd-rel.sh` did not stage validated `REPO_KEY` inside chroot during `qubes-adopt` | Phase 5A-2 OpenBSD image build | `7b6e6d5` |
| 3 | OpenBSD `mkimg-tmplx-openbsd-rel.sh` failed when base `/etc/profile` was absent | Phase 5A-2 OpenBSD image build | `1a8d1da` |
| 4 | FreeBSD `build-pkg.sh` left `F3TAR` ELF binaries unstripped before `bl_release_guard` | Phase 5A-2 FreeBSD agent package build | `dafd548` |
| 5 | `clean_instance()` hit `ENOTDIR` on OpenBSD regular-file `/boot` | Phase 5A-2 OpenBSD image build | `760d6a4` |
| 6 | FreeBSD `mkimg-tmplx-freebsd-rel.sh` invoked OpenBSD-only `sha256 -C` | Phase 5A-2 FreeBSD image build | `396d3bf` |
| 7 | FreeBSD `sndio` was built dynamically without `--enable-static` | Phase 5A-2 FreeBSD image build | `ff9dc4a` |
| 8 | `qubes-updates-proxy` called `socket.recv_fds` (`CMSG_LEN` instead of `CMSG_SPACE`) on 64-bit BSD | Phase 5B live OPNsense `B5-09` | `b8b3c4c`, `57e4fb4` |
| 9 | OpenBSD `qubes-supervise` and `qubes-update-run` used `exec 9>` (`FD_CLOEXEC` in OpenBSD `ksh`) | Phase 5B live OpenBSD boot timeout (run 669) | `58cbc95`, `f505daf`, `b5e547c`, `25185dc` |
| 10 | OpenBSD `qubes-supervise` selected newest forked `qrexec-agent` child via `pgrep | head -1` | Phase 5B live OpenBSD `B5-06` (run 671) | `c621530`, `c1d8045`, `a2e3c9a` |
| 11 | OpenBSD `qubes-xnb-net` `find_py()` preferred `/usr/bin/python3` over `/usr/local/bin/python3`, sorted versioned fallbacks lexicographically, and left regex metacharacters unescaped in `FW_PAT`/`UPX_PAT` | Phase 5B live OpenBSD `B5-03` (runs 672 to 674) and cross-model review | `aee1f2b`, `2f778de`, `823ee90` |

## 6. Open Policy Decisions Awaiting Owner Input

1. **`T-113` (`qubes-user-doas` default):** keep current `doas` configuration or tighten default privilege scope for template users.
2. **`T-087` (`specialtarget=dns` port matching):** confirm whether `specialtarget=dns` should stay pinned to port `53` or allow a wider port range.
3. **`T-124` (try-once boot marker):** decide whether to introduce a persistent try-once boot marker for automated rollback on unbootable kernels.
