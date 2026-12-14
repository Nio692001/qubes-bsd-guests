# Tester guide: OpenBSD 8.0 template (drop 1)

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

## 4. Basic checks (beside a Linux qube)

Do each check on the OpenBSD qube and on a Linux qube of your own, and report any difference.

1. **Start and stop:** `qvm-start` and `qvm-shutdown --wait` finish without errors.
2. **Windows:** `qvm-run obsd-test xterm` opens a window; typing works with your dom0 keyboard layout.
3. **Clipboard:** copy text in the OpenBSD xterm, Ctrl+Shift+C, then Ctrl+Shift+V in a Linux qube (and back).
4. **Files:** `qvm-copy` a file from the OpenBSD qube to a Linux qube; it lands in `~/QubesIncoming/obsd-test/`.
5. **Network:** with a netvm set, `ping -c 3 9.9.9.9` and `ftp -o /dev/null https://www.openbsd.org/` work.
6. **Persistence:** a file in your home directory survives a restart; a file in `/etc` does not (it comes from the template).
7. **Memory:** `qvm-prefs obsd-test maxmem` above `memory`; the qube's memory follows the balancer in the Qube Manager.
8. **Time:** `date` in the qube matches dom0 within a few seconds.
9. **Updates proxy:** in the template, `pkg_add -u` reaches the mirror through the updates proxy (the template itself has no netvm).

## How updates work in this drop

- **OpenBSD packages and errata** come from OpenBSD as usual: `syspatch` and `pkg_add -u` in the template.
- **The Qubes parts (agents, GUI agent, Xen kernel) and X** are updated only by a new template package:
  `qvm-template upgrade openbsd-8`. The template's own Qubes package repository is switched off.
- Each new template package is announced in the [forum thread](https://forum.qubes-os.org/t/freebsd-openbsd-opnsense-and-redox-os-as-qubes-4-3-guests-near-parity-with-a-linux-qube-looking-for-testers/44607).

## Known issues

- **HVM only.** PVH needs a different dom0 setup and is not part of this drop.
- **Window icons:** windows get a generic icon. Per-application icons need a user-level helper that is switched off in this template.
- **Terminal:** the session terminal is `xterm`; xfce4-terminal is not included.
- **USB:** the first `qvm-usb attach` to a new qube takes a few seconds longer (the device node is made then).
- **Block devices:** see the first security finding below; attach disks from dom0 only.
- **X and its libraries** are only updated with a new template package (they are OpenBSD's X sets, not packages).
- **Network qubes:** using this template as `sys-net` or `sys-firewall` is not part of this drop.

## Security review findings

Two findings from the security review of the OpenBSD code apply to this project:

1. **Block devices from other qubes (open in this drop).** When a disk that another qube provides is removed by
   force from a running OpenBSD qube, the block driver can hand memory pages back to the kernel while that other
   qube still has access to them. A misbehaving or compromised qube that provides the disk could then read or change
   memory the OpenBSD qube reuses. Until the fix arrives, **don't attach block devices from qubes other than dom0
   (for example a USB stick through a USB qube) to OpenBSD qubes.** Disks from dom0 are not affected. The fix comes
   as a template update.
2. **Firewall rules on network re-attach (not in this template).** In the network-qube code, re-attaching the uplink
   could replace the firewall ruleset. That code is not used by this template; the fix comes with the network-qube
   work in a later drop.
