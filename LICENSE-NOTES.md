# Licences

Every folder keeps the licence of the upstream it patches or extends. A file that starts with its own licence
header follows that header; a patch follows the licence of each file it changes or adds. Files with no header
and no upstream (new scripts, build recipes, docs) follow the row of the folder they sit in. Every file in this
tree falls under one of the rows below.

| Folder | Based on | Licence | Note |
| --- | --- | --- | --- |
| `openbsd/kernel-patches/` | OpenBSD 8.0 src (`sys/`) | ISC for most files, BSD-3-Clause/BSD-2-Clause for older ones, MIT for `xenreg.h` | Each patch keeps the licence of the file it changes. New files (xencons.c, xendev.c, xengnt.c, xengntio.h, if_xnb.c, xenballoon.c) carry ISC headers. qvhci.c and qvhcivar.h (0031) have no header: ISC, to match the OpenBSD tree. |
| `openbsd/kernel/` | OpenBSD build tooling | ISC (qvhci sources, as above); ISC for the scripts (suggested; owner's choice) | |
| `openbsd/agent/` | QubesOS qubes-core-agent-linux | GPL-2.0-only | Scripts here are written for OpenBSD; several port upstream scripts (VMShell/VMExec services, setup-ip, the netvm rules, qvm-features-request), so the folder takes upstream's terms. |
| `openbsd/agent/qubes-vm-agent/src/usb/` | new | ISC (suggested; owner's choice) | qvhci-import, the userland end of qvhci(4); no header yet |
| `openbsd/agent-build/qubes-agents/` | new build glue for qubes-core-qrexec / qubesdb / vchan-xen | GPL-2.0-or-later | compat shims and qbuild.sh |
| `openbsd/agent-build/xen-libs/`, `openbsd/agent-build/xen-patches/` | Xen 4.20.1 `tools/libs` | LGPL-2.1-only | The new backends `tools/libs/{evtchn,gnttab}/openbsd.c` carry LGPL-2.1 headers; `tools/include/xen/sys/evtchn.h` carries Xen's MIT-style public-header notice; `tools/include/xen/sys/gntdev.h` carries an ISC header. |
| `openbsd/user-qrexec/` | qubes-linux-utils v4.3.19 (`qrexec-lib`), qubes-core-agent-linux v4.3.48 (`qubes-rpc`) | GPL-2.0-or-later for the qrexec-lib patches; GPL-2.0-only for the qubes-rpc patches and the scripts and wrappers built on upstream's qvm-copy / qvm-open-in-vm | |
| `openbsd/template/` | qubes-gui-agent-linux (where the recipe lives) | GPL-2.0-or-later | |
| `openbsd/pins/` | data | (no licence needed) | `files/openbsd-80-sys-SHA256.sig` is OpenBSD's signed hash list |
| `common/qrexec-bsd/` | QubesOS qubes-core-qrexec 662cbf08, qubes-core-qubesdb 54ce9b26 | GPL-2.0-or-later | |
| `common/gui-agent-bsd/` | QubesOS qubes-gui-agent-linux 2ff799ab (after v4.4.2) | GPL-2.0-or-later | Patch 0001 changes `xf86-video-dummy/src/dummy_driver.c` and adds `noglamor.h`: that driver is MIT/X11 (its COPYING), and the change keeps that licence. `xf86-input-mfndev/src/qubes.c` carries both an X11 permission notice and a GPL-2.0-or-later notice; the change keeps both. |
| `common/audio-sndio/` | sndio 1.10 (github.com/ratchov/sndio 602b48f5) | ISC | `sio_qubes.c` carries an ISC-style header |
| `opnsense-src-snapshot/pkg/opn-kernel/series/`, `opnsense-src-snapshot/series/` | FreeBSD 15.1 / OPNsense 26.7.11 `sys/` | BSD-2-Clause / MIT | Matches each patched upstream kernel file |
| `opnsense-src-snapshot/pkg/qubes-vm-agent/xenvchan/` | Xen 4.21.0 `libxenvchan` | LGPL-2.1-only | Upstream Xen userland library plus FreeBSD guards |
| `opnsense-src-snapshot/pkg/qubes-vm-agent/`, `opnsense-src-snapshot/guest/`, `opnsense-src-snapshot/build/`, `opnsense-src-snapshot/tests/` | QubesOS `qubes-core-agent-linux` / `qrexec` / `qubesdb` | GPL-2.0-only / GPL-2.0-or-later | Matches upstream components (`firewall.py`, `qubesdb.py`, RPC scripts); standalone FreeBSD/OPNsense packaging helpers follow BSD-2-Clause |
| `opnsense-src-snapshot/pkg/opn-kernel/pkg/`, `opnsense-src-snapshot/pkg/opn-kernel/build-opn-kernel-from-source.sh` | FreeBSD / OPNsense packaging | BSD-2-Clause | Kernel builder, package hooks, and `qubes-opn-kernel` helper |
| `opnsense-src-snapshot/ovmfxen/` | TianoCore EDK II `edk2-stable202608` (`OvmfXen`) | BSD-2-Clause-Patent | Build script for unpatched upstream `OvmfXen` firmware |
| `opnsense-src-snapshot/pins/` | data | (no licence needed) | Pinned upstream digests and signed OPNsense checksum manifests |
| `docs/`, `dom0/`, `.github/`, top-level `*.md` | new | CC-BY-4.0 for text (suggested; owner's choice) | |

## What was checked, and how (2026-12-13)

The GPL and LGPL rows were checked against the upstream files at the pinned commits:

- **qubes-core-qrexec 662cbf08** (archive sha256 aebb8088..., matching `common/qrexec-bsd/pins/`): every file the
  patches change (agent/qrexec-agent.c, agent/qrexec-client-vm.c, agent/qrexec-fork-server.c, libqrexec/exec.c,
  libqrexec/log.c) says "GNU General Public License ... either version 2 ... or (at your option) any later
  version"; 18 of the 23 C files in agent/ and libqrexec/ carry that header, and debian/copyright says GPL-2+ for
  `Files: *`. The series (0001-0008) applies with `git am` on that archive.
- **qubes-core-qubesdb 54ce9b26** (archive sha256 9fef2a0b...): client/qdb-client.c, the file the patches change,
  has no header; daemon/buffer.c says GPL version 2 or later and debian/copyright says GPL-2+ for `Files: *`. The
  series (0001-0002) applies with `git am`.
- **qubes-core-vchan-xen 462339ee**: vchan/init.c and vchan/io.c say GPL version 2 or later (used unchanged).
- **qubes-gui-agent-linux 2ff799ab**: LICENSE is the GPL v2 text; gui-agent/vmside.c, gui-agent/list.c,
  include/unix-addr.h say GPL version 2 or later; xf86-video-dummy is MIT/X11 (COPYING; dummy_driver.c has only a
  copyright line); xf86-input-mfndev/src/qubes.c has the X11 permission notice and a GPL-2-or-later notice. The
  three patches apply with `git apply` on `git archive 2ff799ab` and give the same files as commit 947468f
  except for edited comment lines.
- **qubes-linux-utils v4.3.19** (qrexec-lib): pure.h says GPL version 2 or later; the other qrexec-lib files have no
  header; debian/copyright says GPL-2+.
- **qubes-core-agent-linux v4.3.48**: LICENSE is the GPL v2 text and the rpm spec says `License: GPL-2.0-only`;
  qubes-rpc/qvm-copy and qvm-open-in-vm say GPL version 2 or later; qfile-agent.c, qopen-in-vm.c,
  qubes-fs-tree-check.c, qfile-unpacker.c have no header. Hence GPL-2.0-only for the folder rows built on it.
- **Xen 4.20.1 tools/libs** (the build stage's copy): evtchn/core.c, gnttab/gnttab_core.c, gnttab/gntshr_core.c,
  store/xs.c, toolcore/handlereg.c, toollog/xtl_core.c, vchan/init.c, vchan/io.c say GNU Lesser General Public
  License version 2.1; include/xen/COPYING is Xen's notice for the public headers.
- **OpenBSD 8.0 sys** (a kernel build tree of this series on the build machine): tsc.c, acpimadt.c, if_xnf.c, xbf.c, xen.c, xenstore.c, xenvar.h
  carry ISC headers; conf.c, machdep.c, clock.c, wsdisplay.c, init_main.c carry BSD (Redistribution and use ...)
  headers; xenreg.h is MIT-style (Keir Fraser).

Upstream copies read: the pinned archives in the lab's upstream source folder (qrexec, qubesdb, vchan-xen,
qubes-linux-utils, qubes-core-agent-linux), the qubes-gui-agent-linux release worktree at 2ff799ab, and the
OpenBSD build machine's kernel work tree and agent build stage (read only).

## Open for the owner

- The copyright holder in the new kernel and Xen files is UberFubar (2026). The two sndio files still carry a
  bare "Copyright (c) 2026." line.
- The licence for new scripts and docs (rows marked "suggested") is the owner's choice.
