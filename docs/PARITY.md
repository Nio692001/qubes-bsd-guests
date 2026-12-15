# OpenBSD 8.0 qube compared with a Linux qube (drop 2)

Score: **20 of 21** rows (a full row counts 1, a partial row 0.5). The Linux qube is the reference and scores 21.

| Capability | OpenBSD 8.0 | Linux qube | Notes |
|---|---|---|---|
| HVM boot | yes | yes | Drop 1 ships HVM |
| PVH boot | yes | yes | Not in drop 2 (needs a dom0 change) |
| Maintainable patch set | yes | yes | Kernel changes as a patch series on OpenBSD 8.0 |
| Xen devices for programs | yes | yes | |
| qubesdb and incoming qrexec | yes | yes | |
| Outgoing qrexec | yes | yes | |
| Network qube role | yes | yes | Not in drop 2 |
| qvm-firewall enforcement | yes | yes | Not in drop 2 |
| Network card passthrough | yes (lab) | yes | Not in drop 2 |
| IPv6 for clients | yes (lab) | yes | |
| Memory balancing | yes | yes | |
| Time sync | yes | yes | |
| GUI agent and clipboard | yes | yes | |
| Audio | yes (lab) | yes | |
| USB and block attach | yes (lab) | yes | |
| Template model, private volume, updates proxy | yes (lab) | yes | |
| Packages and updates | yes | yes | Qubes parts update with new template packages (drop 2) |
| Daemon supervision (fails closed) | yes | yes | |
| Kept by configuration management | yes | yes | |
| Security review | partial | yes | Review done by AI, not yet independent; both findings fixed in drop 2 (see the tester guide) |
| Soak under real traffic | partial | yes | Long-running use is what this drop asks testers for |

"lab" means it passed on our test machines but has had less use than the other rows.
