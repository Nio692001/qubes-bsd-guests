# FreeBSD GUI package overlays

Run `build/gui/install-gui-overlays.sh STAGEDIR` on the staged
`qubes-vm-gui-agent` tree before generating the package file list. Each
source in this directory has the same name as its installed file.

| Installed path | Mode |
| --- | --- |
| `/etc/qubes-rpc/qubes.StartApp` | 0555 |
| `/opt/qubes/libexec/qubes-desktop-run` | 0555 |
| `/opt/qubes/libexec/qubes-keymap` | 0555 |
| `/opt/qubes/libexec/qubes-run-xorg` | 0555 |
| `/etc/qubes/vmshell.d/20-qubes-gui.sh` | 0444 |
| `/etc/X11/xorg-qubes.conf.template` | 0444 |
| `/usr/local/share/qubes-gui/xorg-qubes.conf.template` | 0444 |

Include both copies of the Xorg template. The launcher `qubes-run-xorg`
reads the copy under `/usr/local/share/qubes-gui` at startup.

## FreeBSD package dependencies

Exclude the auto-detected, unversioned `libqubesdb.so` requirement from
the `shlibs_required` list for `qubes-vm-gui-agent`. Keep the explicit
package dependency `qubes-vm-agent >= 0.1.4.16`, which supplies the
library. Leave other shared-library requirements intact.

Run `sh build/gui/test-gui-startapp-path.sh` to check the staged paths,
contents, permissions and launcher behavior offline.

## Building the GUI package

`pkg/` holds the FreeBSD GUI package recipe (from Drop 3; release 1's
package was prebuilt outside this tree). Apply `common/gui-agent-bsd`
patches 0001 through 0005 to upstream `qubes-gui-agent-linux`, then:

1. `pkg/build-gui-freebsd.sh` compiles the agent, the Xorg drivers and the
   helpers into `OUT` (inputs `GUISRC`, `GUICOMMON`, `XROOT`).
2. `install-gui-overlays.sh OUT` adds the FreeBSD overlays above.
3. `pkg/build-pkg-freebsd.sh OUT PKGDIR` writes the package (inputs
   `GUISRC` and `CAT`; version from `pkg/VERSION` or `PKGVER`).

`pkg/qubes_gui.rc` and `pkg/qubes.WaitForSession` are FreeBSD's own copies:
the shared session wait expects `/var/run/qubes-rc-done`, which the FreeBSD
agent does not write.
