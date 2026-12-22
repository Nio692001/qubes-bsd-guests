# OPNsense 26.7.11 on Qubes OS 4.3 from Official Media and Public Sources

Status: **early testing, Qubes OS 4.3 only.** Not ready for daily use or production networks yet.

**Build and security notice:** Much of the Qubes guest integration code and packaging in this snapshot was written with AI coding assistance under human direction and review. Security and correctness reviews so far were also performed by AI and offline/bench harnesses; no independent external security audit has been completed yet.

This guide lets you set up OPNsense `26.7.11` on Qubes OS `4.3` from official OPNsense installation media and public upstream sources only, with no prebuilt VM images or binary packages.

## 1. Support matrix (`sys-net` and `sys-firewall`, `HVM` and `PVH`)

| Role | Virtualization mode | Support status | Summary |
| --- | --- | --- | --- |
| `sys-net` | Hardware Virtual Machine (`HVM`) | Supported | Verified live with fenced guest-local virtual uplink (`epair`), simulated `50-qubes-newwanip` reload, Unbound Domain Name System (`DNS`) loopback redirect, `qvm-firewall`, and Web GUI over `qubes.ConnectTCP+443`; **real physical Network Interface Controller (`NIC`) passthrough via Peripheral Component Interconnect (`PCI`), real Internet Service Provider (`ISP`) Dynamic Host Configuration Protocol (`DHCP`) renewals, and `qubes.UpdatesProxy` in `sys-net` mode await unfenced tester confirmation** |
| `sys-net` | Paravirtualized Hardware (`PVH`) | **Unsupported** | Xen and Qubes OS do not support `PCI` passthrough in `PVH` mode; use `HVM` for `sys-net` |
| `sys-firewall` | `HVM` | Supported | Verified live end-to-end with downstream Linux clients, `qvm-firewall` persistence across OPNsense filter reloads, `qubes-firewall` default-enabled behavior, `qubes.UpdatesProxy`, `qubes.ConnectTCP+443`, and clean rollback |
| `sys-firewall` | `PVH` (via `OvmfXen`) | Supported | Verified live end-to-end with zero QEMU stubdomain, downstream Linux clients, `qvm-firewall` reload persistence, and `qubes.ConnectTCP+443` (upgraded Nano image + second `ESP` disk); requires building unpatched `OvmfXen` firmware for `dom0` and having a GUID Partition Table (`GPT`) EFI System Partition (`ESP`) on disk |

## 2. Phase 0 — Verify official media and upstream sources

All source hashes and commits are pinned inside `opnsense-src-snapshot/pins/`. Perform downloads and cryptographic checks inside a dedicated disposable or download qube.

### 2a. Official OPNsense 26.7 media

Download the checksum file, public key, signature, and image from an official OPNsense mirror (`pins/opnsense-26.7-image/README`):

1. **Recommended for both `HVM` and `PVH`:** `OPNsense-26.7-dvd-amd64.iso.bz2`
   - Secure Hash Algorithm 256-bit (`SHA-256`): `95cafedda6d5b22ce832e249dc2309110fbee19f813ad78cf28bb3d387186bfb`
   - Gives an interactive installer where you can select `GPT` partitioning with a Unified Extensible Firmware Interface (`UEFI`) `ESP`, which works in both `HVM` and `PVH`.
2. **Alternative preinstalled serial/VGA image:** `OPNsense-26.7-nano-amd64.img.bz2`
   - `SHA-256`: `28d5e2f37e40d87468a924e3006ef10e2ddc6de485b85333d9e3958c84d0cb9d`
   - Uses bare Unix File System (`UFS`) with no `ESP`; boots directly in `HVM`, or in `PVH` using a small second disk holding `/EFI/BOOT/BOOTX64.EFI` and `loader.env` (Section 5c).

Independently check `OPNsense-26.7.pub` against an official OPNsense announcement, blog post, or `https://github.com/opnsense/changelog`, decode the Base64 `.sig` file to binary, verify the checksum list, and enforce strict `SHA-256` matching against the authenticated checksum file (substitute `OPNsense-26.7-nano-amd64.img.bz2` if taking the Nano path):

```sh
openssl base64 -d -in OPNsense-26.7-checksums-amd64.sha256.sig \
  -out OPNsense-26.7-checksums-amd64.sha256.sig.bin && \
openssl dgst -sha256 -verify OPNsense-26.7.pub \
  -signature OPNsense-26.7-checksums-amd64.sha256.sig.bin \
  OPNsense-26.7-checksums-amd64.sha256 && \
grep -F '(OPNsense-26.7-dvd-amd64.iso.bz2)' OPNsense-26.7-checksums-amd64.sha256 | sha256sum -c --strict -
```

Only after confirming the commands above exit `0` and print `Verified OK` followed by `OPNsense-26.7-dvd-amd64.iso.bz2: OK`, decompress the image:

```sh
bunzip2 OPNsense-26.7-dvd-amd64.iso.bz2
```

### 2b. Pinned upstream build inputs

The build scripts in `opnsense-src-snapshot/` automatically verify every fetched commit or hash against `pins/`:

| Component | Upstream source | Pinned commit / digest |
| --- | --- | --- |
| OPNsense kernel source | `https://github.com/opnsense/src` tag `26.7.11` | `650e2eeef1259d7f464e71df1cf5bbf10e31f71a` + 10 Xen patches (`pkg/opn-kernel/series/`) |
| Xen vchan headers/source | `xen-4.21.0.tar.gz` | `6b92967972576c87e210e4a3b9d6f3cf0080739971efcf3c114fe07a2681fe92` + calloc & unmap patches |
| `qubes-core-vchan-xen` | `QubesOS/qubes-core-vchan-xen` | Tag `mm_462339ee` (`462339ee7b81cab34255c3ea73f4de16c45c9892`) |
| `qubes-core-qubesdb` | `QubesOS/qubes-core-qubesdb` | Tag `mm_54ce9b26` (`54ce9b261b96270d4b68970deff36c32b77d72c4`) + patches `0001`–`0002` |
| `qubes-core-qrexec` | `QubesOS/qubes-core-qrexec` | Tag `mm_662cbf08` (`662cbf08f7433633470d34b5cd05676b035c609f`) + patches `0001`–`0007` |
| `qubesagent/firewall.py` | `QubesOS/qubes-core-agent-linux` (`release4.3`, `e1cf5585`) | `1c7f00bc60cbb5b6d240e46fa70815665607ccc0cb4e8f8f96eb90005c75396d` |
| `OvmfXen` (`PVH` only) | `https://github.com/tianocore/edk2.git` tag `edk2-stable202608` | `2970e5699ba6267f3384ffab20f96647578aebc8` (unpatched) |

To verify Qubes signed git tags during the agent build (`VERIFY_TAGS=1`), import the Qubes Master Signing Key (`427F11FD0FAA4B080123F01CDDFA1A3E36879494`) and Qubes developer keys into your build qube GNU Privacy Guard (`GnuPG`) keyring first.

## 3. Phase 1 — Install and upgrade OPNsense 26.7.11 (HVM)

1. In `dom0`, create an `HVM` StandaloneVM for OPNsense (`opnsense-net` or `opnsense-fw`):

```sh
qvm-create --class StandaloneVM --property virt_mode=hvm --label orange opnsense-gw
qvm-prefs opnsense-gw kernel ""
qvm-prefs opnsense-gw memory 2048
qvm-prefs opnsense-gw maxmem 2048
qvm-prefs opnsense-gw vcpus 2
qvm-prefs opnsense-gw qrexec_timeout 240
qvm-volume resize opnsense-gw:root 12G
```

2. Attach temporary network access for the initial OPNsense firmware update, then boot the verified `OPNsense-26.7-dvd-amd64.iso` (for example from a disposable qube `disp-dl`):

```sh
qvm-prefs opnsense-gw netvm sys-firewall
qvm-start --cdrom=disp-dl:/home/user/OPNsense-26.7-dvd-amd64.iso opnsense-gw
```

3. Inside the OPNsense installer (log in as `installer`):
   - Choose **Guided or ZFS/UFS with `GPT` and a `UEFI` `ESP`** if you plan to run `PVH` (`sys-firewall`).
   - Enable dual console (`comconsole,vidconsole` / Serial + VGA) so both Qubes GUI console and `qvm-console-dispvm` work in `HVM`.
   - Finish installation, shut down, remove the installation compact disc read-only memory (`CD-ROM`), and start `opnsense-gw` normally.

4. Because an unmodified OPNsense install does not have Qubes agents yet and Qubes `sys-firewall` uses static point-to-point routing (no `DHCP` server), read the assigned IPv4 address and gateway in `dom0`:

```sh
qvm-prefs opnsense-gw ip
qvm-prefs opnsense-gw visible_gateway
```

Configure `xn0` temporarily inside `opnsense-gw` before updating (either assign `WAN` = `xn0` with static `<ip>/32`, far gateway `<visible_gateway>`, and `DNS` `10.139.1.1` / `10.139.1.2` via console options `1`/`2`, or run these shell commands at option `8`):

```sh
ifconfig xn0 inet <ip>/32 up
route add -host <visible_gateway> -iface xn0
route add default <visible_gateway>
printf 'nameserver 10.139.1.1\nnameserver 10.139.1.2\n' > /etc/resolv.conf
```

Then run console option `12` ("Update from console", or `System -> Firmware -> Updates` in the Web GUI) to update OPNsense to `26.7.11` and reboot. Note: if you left an unconfigured or non-`xn*` interface assigned as `WAN` during installation and later want `Cell 3`/`Cell 4` (`sys-firewall`), see the explicit `--force-xen` transition in Section 5b.

Confirm `/usr/local/sbin/opnsense-version -v` reports `26.7.11` (and `freebsd-version -k` matches `15.1-RELEASE-p8`) before continuing.

## 4. Phase 2 — Build Qubes packages and optional `OvmfXen` from source

Because OPNsense does not ship `clang`, `gmake`, `bash`, or `xen-tools`, build the two FreeBSD `.pkg` archives inside a clean **FreeBSD 15.1 amd64** `HVM` qube installed from official FreeBSD 15.1 media.

### 4a. Prepare the FreeBSD 15.1 build qube

Inside the FreeBSD 15.1 build qube (as `root`):

```sh
pkg install -y git gmake pkgconf bash xen-tools python3
```

Copy `opnsense-src-snapshot/` into the build qube (for example at `/root/opnsense-src-snapshot`).

### 4b. Verify offline unit tests and build cleanly from source

Optional offline check before downloading sources:

```sh
cd /root/opnsense-src-snapshot
sh build/test-build-from-source.sh
sh pkg/qubes-vm-agent/test/unit/test-build-lib.sh
```

Fetch, patch, and compile the OPNsense kernel + modules (`opnsense/src` `26.7.11` + 10 Xen fixes) and the Qubes agents:

```sh
cd /root/opnsense-src-snapshot
WORK=/tmp/opn-kern sh pkg/opn-kernel/build-opn-kernel-from-source.sh
WORK=/tmp/opn-agents sh build/build-agents-from-source.sh
```

(Pass `VERIFY_TAGS=1` to `build-agents-from-source.sh` if your keyring holds the Qubes developer signing keys.)

Create both legacy-manifest-compatible `.pkg` archives for OPNsense (`pkg 2.3.1` compatibility is handled automatically via `pkg/qubes-vm-agent/repo/legacy-manifest.sh`):

```sh
mkdir -p /tmp/opn-out
QVHCI_SYSDIR=/tmp/opn-kern/src/sys \
  sh pkg/qubes-vm-agent/build-pkg.sh opnsense /tmp/opn-agents/agents-root /tmp/opn-out
sh pkg/opn-kernel/pkg/build-kernel-pkg.sh /tmp/opn-kern/out /tmp/opn-out 26.7.11_4
sha256 -r /tmp/opn-out/*.pkg > /tmp/opn-out/SHA256SUMS
```

Notes:
- Clean-room agent builds set `FROM_SOURCE=1`, `LAB_REPO=0`, and `PREVPKG=none` by default; `build-pkg.sh` verifies `libxenvchan.so.4.21` against the `BUILD-XENVCHAN.sha256` file generated by `build-agents-from-source.sh`. Any external `XENVCHAN` override requires matching the pinned `75418f83` digest (`XENVCHAN_PIN_MODE=pinned`) or explicitly setting `ALLOW_UNPINNED_XENVCHAN=1`.
- If you do not need Universal Serial Bus (`USB`) passthrough (`qvhci.ko`), pass `QVHCI=0` instead of `QVHCI_SYSDIR=...`.

### 4c. Optional (`sys-firewall` `PVH` only): build `OvmfXen` and install in `dom0`

In a Linux build qube with `gcc`, `make`, `nasm`, `acpica-tools` (`iasl`), `python3`, `git`, and UUID development headers (`uuid-dev` or `libuuid-devel`):

```sh
rm -rf /tmp/ovmfxen
WORK=/tmp/ovmfxen bash /path/to/opnsense-src-snapshot/ovmfxen/build-ovmfxen.sh
```

`build-ovmfxen.sh` requires a fresh `WORK` directory by default (or clean working tree and submodules at pinned commit `2970e5699ba6267f3384ffab20f96647578aebc8` if `ALLOW_EXISTING_WORK=1` is passed). Record the output checksums (`cat /tmp/ovmfxen/out/BUILD.txt`), transfer `vmlinuz` (`OVMFXEN-RELEASE.fd`) and the 4096-byte zero `initramfs` into `dom0`, verify their `SHA-256` digests, and install them as a selectable `dom0` Xen firmware kernel:

```sh
sudo mkdir -p /var/lib/qubes/vm-kernels/ovmfxen-202608
sudo install -m 0644 vmlinuz initramfs /var/lib/qubes/vm-kernels/ovmfxen-202608/
```

## 5. Phase 3 — Install packages and configure OPNsense role and mode

Transfer `/tmp/opn-out/qubes-vm-agent-opnsense-0.1.3.20.pkg`, `/tmp/opn-out/qubes-vm-kernel-opnsense-26.7.11_4.pkg`, and `/tmp/opn-out/SHA256SUMS` into `opnsense-gw` (for instance via a small `FAT32` disk image partitioned with `gpart` in the build qube and attached with `qvm-block attach`, then `mount -t msdosfs /dev/xbd1p1 /mnt`), verify `sha256`, and install the agent package before the kernel package:

```sh
sha256 -r qubes-vm-agent-opnsense-0.1.3.20.pkg qubes-vm-kernel-opnsense-26.7.11_4.pkg
pkg add qubes-vm-agent-opnsense-0.1.3.20.pkg
pkg add qubes-vm-kernel-opnsense-26.7.11_4.pkg
pkg check -s qubes-vm-agent-opnsense qubes-vm-kernel-opnsense
umount /mnt
```

Then detach the transfer disk in `dom0` (`qvm-block detach opnsense-gw <backend>:<dev>`) before configuring your role below.

Our Qubes kernel installs into `/boot/kernel.pvh/` alongside OPNsense's stock `/boot/kernel/`, so `/boot/kernel.pvh/` is not overwritten by base upgrades; when running manual firmware updates from the shell use `opnsense-update -bp` (never `-k`), or lock the `kernel` set in OPNsense `System -> Firmware -> Status` (the Qubes update runner `qubes-update-run` always passes `-bp`). Your active kernel stays at `/boot/kernel` until `qubes-opn-kernel enable` writes `/boot/loader.conf.local`.

Choose one of the supported cells below.

### 5a. Cell 1 — `sys-net` (`HVM` with physical NIC passthrough)

1. Inside `opnsense-gw`, enable the Qubes kernel in `HVM` mode (keeps your existing serial/VGA console configuration untouched and stages `vif-route-qubes` v5 + `hw.xnb.hotplug_wait="1"`):

```sh
/usr/local/sbin/qubes-opn-kernel enable hvm
poweroff
```

2. In `dom0`, configure `opnsense-gw` as an `HVM` netvm with no upstream `netvm`, disable memory balancing (`maxmem 0`, required for `PCI` passthrough), and attach your Ethernet or Wi-Fi controller (`qvm-pci` lists `<backend>:<bdf>`; add `-o no-strict-reset=true` if your hardware requires it):

```sh
qvm-prefs opnsense-gw virt_mode hvm
qvm-prefs opnsense-gw kernel ""
qvm-prefs opnsense-gw netvm ""
qvm-prefs opnsense-gw provides_network True
qvm-prefs opnsense-gw memory 2048
qvm-prefs opnsense-gw maxmem 0
qvm-pci attach --persistent opnsense-gw dom0:<bdf>
qvm-service opnsense-gw qubes-updates-proxy on
qvm-start opnsense-gw
```

3. Once `opnsense-gw` boots, configure your physical `WAN` interface (e.g., `igc0`, `em0`, `wlan0`) via the OPNsense console or Web GUI:
   - `30-qubes` and `qubes-opnsense-wan` automatically preserve non-`xn*` `WAN` interfaces even if a Xen `netvm` is ever attached temporarily later. (Switching back to a Xen `xn0` `WAN` intentionally requires `/usr/local/bin/php /opt/qubes/bin/qubes-opnsense-wan --force-xen ...`.)
   - When your `WAN` DHCP lease changes at boot or later, OPNsense's `newwanip` / `dns` plugin event (`usr/local/etc/inc/plugins.inc.d/qubes.inc`) invokes `50-qubes-newwanip`, which reloads Packet Filter (`PF`) Network Address Translation (`NAT`), `DNS` redirects, `/qubes-netvm-external-ip`, and signals `qubes-firewall-pf` (`SIGHUP`) without dropping its supervisor.
   - **IPv4 DNS resolver precedence and Unbound (`127.0.0.1:53`):** `qubes-netvm-setup-opnsense` and `qubes-firewall-pf` select upstream IPv4 `DNS` targets in order: (1) valid IPv4 addresses in QubesDB (`/qubes-primary-dns`, `/qubes-secondary-dns`, preferring non-loopback and falling back to `127.0.0.1` if QubesDB lists only loopback), (2) otherwise valid external IPv4 `nameserver` entries in `/etc/resolv.conf`, and (3) `127.0.0.1:53` (Unbound loopback) only when `/etc/resolv.conf` has no valid external IPv4 `nameserver` and lists `127.0.0.1` or `::1`. When loopback is used, configure **Unbound DNS** in the OPNsense GUI to listen on **IPv4 `127.0.0.1:53`** with an **Access List** allowing your Qubes downstream client subnet (e.g. `10.137.0.0/16` / `10.138.0.0/16` `Allow`). Client queries to Qubes virtual DNS (`10.139.1.1`/`10.139.1.2`) tagged `QUBES_DNS` are redirected to `127.0.0.1:53` only when the client's `qvm-firewall` policy permits `DNS`, while direct client access to `127.0.0.1` and all other `to (self)` services stays blocked.

### 5b. Cell 3 — `sys-firewall` (`HVM` with Xen `xn0` uplink)

1. Inside `opnsense-gw`:

```sh
/usr/local/sbin/qubes-opn-kernel enable hvm
poweroff
```

2. In `dom0`:

```sh
qvm-prefs opnsense-gw virt_mode hvm
qvm-prefs opnsense-gw kernel ""
qvm-prefs opnsense-gw netvm sys-net
qvm-prefs opnsense-gw provides_network True
qvm-start opnsense-gw
```

3. On boot, `30-qubes` assigns `xn0` to OPNsense `WAN` using QubesDB `/qubes-ip` and `/qubes-gateway` **when `WAN` in `/conf/config.xml` is unassigned or already uses an available `xn*` interface**; if `WAN` was previously assigned to a non-Xen interface (such as an emulated `NIC` during install or a physical `NIC` from `Cell 1`), `30-qubes` preserves it. In that case, transition explicitly once inside `opnsense-gw` (and reboot):

```sh
set -- --force-xen xn0 "$(/opt/qubes/bin/qubesdb-read /qubes-ip)" \
  "$(/opt/qubes/bin/qubesdb-read /qubes-gateway)"
for k in /qubes-primary-dns /qubes-secondary-dns; do
  d=$(/opt/qubes/bin/qubesdb-read "$k" 2>/dev/null) && [ -n "$d" ] && set -- "$@" "$d"
done
/usr/local/bin/php /opt/qubes/bin/qubes-opnsense-wan "$@"
```

Once `WAN` is on `xn0`, `40-qubes-netvm` puts `vif-route-qubes` v5 live and `50-qubes` starts `qubesdb-daemon`, `qrexec-agent --no-fork-server`, `qubes-firewall-pf` (default **enabled** even when `qubes-firewall` is unset in `qvm-service`), and `xl devd`.

### 5c. Cell 4 — `sys-firewall` (`PVH` via `OvmfXen`, zero stubdomain)

(If transitioning from a non-`xn*` `WAN`, complete the `qubes-opnsense-wan --force-xen` step from Section 5b first.)

1. Ensure the disk boots via `UEFI`:
   - **Standard DVD `GPT` install:** verify `gpart show` lists an `efi` partition containing `/EFI/BOOT/BOOTX64.EFI` (copy from `/boot/loader.efi` if absent).
   - **If you started from `OPNsense-26.7-nano-amd64.img` (bare `UFS`, no `GPT` `ESP`):**
     - First confirm in `dom0` that the package-transfer disk is already detached (`qvm-block ls opnsense-gw`).
     - Create a dedicated `64 MiB` persistent raw volume (for example a `64 MiB` Logical Volume Manager (`LVM`) volume or file-backed block device managed persistently across restarts) and attach it **persistently** to `opnsense-gw` (`qvm-block attach --persistent opnsense-gw <backend>:<esp-dev>`).
     - Inside `opnsense-gw`, positively identify that blank `64 MiB` disk **before** partitioning (`geom disk list` and `gpart show` — confirm `64M`, no existing partitions, and absent from `mount`), set `ESP_DEV=xbd1` (substituting the verified device name), and run:

```sh
ESP_DEV=xbd1   # verify size 64M and empty status via 'geom disk list' and 'gpart show' first
gpart create -s gpt "$ESP_DEV"
p=$(gpart add -t efi -s 60M "$ESP_DEV" | awk '{print $1}')
newfs_msdos -F 16 -L EFISYS "/dev/$p"
mkdir -p /tmp/esp && mount -t msdosfs "/dev/$p" /tmp/esp
mkdir -p /tmp/esp/EFI/BOOT /tmp/esp/EFI/freebsd
cp /boot/loader.efi /tmp/esp/EFI/BOOT/BOOTX64.EFI
printf 'rootdev=disk0:\nvfs.root.mountfrom=ufs:/dev/ufs/OPNsense_Nano ufs:/dev/xbd0a\n' \
  > /tmp/esp/EFI/freebsd/loader.env
grep -q '^vfs\.root\.mountfrom=' /boot/loader.conf.local 2>/dev/null || \
  printf 'vfs.root.mountfrom="ufs:/dev/ufs/OPNsense_Nano ufs:/dev/xbd0a"\n' \
  >> /boot/loader.conf.local
umount /tmp/esp && sync
```

Confirm `qvm-block ls --assignments opnsense-gw` shows the `ESP` disk persistently assigned (and `qvm-block ls opnsense-gw` shows it attached) before switching `virt_mode` to `pvh`.

2. Inside `opnsense-gw`, switch kernel configuration to `PVH` (`console="efi"`):

```sh
/usr/local/sbin/qubes-opn-kernel enable pvh
poweroff
```

3. In `dom0`:

```sh
qvm-prefs opnsense-gw virt_mode pvh
qvm-prefs opnsense-gw kernel ovmfxen-202608
qvm-prefs opnsense-gw kernelopts ""
qvm-prefs opnsense-gw netvm sys-net
qvm-prefs opnsense-gw provides_network True
qvm-start opnsense-gw
```

Note: switching a `PVH` qube back to `HVM` later requires `/usr/local/sbin/qubes-opn-kernel enable hvm` or `disable` before booting SeaBIOS `HVM`, because `console="efi"` disables serial/VGA consoles in `HVM`.

## 6. Phase 4 — Administer the OPNsense Web GUI via `qubes.ConnectTCP`

Downstream client qubes are intentionally blocked by `PF` from reaching the OPNsense Web GUI (`443`) and Secure Shell (`22`). To manage OPNsense safely from a trusted admin qube (`admin-opn`):

1. In `dom0` `/etc/qubes/policy.d/30-user.policy`, allow only port `443`:

```text
qubes.ConnectTCP +443 admin-opn opnsense-gw allow
```

2. Inside `admin-opn`, forward local port `8443` and browse to `https://127.0.0.1:8443/`:

```sh
qvm-connect-tcp 8443:opnsense-gw:443
```

## 7. Phase 5 — Verification and safe rollback

### 7a. Guest and client checks

1. Inside `opnsense-gw`:

```sh
sysctl kern.bootfile hw.xnb.hotplug_wait
kldstat -n pf.ko
kldstat -n qvhci.ko   # omit if built with QVHCI=0
pfctl -s Anchors
pgrep -U 0 -af 'qubesdb-daemon|qrexec-agent|xl devd|qubes-firewall-pf'
/usr/local/sbin/qubes-opn-kernel status
/usr/local/sbin/qubes-opn-netvm status
```

Expected: `kern.bootfile=/boot/kernel.pvh/kernel`, `hw.xnb.hotplug_wait=1`, anchors `qubes-rdr`, `qubes-nat`, `qubes-vif`, `qubes-firewall`, and `qubes-tail` registered, and all four daemons running.

2. Attach a downstream test AppVM (`qvm-prefs test-vm netvm opnsense-gw`):
   - Verify internet reachability (`ping`, `curl https://...`) and `DNS` resolution.
   - Verify `qvm-firewall test-vm` rules enforce by default, survive `configctl filter reload` inside OPNsense, and update dynamically.
   - Verify `curl -k https://<gateway>:443/` from `test-vm` is rejected while `https://127.0.0.1:8443/` works from `admin-opn`.
   - If you enabled `qubes-updates-proxy` on `opnsense-gw`, set a TemplateVM's `netvm` or update proxy policy through `opnsense-gw` and confirm `qubes-updates-proxy` on `127.0.0.1:8082` serves updates while denying `127.0.0.1` targets. (Verified live on `Cell 3`.)

### 7b. Safe rollback and emergency recovery

1. **Clean rollback while `opnsense-gw` is running:**

```sh
/usr/local/sbin/qubes-opn-kernel disable
poweroff
```

This restores your prior `kernel=` / `module_path=` / console lines in `/boot/loader.conf.local` and schedules `qubes-opn-netvm` rollback at next boot. If rolling back from `PVH` (`Cell 4`), **also switch `dom0` back to `HVM`** before starting the stock OPNsense `/boot/kernel`:

```sh
qvm-prefs opnsense-gw virt_mode hvm
qvm-prefs opnsense-gw kernel ""
qvm-start opnsense-gw
```

2. **Emergency recovery if `opnsense-gw` fails to boot in `HVM` (`Cell 1` or `Cell 3`):**
   - At the FreeBSD/OPNsense boot menu, press `3` ("Escape to loader prompt") and boot the stock OPNsense kernel and modules explicitly:

```text
unload
set module_path="/boot/kernel;/boot/modules"
boot /boot/kernel/kernel
```

   - Note: `/boot/kernel.pvh.prev/kernel` is created by `qubes-vm-kernel-opnsense`'s `pre-install` script **only when upgrading an existing `qubes-vm-kernel-opnsense` install** (never on first install) and does not back up `.ko` modules, so `/boot/kernel/kernel` with `/boot/kernel;/boot/modules` is the guaranteed first-install fallback.
3. **Emergency recovery if `opnsense-gw` fails to boot in `PVH` (`Cell 4`):**
   - `qubes-opn-kernel enable pvh` sets `autoboot_delay="-1"` and `beastie_disable="YES"`, which disables the interactive loader prompt in `PVH`.
   - Shut down the qube (`qvm-shutdown --force opnsense-gw` or `qvm-kill opnsense-gw`), switch `dom0` to `HVM` (`qvm-prefs opnsense-gw virt_mode hvm && qvm-prefs opnsense-gw kernel ""`), boot from `OPNsense-26.7-dvd-amd64.iso` live shell, mount your root partition (e.g. `mount /dev/xbd0p3 /mnt` or `xbd0a` on Nano, or import ZFS), and run:

```sh
QUBES_ROOT=/mnt /mnt/usr/local/sbin/qubes-opn-kernel disable
```

   (Or remove the `# >>> qubes-vm-kernel-opnsense`..`# <<<` block in `/mnt/boot/loader.conf.local` and restore lines from `/mnt/var/db/qubes/opn-kernel.saved`.)

## 8. Phase 6 — Current test scope and what still needs tester reports

1. **Verified live in bench testing (`14/14` steps passing, zero kernel panics):**
   - Signed OPNsense package install (`0.1.3.19` + `26.7.11_4`), `pkg check -s`, `qubes-opn-kernel` `HVM` auto-detection, and `disable` rollback.
   - `sys-firewall` `HVM` (`Cell 3`): auto-detected `hvm`, downstream client `qvm-firewall` rules, `configctl filter reload` persistence, `qubes.UpdatesProxy`, `qubes.ConnectTCP+443`, and GUI/SSH isolation.
   - `sys-firewall` `PVH` (`Cell 4` via `OvmfXen`, `0` stubdomain, upgraded Nano image + second `ESP` disk): downstream client `qvm-firewall` rules, `configctl filter reload` persistence, `qubes.ConnectTCP+443`, and GUI/SSH isolation.
   - Fenced `sys-net` `HVM` (`Cell 1` without real `PCI` hardware): `netvm=""` fail-closed block, guest-local `epair` `WAN` + simulated `50-qubes-newwanip` reload + `/qubes-netvm-external-ip`, local Unbound `127.0.0.1:53` redirect with `tag QUBES_DNS` and `specialtarget=dns`, `qubes.ConnectTCP+443`, and rollback (`qubes-opn-kernel disable`). (`qubes.UpdatesProxy` was live-tested on `Cell 3`, not separately re-run on `Cell 1` or `Cell 4`.)
2. **Not yet verified live — tester reports especially welcome on:**
   - **Real physical Ethernet / Wi-Fi `PCI` passthrough in `sys-net` `HVM` (`Cell 1`)** across real `ISP` `DHCP` renewals and hardware resets, plus `qubes.UpdatesProxy` running in `sys-net` mode.
   - **Clean `OPNsense-26.7-dvd-amd64.iso` `GPT`+`ESP` install** upgraded to `26.7.11` and converted directly to `PVH` (`Cell 4`).
   - **Independent Phase 2 builds** cleanly from source inside a fresh FreeBSD `15.1` qube.
3. **Current limitations:**
   - OPNsense does not yet serve `qubes.GetDate` for `clockvm` duty; keep another qube or `dom0` as Qubes' `clockvm` (OPNsense guests sync their own clock from `dom0` unless `clocksync` service is turned on for `NTP`).
   - No graphical agent is installed in OPNsense; use Qubes serial console or `qubes.ConnectTCP+443`.
