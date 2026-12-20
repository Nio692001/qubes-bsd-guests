# OpenBSD and FreeBSD Drop 3 development

Drop 3 adds separate Wi-Fi and Ethernet controls for OpenBSD and FreeBSD sys-net.
The published Drop 2.2 image does not include this change.

## Using the tray

1. Click the Wi-Fi arcs to see nearby networks. A left click enables a disabled Wi-Fi interface and starts discovery.
   Choose **Scan networks** to refresh the results. Select a protected network
   to open the passphrase dialog. Cancel leaves the connection alone.
   Open networks require a second click on **Join open network**.
2. Click the Ethernet plug and choose **Connect (automatic)** for automatic
   IPv4 and IPv6 configuration. **Disconnect** takes down the selected adapter.
3. Right-click either icon for link information and current IPv4 and IPv6
   addresses without starting a scan. Click the icon again, choose **Close**
   or press Escape to dismiss the window.
4. The mark on each icon shows the link state: a slash means disabled, a cross
   means no carrier or no association, a short bar means unknown, a ring means
   link up without a non-local address, and a filled dot means link up with an
   address. Qubes tints tray icons with the qube's label colour, so read the
   shape rather than the colour. A Wi-Fi join shows **Authenticating...** until
   the link comes up, or reports that it could not join (wrong passphrase or no
   answer) after about 20 seconds. The helper does not test Internet access or
   identify the default route.

The initial Wi-Fi client supports visible networks with printable ASCII names
and either open access or a personal WPA passphrase. It does not save new
profiles. Hidden networks, enterprise authentication, captive portal sign-in
and a static IP editor are outside this build. Automatic Ethernet setup may
change a manually configured adapter.

## Session and privilege boundaries

The OpenBSD session launcher checks for a network provider with no upstream
network qube. Failed database checks skip startup. A root-only controller
launches the tray under the desktop user's account. The two processes share
a private socket pair. The controller checks adapter names, media types and
the requested operation. It never opens the display. No general doas rule
or public control socket is installed.

On OpenBSD the graphical client uses the existing X11 ssh-askpass dialog. It sends the
selected network and passphrase to the controller over the inherited channel.
The controller supplies them to qubes-wifi-key through standard input. The
GUI does not put either value in command arguments or write a profile.
The guest needs the Wi-Fi-enabled core package for joining networks.

## Build and test

Apply [GUI patches 0001 through 0006](../common/gui-agent-bsd/) in order before
following the [GUI build instructions](TESTER-GUIDE.md). The GUI package version
is 0.1.0.20. The core version is 0.1.6.23. Set `FW80` to the verified OpenBSD 8.0 firmware directory with both iwm and iwx archives and SHA256.sig for an offline Wi-Fi image. The Drop 2.2 recipe ends at 0003.

Run `sh openbsd/tests/test-drop3-tray.sh` from the repository root to check
patch application and startup. In the patched GUI tree on OpenBSD, run these
tests **only on an isolated Xvfb display** with XTEST, ssh-askpass and no
other tray manager. The X11 test sends synthetic keystrokes to that display.
It uses a simulated controller and never configures an adapter.

```sh
set -eu
export PRIVATE_XVFB_TEST=yes
for test in test-network-scan test-network-control test-network-tray test-network-tray-x11; do
    cc -O2 -Wall -Wextra -Werror -I/usr/X11R6/include -L/usr/X11R6/lib \
        -Wl,-rpath,/usr/X11R6/lib -o "$test" "bsd/gui5/$test.c" -lX11 -lXtst
    "./$test"
done
```

## FreeBSD 15.1

The FreeBSD build takes the shared display and controller sources from patch
0004. Its backend uses net80211, wpa_supplicant and dhclient. A masked X11
dialog handles sign-in on images without ssh-askpass. It supports printable
ASCII input.

Build the FreeBSD GUI agent first. Its recipe is in `freebsd-src-snapshot/build/gui/pkg/`
(release 1's GUI package was prebuilt outside the tree). `GUISRC` is upstream
`qubes-gui-agent-linux` with patches 0001 through 0005 applied in order, `GUICOMMON` is
upstream `qubes-gui-common`, `XROOT` holds the X packages installed with `pkg -r`, and `CAT`
is a verified FreeBSD:15:amd64 `packagesite.pkg`. The package version is 0.1.0.11 (from
`build/gui/pkg/VERSION`, or `PKGVER`). The core agent is 0.1.4.17.

```sh
export GUI_OUT="$(mktemp -d)"
OUT="$GUI_OUT" sh freebsd-src-snapshot/build/gui/pkg/build-gui-freebsd.sh
sh freebsd-src-snapshot/build/gui/install-gui-overlays.sh "$GUI_OUT"
sh freebsd-src-snapshot/build/gui/pkg/build-pkg-freebsd.sh "$GUI_OUT" "$PKGDIR"
```

Then build the tray overlay from the repository root on the FreeBSD builder.

```sh
export OUT="$(mktemp -d)"
CHECK=1 sh freebsd-src-snapshot/build/gui/build-network-tray.sh
export TRAY_ROOT="$OUT"
```

Set `XROOT` when using unpacked X11 dependencies. The template assembler
installs the overlay when `TRAY_ROOT` is supplied. The GUI agent itself also
needs patch 0005 applied to its source before packaging for both systems.
The FreeBSD release 1 package (0.1.0.10) predates that change.

Rebuild the FreeBSD agent package with the updated qubes-uplink and
qubes-wifi-mac scripts. The tray replaces the temporary scan address with
a private address specific to the selected network and boot. It checks the
address before enabling the interface and stops if the change failed.
Run `sh freebsd-src-snapshot/build/gui/test-tray-mac.sh` to verify address
selection and failure handling without touching a physical adapter.
Run `sh freebsd-src-snapshot/build/gui/test-tray-uplink.sh` to exercise
repeat setup during a tray join. The tray waits for wpa_supplicant to
report completed authentication before starting the IPv4 address request.
The panel shows **Authenticating...** during a FreeBSD join. On timeout the
controller stops the Wi-Fi service and requests manual roaming with the
interface enabled. Choose **Scan networks** to refresh the list and retry.

## Hardware checks on 2026-12-17

1. Both systems showed separate windows for Intel Wi-Fi and the USB Ethernet
   dock. OpenBSD identified iwm0 and axen0. FreeBSD identified wlan0 and ue0.
2. OpenBSD joined a protected network and acquired an IPv4 address. The
   revised prompt opened over the list on the same monitor. Enabling the
   unplugged dock changed its status from disabled to no carrier.
3. FreeBSD listed nearby networks and opened the prompt. The first build
   lost the link before acquiring an address. Repeated provider setup could
   recreate wlan0 while a tray join was in progress.
4. After the reset fix, FreeBSD with a randomized address reached the WPA
   four-way handshake twice but never completed it. In a single authorized
   comparison on the same network with the factory address, authentication
   completed, IPv4 and a default route appeared, and the link stayed up
   for 34 seconds before teardown. Randomization was restored and verified.
   This comparison does not distinguish driver behavior from access point
   policy or other differences between attempts. The tray has no automatic
   fallback to the factory address.
5. With the per-network private address enabled, the first FreeBSD join
   timed out. A subsequent protected join completed authentication, acquired
   IPv4 and selected wlan0 as the default route. Repeating qubes-uplink
   preserved the association and lease for at least another 30 seconds.
   The revised authentication label passed a separate native tray test.
6. After 101 consecutive samples with a private address and IPv4, an explicit
   disconnect and reconnect through the running supplicant completed a new
   handshake with the same private address. The gateway replied and the
   connection held for 33 more samples before teardown. After stopping the
   service, manually running the timeout recovery command left the interface
   up in manual roaming mode. A subsequent scan returned six entries.
   This reconnect reused the live session. It did not exercise another
   passphrase entry or verify the cause of the first timeout.

## Pending on hardware

1. Check first-attempt reliability and the authentication label on the Intel 8265.
2. Test Wi-Fi scanning, cancellation, joining, incorrect input and disconnection.
   Confirm the helper reports the actual association and lease state.
3. Test wired automatic configuration and cable removal with Wi-Fi still
   associated. Check both adapters and downstream routing independently.
4. Restart the graphical session and check for duplicates. Verify that a
   downstream qube shows no unwanted icons. The published PVH passthrough
   limitations still apply.
