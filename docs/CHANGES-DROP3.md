# Drop 3

`qubes-template-openbsd-8` **TODO(version)** targets OpenBSD 8.0 with Xen
kernel **8.0.35.12**, virtual machine (VM) agent **0.1.6.23** and graphical
user interface (GUI) agent **0.1.0.20**.

`qubes-template-freebsd-15` **TODO(version)** targets FreeBSD 15.1 with Xen
kernel **15.1.0.4**, VM agent **0.1.4.18** and GUI agent **0.1.0.12**.

The OPNsense agent package `qubes-vm-agent-opnsense` is **0.1.3.20**
(source tree version 0.1.4.18), with OPNsense kernel **26.7.11_4** unchanged.

1. **Network controls** Network qubes have separate Wi-Fi and Ethernet
   tray icons. Click the arcs to scan and join a visible network. Open
   networks require confirmation. The tray does not save new profiles.
   Click the plug for automatic wired setup. Either menu lets you disconnect.
2. **Tray clicks** When tray windows overlap inside the qube, the GUI
   agent raises the selected window and positions the pointer before
   sending the click so it reaches the right icon.
3. **Link status** Right-click either icon to see the link and addresses
   without scanning. Distinct shapes show the state even when Qubes
   tints the icons. A ring means the link is up with no non-local address.
   A filled dot means it has an address. Neither guarantees Internet access.
4. **Failed joins** The tray shows **Authenticating...** while it waits
   for the link. If the join fails, it reports a wrong passphrase or no
   answer and offers a retry. FreeBSD detects repeated failed handshakes.
5. **FreeBSD passphrase prompt** The prompt takes keyboard focus and
   explains the eight-character minimum if you press **Connect** or Enter
   with too few characters.
6. **FreeBSD Wi-Fi privacy** The tray replaces the temporary scan address
   with a private hardware address specific to the network and boot.
   If it cannot verify the change, it stops before enabling the interface.
7. **FreeBSD connection stability** Repeating network setup preserves
   the Wi-Fi interface during a join. The tray waits for authentication
   before requesting an Internet Protocol version 4 (IPv4) address.
8. **FreeBSD scans** While connected, the tray uses a background scan
   where the driver supports it and otherwise shows cached results.
   A foreground scan could interrupt the connection.
9. **FreeBSD Internet Protocol version 6 (IPv6)** Both tray joins and
   saved Wi-Fi profiles now request router advertisements so the adapter
   can configure IPv6 addresses automatically.
10. **FreeBSD wired setup** Automatic network setup now recognizes
    Universal Serial Bus (USB) Ethernet adapters named `ue0`, `ue1` and
    so on as wired connections and configures IPv4 and IPv6.
11. **OpenBSD network startup** The network qube checks for adapters at
    late startup, including those that are down, and starts IPv4 and IPv6
    configuration separately.
12. **OpenBSD Wi-Fi firmware** The template build can install signed
    Intel `iwm` and `iwx` firmware offline so the first Wi-Fi connection
    does not require a separate firmware download.
13. **USB 3 detection** Both guests now present the correct control packet
    size for USB 3 devices on the virtual USB 2 bus. Both detected the
    ASIX AX88179 Ethernet dock.
14. **Qubes clipboard** Both GUI agents request the selection with a fresh
    timestamp so applications such as xterm accept Ctrl+Shift+C. If an
    application refuses, the agent sends an empty reply to the
    administrative domain (dom0).
15. **FreeBSD GUI package** The source tree now includes the package
    recipe. The package installs without asking the package manager to
    find a separate provider for `libqubesdb.so`.
16. **FreeBSD login files** The template build restores the standard
    `dot.login` and `dot.profile` files for new accounts and checks them
    against the installed package's checksums.
17. **OPNsense agent 0.1.3.20** Only two Drop 3 changes apply to
    OPNsense, which manages its own networking and has no tray. The USB 3
    packet size fix (entry 13) is included: OPNsense now lists the dock,
    but no Ethernet interface appears yet (see DROP3.md). The source in
    `opnsense-src-snapshot` now also has the five `force-user='root'`
    service settings (`qubes.PostInstall`, `qubes.SetDateTime`,
    `qubes.InstallUpdatesGUI`, `qubes.USBAttach`, `qubes.USBDetach`).
    The released 0.1.3.19 package had them, but the published source
    lacked them, so a package built from it ran those services as the
    normal user.

See the [tray guide and hardware results](DROP3.md) for the checks on
17 and 19 December 2026 and the remaining limits.
