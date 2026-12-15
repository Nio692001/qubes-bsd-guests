# Drop 2: what changed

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

Versions: kernel 8.0.35.11, Qubes VM agent 0.1.6.20, Qubes GUI agent 0.1.0.12. Upgrade with `qvm-template upgrade openbsd-8`.
