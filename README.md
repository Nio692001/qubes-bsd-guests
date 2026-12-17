# Qubes OS guests: OpenBSD (tester drop 2.1) & OPNsense 26.7.11 (from source)

Status: **early testing, Qubes OS 4.3 only.** Not for daily use or production networks yet.

This repository holds the source of everything in the OpenBSD 8.0 template for Qubes OS 4.3 that is not
stock OpenBSD: the Xen kernel patch series, the Qubes agents and their build, the GUI agent port, the audio
agent, the user-level file copy and open tools, and the template recipe. It is a source snapshot of tester
drop 2.1. The template package itself is published separately. Other guest systems may follow later.

What the template gives you:

- One template package, `qubes-template-openbsd-8`, with the Qubes agents, the GUI agent and X built in.
- The template runs in **HVM mode** on a stock Qubes 4.3 dom0. No dom0 changes are needed beyond adding the
  template repository.

Start with [docs/TESTER-GUIDE.md](docs/TESTER-GUIDE.md). How the template compares with a Linux qube:
[docs/PARITY.md](docs/PARITY.md). What changed since drop 1: [docs/CHANGES-DROP2.md](docs/CHANGES-DROP2.md).

## Versions in this drop

| Part | Version | Source in this tree |
|---|---|---|
| OpenBSD | 8.0, errata up to 035 | `openbsd/pins/`, `openbsd/kernel-patches/SERIES` |
| Xen kernel (bsd.xen, OpenBSD 8.0 GENERIC.MP with the Xen patch series) | 8.0.35.11 | `openbsd/kernel-patches/`, `openbsd/kernel/` |
| Qubes VM agent | 0.1.6.21 | `openbsd/agent/`, `openbsd/agent-build/`, `common/qrexec-bsd/`, `openbsd/user-qrexec/`, `common/audio-sndio/` |
| Qubes GUI agent | 0.1.0.13 | `common/gui-agent-bsd/` |
| X | OpenBSD 8.0 X sets (xbase, xfont, xserv, xshare) | stock |
| Template recipe | drop 2 | `openbsd/template/` |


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
| `openbsd/kernel-patches/` | the Xen kernel patch series (0001-0033) against OpenBSD 8.0 sys plus errata, and how to apply it |
| `openbsd/kernel/` | the kernel package recipe (`build-kern.sh`) and the qvhci(4) USB driver sources |
| `openbsd/agent/` | the qubes-vm-agent package: its files, the USB bridge source, `build-pkg.sh`; the service and time-sync files it takes (`svc/`, `time-service/`); the network and firewall scripts in the base image (`base/`) |
| `openbsd/agent-build/` | how the qrexec and qubesdb binaries are built: compat shims, Xen userland subset build, the Xen library patch |
| `openbsd/user-qrexec/` | qvm-copy, qvm-move, qvm-open-in-vm and their root wrappers and doas rules, with the patches to the Qubes sources they build from |
| `openbsd/template/` | the recipe that makes the tester template image |
| `openbsd/pins/` | pinned upstream inputs (OpenBSD release, Qubes tags, Xen, packages) |
| `opnsense-src-snapshot/` | OPNsense 26.7.11 from-source guest runtime, Xen kernel patches, agent build recipes, `OvmfXen` builder, and pinned inputs |
| `common/qrexec-bsd/` | patches to qubes-core-qrexec and qubes-core-qubesdb |
| `common/gui-agent-bsd/` | the GUI agent port, as a patch series against qubes-gui-agent-linux |
| `common/audio-sndio/` | the audio agent: a Qubes device for sndio |
| `docs/` | tester guide, parity table, install steps, upstream reports, keys, OPNsense from-source guide ([docs/OPNSENSE-GUIDE.md](docs/OPNSENSE-GUIDE.md)), and OPNsense scan report ([docs/SCAN-REPORT-OPNSENSE.md](docs/SCAN-REPORT-OPNSENSE.md)) |
| `dom0/` | the repository file for dom0 |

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

Most of this code was written with an AI coding assistant (Claude) under human direction and review. The
security review so far was also done by AI and is not yet independent; see the tester guide for the two
findings dealt with before this drop.

## Thanks

Thank you to Arkenoi for technical help, to Unman for his OpenBSD 8.0 template and excellent information in
general, and to Roger Pau Monné for writing and landing the Xen fixes the FreeBSD guests (a later drop) rely on.

## Licences

Each part keeps its upstream's licence. See [LICENSE-NOTES.md](LICENSE-NOTES.md).

This is an independent project. It is not part of, or endorsed by, the Qubes OS or OpenBSD projects.
