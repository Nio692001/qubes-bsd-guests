# Building the OpenBSD Qubes agents

Build on OpenBSD 8.0 from the inputs in `openbsd/pins/`. Use these sources in a
fresh staging directory, with `qubes-agents/compat/` and `qubes-agents/qbuild.sh`
copied beside the three source trees.

| Directory | Base | Changes |
|---|---|---|
| `qubes-core-qrexec/` | 662cbf08 | `common/qrexec-bsd/series/qubes-core-qrexec` 0001–0008 |
| `qubes-core-qubesdb/` | 54ce9b26 | `common/qrexec-bsd/series/qubes-core-qubesdb` 0001–0002 |
| `qubes-core-vchan-xen/` | 462339ee | Apply the 0002 fix to its own vchan sources as described below |
| `/root/xl/` | Xen 4.20.1 | `xen-libs/build.sh`, the `xenctrl.h` stub and patched Xen headers and sources |

## Patch both vchan copies before compiling

1. Set `P` to the absolute path of this folder's `xen-patches/`. In the Xen
   source root, apply the files in `series` order.

       patch -p1 < "$P"/0001-*.patch
       patch -p1 < "$P"/0002-*.patch

   Patch 0001 adds the OpenBSD event-channel and grant-table backends **and**
   their ioctl headers. Copy the headers from `tools/include/` into `/root/xl/include/`
   and the required library directories from `tools/libs/` into `/root/xl/src/`.
   If 0001 is already staged, apply 0002 once from `/root/xl/src` with
   `patch -p3 < "$P"/0002-*.patch`. This strips `a/tools/libs/` and updates
   `vchan/init.c` and `vchan/io.c` for `xen-libs/build.sh`.

2. `qubes-agents/qbuild.sh` compiles a separate `vchan/init.c` and `vchan/io.c`
   into `o/libq.a`, linked before `libxenlab.a`. From the staging directory,
   apply the same change to the Qubes copy.

       (cd qubes-core-vchan-xen && patch -p3 < "$P"/0002-*.patch)

   Check both trees for rejected hunks. If the Qubes sources differ, match the
   changes in the corresponding functions before building. Both initializers
   must zero the control structure with `calloc`, and both `munmap` calls in
   `libxenvchan_close` must check the buffer pointer. This protects cleanup
   after an early initialization error.

3. From the staging directory, build the libraries and agents in order.

       (cd /root/xl && sh build.sh)
       sh qbuild.sh

   Check for `build-ok` and `qbuild-ok`. For the GUI build, make the same
   `/root/xl` tree available as `$QSTAGE/xl`, with `QSTAGE` set to the staging directory.

4. Set `AGENT_BIN_DIR` to the absolute path of the resulting `bin/` directory
   for `openbsd/agent/qubes-vm-agent/build-pkg.sh`. Supply regular executable
   files named `qubesdb-daemon`, `qrexec-agent`, `qrexec-client-vm` and `qubesdb-cmd`.
   The directory and files must not be symlinks. Optional `qubes-sync-time` and
   `qubes.SetDateTime` helpers fall back to `/usr/local/sbin` and `/etc/qubes-rpc`
   respectively and still pass through the pinned comment overlay. Leave
   `REUSE_BIN` unset. With `AGENT_BIN_DIR` empty, all six inputs come from their
   usual installed paths on the build machine.
