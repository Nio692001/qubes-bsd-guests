# Tester guide: OpenBSD 8.0 template (Drop 2.2)

This guide targets `qubes-template-openbsd-8` **8.0.2-3**, with kernel **8.0.35.12**,
VM agent **0.1.6.22** and GUI agent **0.1.0.14**. Check the available version before
installing. The release image booted in both HVM and PVH on Qubes OS 4.3.
The checks below also cover tasks that need tester feedback, such as keyboard layout and clipboard use.

Time needed: about 20 minutes. Download: about 650 MB (the template unpacks to a 6 GiB root volume).

## 1. Add the repository (dom0)

Download the repository file and the key in a disposable qube, from https://nio692001.github.io/qubes-bsd-guests/
(`qubes-bsd-guests.repo` and `RPM-GPG-KEY-qubes-bsd-guests`; both are also in the source tree's `dom0/` folder).

In dom0, as root, put the repository file and the key in place. Copy them into dom0 the usual way
(`qvm-run --pass-io <qube> 'cat <file>' > <file>` from a qube that downloaded them), then:

    sudo cp qubes-bsd-guests.repo /etc/qubes/repo-templates/
    sudo cp RPM-GPG-KEY-qubes-bsd-guests /etc/qubes/repo-templates/keys/

Check the key fingerprint before you go on:

    gpg --show-keys /etc/qubes/repo-templates/keys/RPM-GPG-KEY-qubes-bsd-guests

It must read `68A2907FEDF3499F11AC01172B878FCC2AE93423` (the primary key). The signatures are made by its signing subkey `983BF3F363E1F669CF4A3BB3194A4118655619FB`; `gpg --show-keys` lists both.

## 2. Install the template

    qvm-template list --available --repoid=qubes-bsd-guests
    qvm-template install openbsd-8

The template is installed as `openbsd-8`, in HVM mode with no Linux kernel (`kernel` is empty).

During the install, `qvm-template` starts the template once on its own, with Qubes' default memory and start-up time, and may print `qubes.PostInstall service failed`. That line is harmless. The likely cause is the default start-up time, which is too short for OpenBSD. The template still gets its features and menu entries, which is what that step is for: in our test it had all of them after the install, and every check after that passed.

Now give it the memory and start-up time an OpenBSD HVM qube needs:

    qvm-prefs openbsd-8 memory 2048
    qvm-prefs openbsd-8 qrexec_timeout 240

## 3. Make a qube from it

    qvm-create --template openbsd-8 --label green obsd-test
    qvm-prefs obsd-test memory 2048
    qvm-prefs obsd-test qrexec_timeout 240
    qvm-start obsd-test
    qvm-run obsd-test xterm

A terminal window opens from the OpenBSD qube, with a green border.

## Optional PVH mode

The default hardware virtual machine (HVM) uses SeaBIOS, `biosboot` and `/boot`
on the OpenBSD partition (type `0xa6`) of the master boot record (MBR) disk.
Paravirtualized hardware (PVH) mode uses OvmfXen firmware with **zero stubdomains**.
It loads `EFI/BOOT/BOOTX64.EFI` from the same disk's EFI system partition (ESP,
type `0xef`). No repartitioning or guest kernel change is needed.

**Keep `sys-net` in HVM.** Xen/Qubes PCI passthrough for a physical network card
requires HVM in this setup. Use a test qube without PCI devices for PVH.

1. In a trusted build qube with the [firmware build dependencies](OPNSENSE-GUIDE.md),
   run the shared [OvmfXen builder](../opnsense-src-snapshot/ovmfxen/build-ovmfxen.sh)
   from the repository root. It uses unpatched `edk2-stable202608`, commit
   `2970e5699ba6267f3384ffab20f96647578aebc8`.

       WORK=$(mktemp -d)
       WORK="$WORK" bash opnsense-src-snapshot/ovmfxen/build-ovmfxen.sh
       cat "$WORK/out/BUILD.txt"

2. Transfer only the verified firmware (`out/vmlinuz`) and 4096-byte zero
   `out/initramfs` to dom0. Compare both SHA-256 values with the build record
   before installing. Skip installation if the same verified pair is already there.

       sha256sum vmlinuz initramfs
       sudo mkdir -p /var/lib/qubes/vm-kernels/ovmfxen-202608
       sudo install -m 0644 vmlinuz initramfs /var/lib/qubes/vm-kernels/ovmfxen-202608/

3. In dom0 replace `<qube>` with the test qube's name, for example `obsd-test`.
   Shut it down before switching modes.

       qvm-shutdown --wait <qube>
       qvm-prefs <qube> virt_mode pvh
       qvm-prefs <qube> kernel ovmfxen-202608
       qvm-start <qube>

4. To return to the default HVM boot path, clear the firmware selection.

       qvm-shutdown --wait <qube>
       qvm-prefs <qube> virt_mode hvm
       qvm-prefs <qube> kernel ""
       qvm-start <qube>

## 4. Basic checks (beside a Linux qube)

For release verification, run these checks on the same image in HVM and PVH,
then confirm it boots again after switching back to HVM. Compare with a Linux
qube and report the boot mode and any differences. In PVH, check in dom0 that
the qube has no device-model stubdomain.

1. **Start and stop:** `qvm-start` and `qvm-shutdown --wait` finish without errors.
2. **Windows:** `qvm-run obsd-test xterm` opens a window; typing works with your dom0 keyboard layout.
3. **Clipboard:** copy text in the OpenBSD xterm, Ctrl+Shift+C, then Ctrl+Shift+V in a Linux qube (and back).
4. **Files:** `qvm-copy` a file from the OpenBSD qube to a Linux qube; it lands in `~/QubesIncoming/obsd-test/`.
5. **Network:** with a netvm set, `ping -c 3 9.9.9.9` and `ftp -o /dev/null https://www.openbsd.org/` work.
6. **Persistence:** a file in your home directory survives a restart; a file in `/etc` does not (it comes from the template).
7. **Memory:** `qvm-prefs obsd-test maxmem` above `memory`; check the guest's `xenballoon` console lines for the target and actual memory after a change of at least 16 MB.
8. **Time:** `date` in the qube matches dom0 within a few seconds.
9. **Updates proxy:** in the template, `pkg_add -u` from a login shell (`su -l`) reaches the mirror through the updates proxy (the template itself has no netvm).
10. **Files as the normal user:** `qvm-copy` and `qvm-open-in-vm` work as `user` in an app qube (see "User-level calls" below).
11. **Application launch** Start a menu application from a halted qube, check the keyboard layout and close the application. Repeat after changing the layout.

## Building packages from source

1. **Kernel** Follow [SERIES](../openbsd/kernel-patches/SERIES) and use
   [build-kern.sh](../openbsd/kernel/build-kern.sh) with `KREV=12`, level `035`,
   the signed errata directory, `openbsd/kernel-patches` and an output directory.
2. **VM agent** Follow the [agent build notes](../openbsd/agent-build/README.md)
   for both vchan copies, then use [build-pkg.sh](../openbsd/agent/qubes-vm-agent/build-pkg.sh)
   with `AGENT_BIN_DIR` and `PREVPKG`. The recipe also needs the pinned service,
   audio and user-tool inputs. The release check it runs, [leak-guard.sh](../openbsd/agent/release/leak-guard.sh),
   is in the tree; a builder may add its own patterns in `LEAK_GUARD_PATTERNS`.
3. **GUI agent** Apply [patches 0001–0003](../common/gui-agent-bsd/) in order to
   `qubes-gui-agent-linux`. Run `bsd/build-openbsd.sh` with `XROOT`, `QSTAGE` and
   `OUT`, then `bsd/pkg/build-pkg-openbsd.sh "$OUT" "$PKGDIR"`.
4. **OvmfXen** Use the [shared build recipe](#optional-pvh-mode) above for PVH.
   The [image recipe](../openbsd/template/mkimg-tmplx-openbsd-rel.sh) populates
   the existing ESP by default. `SKIP_ESP=1` is for HVM-only builds.

## How updates work in this drop

- **OpenBSD packages and errata** come from OpenBSD as usual: `syspatch` and `pkg_add -u` in the template. Run them from the
  Qubes Update tool, or in the template's terminal from a login shell (`su -l`, then `pkg_add -u`): a login shell in the template
  sets `http_proxy`/`https_proxy` to the Qubes updates proxy. Fixed in drop 2 for the standard updates proxy; if your template
  updates through Whonix or a VPN qube, please tell us whether it works for you.
- **The Qubes parts (agents, GUI agent, Xen kernel) and X** are updated only by a new template package:
  `qvm-template upgrade openbsd-8`. The template's own Qubes package repository is switched off.
- Each new template package is announced in the [forum thread](https://forum.qubes-os.org/t/freebsd-openbsd-opnsense-and-redox-os-as-qubes-4-3-guests-near-parity-with-a-linux-qube-looking-for-testers/44607).

## User-level calls (doas)

In app qubes, the normal user's `qvm-copy`, `qvm-move`, `qvm-open-in-vm` and window icons go through `doas` with a fixed
rule set (`/etc/doas.conf`, written at boot). From drop 2 this is on by default in app qubes with a GUI; templates and
network qubes never get it. To switch it off for one qube, in dom0:

    qvm-service obsd-test qubes-user-doas off

## Known issues

- **Window icons:** windows get a generic icon. Per-application icons need a user-level helper that is switched off in this template.
- **Terminal:** `xterm` is the terminal (open it from the menu or with `qvm-run`); xfce4-terminal is not included. From drop 2 no xterm opens by itself when the qube starts.
- **USB:** the first `qvm-usb attach` to a new qube takes a few seconds longer (the device node is made then).
- **X and its libraries** are only updated with a new template package (they are OpenBSD's X sets, not packages).
- **Network qubes:** using this template as `sys-net` or `sys-firewall` is not part of this drop.
- **External monitor (fix included, not yet confirmed):** Firefox context menus could open shifted upward. The GUI agent
  refreshes the qube's screen layout after dom0 sends the monitor arrangement. If menus still shift, run `xrandr`
  once in the qube after it starts and tell us, with your monitor arrangement and your dom0 desktop.

## Security review findings

Two findings from the security review of the OpenBSD code apply to this project:

1. **Block devices from other qubes (fixed in drop 2).** When a disk that another qube provided was
   removed by force from a running OpenBSD qube, the block driver could hand memory pages back to the kernel while that
   other qube still had access to them. The driver now keeps those pages until the other qube has let go of them. Drop 1
   users: upgrade the template (`qvm-template upgrade openbsd-8`) and restart your OpenBSD qubes.
2. **Firewall rules on network re-attach (fixed in the agent; network qubes still not supported).** In the network-qube
   code, re-attaching the uplink could replace the firewall ruleset. The agent leaves the network qube's ruleset
   alone; client qubes load theirs in one step. Using this template as a network qube is still not part of this drop.
