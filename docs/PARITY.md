# OpenBSD 8.0 qube compared with a Linux qube (Drop 2.2)

Target package `qubes-template-openbsd-8` 8.0.2-3 contains kernel 8.0.35.12,
VM agent 0.1.6.22 and GUI agent 0.1.0.14. This table describes capabilities.
The image booted and launched xterm in HVM and PVH on Qubes OS 4.3. See the
[tester guide](TESTER-GUIDE.md#optional-pvh-mode) for switching modes.

| Capability | OpenBSD 8.0 | Linux qube | Notes |
|---|---|---|---|
| HVM boot | yes | yes | Default SeaBIOS boot from the MBR |
| PVH boot | yes | yes | Optional OvmfXen firmware, zero stubdomains, same disk with a populated ESP |
| Maintainable patch set | yes | yes | Kernel changes as a patch series on OpenBSD 8.0 |
| Xen devices for programs | yes | yes | |
| qubesdb and incoming qrexec | yes | yes | |
| Outgoing qrexec | yes | yes | |
| Network qube role | yes | yes | Outside the template test scope |
| qvm-firewall enforcement | yes | yes | Outside the template test scope |
| Network card passthrough | HVM only | yes | Xen/Qubes PCI passthrough limits keep `sys-net` HVM-only |
| IPv6 for clients | limited testing | yes | |
| Memory balancing | yes | yes | Guest console reports target and actual memory |
| Time sync | yes | yes | |
| GUI agent and clipboard | yes | yes | |
| Audio | limited testing | yes | |
| USB and block attach | limited testing | yes | |
| Template model, private volume, updates proxy | limited testing | yes | |
| Packages and updates | yes | yes | Qubes parts update with new template packages (drop 2) |
| Daemon supervision (fails closed) | yes | yes | |
| Kept by configuration management | yes | yes | |
| Security review | partial | yes | Review done by AI, not yet independent; both findings fixed in drop 2 (see the tester guide) |
| Soak under real traffic | partial | yes | Long-running use is what this drop asks testers for |

“Limited testing” indicates less use than the other rows.
