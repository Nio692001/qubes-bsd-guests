# How the OpenBSD Qubes agent binaries are built

The template's qrexec agent and client, qubesdb daemon and client, and the static vchan library are built on
an OpenBSD 8.0 machine from pinned upstream sources plus the patches in this tree. Nothing here is installed
by itself: `openbsd/agent/qubes-vm-agent/build-pkg.sh` takes the built binaries into the agent package.

Inputs (see `openbsd/pins/`):

- qubes-core-qrexec 662cbf08 (signed tag mm_662cbf08) + `common/qrexec-bsd/series/qubes-core-qrexec` 0001-0008
- qubes-core-qubesdb 54ce9b26 (signed tag mm_54ce9b26) + `common/qrexec-bsd/series/qubes-core-qubesdb` 0001-0002
- qubes-core-vchan-xen 462339ee (signed tag mm_462339ee), unchanged
- `xl/`: the Xen userland subset from xen-4.20.1.tar.gz (sha256 458dc14e..., `openbsd/pins/xen.pin`) plus
  `xen-patches/0001` (the OpenBSD evtchn and gnttab backends), laid out as `xen-libs/` here: `build.sh` and the
  `xenctrl.h` stub, with `include/` and `src/` from Xen.

Layout and order:

    stage/
      compat/                  this folder's qubes-agents/compat
      qbuild.sh                this folder's qubes-agents/qbuild.sh
      qubes-core-qrexec/       662cbf08 + series
      qubes-core-qubesdb/      54ce9b26 + series
      qubes-core-vchan-xen/    462339ee
    /root/xl/                  xen-libs/build.sh, xenctrl.h, include/, src/ (Xen 4.20.1 + xen-patches)

    cd /root/xl && sh build.sh          # libxenlab.a
    cd stage && sh qbuild.sh            # bin/qrexec-agent, qrexec-client-vm, qubesdb-daemon, qubesdb-cmd (+ links)

`qubes-agents/VERSIONS` records the upstream commits. The binaries are static (no libvchan-xen.so in the guest).
