# Qubes OS guests: OpenBSD 8.0, FreeBSD 15.1 and OPNsense 26.7.11

Status: **early testing, Qubes OS 4.3 only.** Not for daily use or production networks yet.

[Drop 3 development](docs/DROP3.md) adds Wi-Fi and Ethernet tray controls for OpenBSD and FreeBSD. The published templates remain at OpenBSD Drop 2.2 and FreeBSD release 1.

This repository holds the source of everything in the OpenBSD 8.0 template for Qubes OS 4.3 that is not
stock OpenBSD: the Xen kernel patch series, the Qubes agents and their build, the GUI agent port, the audio
agent, the user-level file copy and open tools, and the template recipe. This is the **Drop 2.2 tester release**.

1. The default hardware virtual machine (HVM) boots with SeaBIOS on stock Qubes 4.3.
2. Optional paravirtualized hardware (PVH) mode uses the same disk with OvmfXen firmware
   and zero stubdomains. See [Optional PVH mode](docs/TESTER-GUIDE.md#optional-pvh-mode)
   for firmware installation and how to switch back. A `sys-net` qube with a physical
   network card remains HVM-only because of Xen/Qubes PCI passthrough limits.

On 17 December 2026, test application qubes booted in both HVM and PVH on Qubes OS 4.3.
In each mode the graphical session became ready and the application service launched xterm.

Start with [docs/TESTER-GUIDE.md](docs/TESTER-GUIDE.md). How the template compares with a Linux qube:
[docs/PARITY.md](docs/PARITY.md). What changed since drop 1: [docs/CHANGES-DROP2.md](docs/CHANGES-DROP2.md).

## Versions in this drop

| Part | Version | Source in this tree |
|---|---|---|
| OpenBSD | 8.0, errata up to 035 | `openbsd/pins/`, `openbsd/kernel-patches/SERIES` |
| Xen kernel (bsd.xen, OpenBSD 8.0 GENERIC.MP with the Xen patch series) | 8.0.35.12 | `openbsd/kernel-patches/`, `openbsd/kernel/` |
| Qubes VM agent | 0.1.6.22 | `openbsd/agent/`, `openbsd/agent-build/`, `common/qrexec-bsd/`, `openbsd/user-qrexec/`, `common/audio-sndio/` |
| Qubes GUI agent | 0.1.0.14 | `common/gui-agent-bsd/` |
| X | OpenBSD 8.0 X sets (xbase, xfont, xserv, xshare) | stock |
| `qubes-template-openbsd-8` | 8.0.2-3 | `openbsd/template/` |


## Getting it

Install steps are in [docs/install-template.md](docs/install-template.md) and the tester guide. Every
download is signed. Check the key fingerprint in [docs/keys.md](docs/keys.md) against the forum post before
you trust it.

## Fixes sent upstream

Where a fix belongs in OpenBSD itself, it is reported there. [docs/upstream.md](docs/upstream.md) lists each
report and the patch in this repo it stands for.

## Reporting problems

- Bugs and test results: open an issue with one of the templates, or reply in the [forum thread](https://forum.qubes-os.org/t/freebsd-openbsd-opnsense-and-redox-os-as-qubes-4-3-guests-near-parity-with-a-linux-qube-looking-for-testers/44607).
- Security problems: **do not open a public issue.** See [SECURITY.md](SECURITY.md).

## Repository layout

| Folder | What is in it |
|---|---|
| `openbsd/kernel-patches/` | the Xen kernel patch series (0001-0033 and 0036-0040) against OpenBSD 8.0 sys plus errata, and how to apply it |
| `openbsd/kernel/` | the kernel package recipe (`build-kern.sh`) and the qvhci(4) USB driver sources |
| `openbsd/agent/` | the qubes-vm-agent package: its files, the USB bridge source, `build-pkg.sh`; service inputs (`svc/`), network and firewall scripts |
| `openbsd/agent-build/` | how the qrexec and qubesdb binaries are built: compat shims, Xen userland subset build, the Xen library patches |
| `openbsd/user-qrexec/` | qvm-copy, qvm-move, qvm-open-in-vm and their root wrappers and doas rules, with the patches to the Qubes sources they build from |
| `openbsd/template/` | the recipe that makes the tester template image |
| `openbsd/pins/` | pinned upstream inputs (OpenBSD release, Qubes tags, Xen, packages) |
| `opnsense-src-snapshot/` | OPNsense 26.7.11 from-source guest runtime, Xen kernel patches, agent build recipes, `OvmfXen` builder, and pinned inputs |
| `common/qrexec-bsd/` | patches to qubes-core-qrexec and qubes-core-qubesdb |
| `common/gui-agent-bsd/` | the GUI agent port, as a patch series against qubes-gui-agent-linux |
| `common/audio-sndio/` | the audio agent: a Qubes device for sndio |
| `docs/` | tester guide, parity table, install steps, upstream reports, keys, OPNsense from-source guide ([docs/OPNSENSE-GUIDE.md](docs/OPNSENSE-GUIDE.md)), and OPNsense scan report ([docs/SCAN-REPORT-OPNSENSE.md](docs/SCAN-REPORT-OPNSENSE.md)) |
| `dom0/` | the repository file for dom0 |

## FreeBSD 15.1

The desktop template boots in HVM by default. Optional PVH uses OvmfXen
and requires a boot configuration change in the template. Both modes passed
application startup checks on Qubes OS 4.3.

1. [Installation, PVH setup and rollback](docs/FREEBSD-GUIDE.md)
2. [Source snapshot for the core agent and kernel](freebsd-src-snapshot/)
3. [FreeBSD release scan report](docs/SCAN-REPORT-FREEBSD.md)

The source build covers the core packages. The desktop template also includes
prebuilt graphical and audio components. Physical network hardware still needs
tester verification.

## OPNsense 26.7.11 (from official media and public sources)

No prebuilt OPNsense images or binary packages are shipped here. Everything builds strictly from official OPNsense/FreeBSD installation media and pinned upstream sources:

- **Step-by-step build & setup guide:** [docs/OPNSENSE-GUIDE.md](docs/OPNSENSE-GUIDE.md)
- **Source & packaging recipes:** `opnsense-src-snapshot/`
- **Release scan report:** [docs/SCAN-REPORT-OPNSENSE.md](docs/SCAN-REPORT-OPNSENSE.md)
- **Supported matrix (Qubes OS 4.3, early testing):**
  - `sys-net` (`HVM` with PCI passthrough): supported (`sys-net` `PVH` is unsupported because Xen/Qubes OS do not support PCI passthrough in `PVH` mode).
  - `sys-firewall` (`HVM`): supported and live-verified end-to-end.
  - `sys-firewall` (`PVH` via unpatched `edk2-stable202608` `OvmfXen`, zero stubdomain): supported and live-verified end-to-end with `GPT` + UEFI `ESP`.

## How it was built

Most of this code was written by AI coding assistants under human direction and review: mainly Claude
(Anthropic), with OpenAI Codex and Google Antigravity used while preparing Drop 2.2. The security review so far
was also done by AI and is not yet independent; see the tester guide for the two findings dealt with before
this drop. [docs/provenance/](docs/provenance/README.md) describes the tools, models and settings, how complete
the development record is, the sources used, and three worked examples taken from the session records.

## Thanks

Thank you to Arkenoi for technical help, to Unman for his OpenBSD 8.0 template and excellent information in
general, and to Roger Pau Monné for writing and landing the Xen fixes the FreeBSD guests rely on.

## Licences

Each part keeps its upstream's licence. See [LICENSE-NOTES.md](LICENSE-NOTES.md).

This is an independent project. It is not part of, or endorsed by, the Qubes OS or OpenBSD projects.
