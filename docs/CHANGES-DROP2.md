# Drop 2.2

`qubes-template-openbsd-8` **8.0.2-3** includes Xen kernel **8.0.35.12**,
VM agent **0.1.6.22** and GUI agent **0.1.0.14**.

1. **Keyboard layout and HVM/PVH Xorg** Xorg and the layout watcher use
   `evdev` rules and the `pc105` model, including when dom0 changes the layout
   while the qube runs. `xorg-qubes.conf.template` declares `CorePointer` and
   `CoreKeyboard` so Xorg does not fall back to a default `kbd` console keyboard,
   and `qubes-run-xorg` preloads `conshim.so` unconditionally on OpenBSD so
   both HVM and PVH guests avoid wscons raw-keyboard console failures.
2. **Session readiness** `qubes.WaitForSession` waits for `/etc/rc.local`
   completion (`/var/run/qubes-rc-done`), a connected GUI agent running as
   root, the X socket and a ready user session. Startup clears stale status.
   Qubes with the GUI disabled skip this wait.
3. **Application menus** `qubes-desktop-run` waits for the application and
   returns its exit status. It honors the working directory, terminal flag
   and system search path. Both the launcher and `qubes.GetAppmenus` accept
   links to regular desktop files and skip broken links and directories.
4. **Command sessions and service privileges** On the path without Pluggable
   Authentication Modules (non-PAM), the qrexec agent calls `setsid()` before
   launching a service or shell so the new process runs in its own session.
   `qubes-supervise` detaches into its own session with job-control process
   groups so agent daemons do not inherit `/etc/rc`'s process group or session,
   and `/etc/qubes/rpc-config/` enforces `force-user='root'` for
   `qubes.PostInstall`, `qubes.SetDateTime`, `qubes.ResizeDisk`,
   `qubes.InstallUpdatesGUI`, `qubes.USBAttach` and `qubes.USBDetach`.
5. **Kernel** Patch 0039 reports the balloon target and actual memory after
   changes of at least 16 MB. Patch 0040 masks event channels before removal
   and prevents a concurrent unmask from reopening a port during teardown.
6. **Virtual channels** The `libxenvchan` fix zero-initializes client and server
   state and checks buffer pointers before unmapping them on early errors.
7. **Boot modes** The same MBR image retains SeaBIOS HVM boot and adds
   `EFI/BOOT/BOOTX64.EFI` on a type `0xef` ESP for optional PVH with OvmfXen
   and zero stubdomains. Xen/Qubes PCI passthrough limits keep `sys-net`
   HVM-only. See [setup and rollback](TESTER-GUIDE.md#optional-pvh-mode).

On 17 December 2026, both HVM and PVH test qubes passed the post-install,
graphical session, xterm launch and process group checks on Qubes OS 4.3.

## Drop 2 changes retained in this release

Thanks to the testers who reported the first four problems below in the forum thread.

- **`pkg_add -u` in the template failed with connection errors** (reported by a tester; also with Whonix or a VPN as the
  update path). Only the Qubes Update tool set the updates proxy; a shell in the template went direct and the template has
  no network. Now a login shell in the template (`su -l`) sets the proxy too. Fixed for the standard updates proxy; please
  tell us whether it works through Whonix or a VPN qube.
- **`qvm-copy` failed for the normal user** (reported by a tester): the user-level calls through `doas` were off unless
  switched on in dom0. They are now on by default in app qubes (not in templates or network qubes); `qvm-service <qube>
  qubes-user-doas off` switches them off.
- **An xterm opened by itself, came back after closing, and appeared instead of the app when starting a halted qube from
  the menu** (reported by a tester): a leftover test session. The session no longer opens a window.
- **Firefox context menus opened shifted upward with an external monitor** (reported by a tester): fix included in GUI
  agent 0.1.0.12 (after dom0 sends the monitor arrangement, the qube now refreshes its screen layout once, as a Linux qube
  does), not yet confirmed on the reporter's setup. If menus still shift, run `xrandr` once in the qube after it starts
  and tell us whether that helps.
- **Security finding 1 (block devices from other qubes) is fixed** in kernel 8.0.35.11: the disk driver keeps memory
  pages a departing disk's provider still holds until it lets go of them.
- **Security finding 2 (firewall rules on network re-attach) is fixed** in agent 0.1.6.20 (network qubes are still not a
  supported use of this template).
- Kernel 8.0.35.11 also passes disk trim (discard) to Qubes' virtual disks and keeps the kernel the qube was running as
  `/bsd.xen.prev` across updates.

## Drop 2.1 (tester feedback follow-up)

- **Template updates (`qubes-update-env` in agent 0.1.6.21):** waits up to 10 seconds for the root-owned Qubes updates
  proxy listener on `127.0.0.1:8082` while verifying ownership on each check, avoiding early connection failures when
  running updates right after startup.
- **Application menu launches (`qubes.StartApp` in GUI agent 0.1.0.13):** exports the full X11/system `PATH`, runs the
  GUI environment hook (`DISPLAY`, `LANG=C.UTF-8`, and per-user D-Bus session), and sets `ENV=/usr/local/share/qubes-gui/kshrc`
  so menu-launched apps match `qubes.VMExec` / `qubes.VMShell` launches.
- **Interactive Korn shell editing (`kshrc` in GUI agent 0.1.0.13):** `qubes.VMShell`, `qubes.StartApp`, and the `vmshell.d`
  GUI hook set `ENV=/usr/local/share/qubes-gui/kshrc`, enabling `emacs` line editing, arrow-key history/navigation bindings,
  and persistent command history (`~/.sh_history`) in interactive OpenBSD `ksh` sessions.
- **Default `iwm(4)` Wi-Fi CLI helpers (`qubes-wifi-key`/`qubes-wifi-join` in agent 0.1.6.21):** includes the root-side
  command-line Wi-Fi helpers by default in `qubes-vm-agent` (`QUBES_WIFI_KEY=no` keeps the non-Wi-Fi variant) while
  enforcing the `sys-net` role check on both join and `--wipe`. (No X11 tray is included in Drop 2.1.)
