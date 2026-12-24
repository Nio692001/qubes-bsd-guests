# FreeBSD 15.1 on Qubes OS 4.3: Template Release and From-Source Guide

Status: **early testing, Qubes OS 4.3 only.** Not ready for daily use or production networks yet.

**Build and security notice:** Much of the Qubes guest integration code and packaging in this project was written with AI coding assistance under human direction and review. Security and correctness checks so far were also performed by AI and offline/build-host test harnesses; no independent external security audit has been completed yet.

This guide follows the two-track layout used across the `qubes-bsd-guests` releases:

1. **Track 1 (premade template):** install the signed `qubes-template-freebsd-15` (`15.1.0-1`) Qubes template Package Manager (`RPM`) with Graphical User Interface (`GUI`), audio, `xenballoon(4)`, Universal Serial Bus (`USB`) passthrough, and dual Hardware Virtual Machine (`HVM`) + Paravirtualized Hardware (`PVH`) boot support.
2. **Track 2 (from official media and public sources):** verify official FreeBSD `15.1-RELEASE` installation media, compile the patched Xen kernel and core Qubes VM agent (`qubes-vm-agent` without prebuilt audio/user-tools) from pinned public sources inside a FreeBSD build qube with zero prebuilt binaries, install standalone `.pkg` archives for headless/netvm guests (`HVM` or `PVH`), or build optional `OvmfXen` firmware.

---

## 1. Support matrix (Track 1 template and Track 2 packages)

| Role | Virtualization mode | Support status | Notes |
| --- | --- | --- | --- |
| TemplateVM / AppVM | `HVM` (default, SeaBIOS on GUID Partition Table (`GPT`)) | Track 1 AppVM boot and xterm launch verified | Boots `/boot/kernel.qubes/kernel` (`15.1.0.5`), `qubes-vm-agent` (`0.1.4.19`), `qubes-vm-gui-agent` (`0.1.0.13`, Track 1 template), `doas` (`6.4_1`, Track 1 template), audio (`sndio` + `virtual_oss`, Track 1), memory balancing (`meminfo-writer`), TRIM (`ufs-trim.sh`), `qvhci.ko` USB attach |
| TemplateVM / AppVM | `PVH` (via unpatched `OvmfXen`, zero stubdomain) | Track 1 AppVM boot and xterm launch verified | Uses the same `GPT` + EFI System Partition (`ESP`) disk via `/usr/local/sbin/qubes-fbsd-kernel enable pvh`; requires building `edk2-stable202608` `OvmfXen` for `dom0`; clean rollback via `qubes-fbsd-kernel enable hvm` |
| `sys-firewall` | `HVM` and `PVH` (`OvmfXen`) | Firewall routing still needs separate verification | Uses `qubes-firewall-pf`, `xl devd`, `vif-route-qubes` v5 (`hw.xnb.hotplug_wait=1`), and `qubes.UpdatesProxy` (`127.0.0.1:8082`) |
| `sys-net` | `HVM` | Experimental | Includes wired/Wi-Fi uplink helpers (`qubes-uplink`, `qubes-wifi-mac`, `qubes-ipv6-privacy`, `qubes-dns-watch`); **real physical Network Interface Controller (`NIC`) Peripheral Component Interconnect (`PCI`) passthrough awaits external tester confirmation** |
| `sys-net` | `PVH` | **Unsupported** | Xen and Qubes OS do not support `PCI` device passthrough in `PVH` mode; keep `sys-net` in `HVM` |

**Scope of `freebsd-src-snapshot/` vs. Track 1 template:** The clean-room Track 2 build recipe in `freebsd-src-snapshot/` produces only the **core headless/netvm packages** (`qubes-vm-agent` `0.1.4.19` without prebuilt audio or GUI user-tools, and `qubes-vm-kernel-xen` `15.1.0.5` with `FULL_MODULES=1`), plus optional `OvmfXen` firmware (`ovmfxen/build-ovmfxen.sh`). The separate template assembler (`build/image/mkimg-tmplx-freebsd-rel.sh`) is the **Track 1 full desktop template assembler**: it cannot run from Track 2's core package outputs alone and requires an already-prepared FreeBSD 15.1 Qubes `GPT`+`ESP` base image (`BASE_IMG`), a `qubes-vm-agent` build supplied with `AUDIO=` (`sndio` + `virtual_oss` binaries), a `qubes-vm-gui-agent` package (`0.1.0.13`), and FreeBSD's `doas-6.4_1.pkg` (`security/doas`). Since Drop 3 the GUI package recipe is in the tree: `build/gui/pkg/` builds it from upstream `qubes-gui-agent-linux` with `common/gui-agent-bsd` patches 0001 to 0006 (see section 4 and `docs/DROP3.md`). Audio source and rc files (`guest/audio/`) remain included for inspection alongside the Track 2 sources.

**Verification scope.** On 17 December 2026, application qubes created from the Track 1 image booted in HVM and PVH on Qubes OS 4.3. Both passed post-install, graphical session, xterm launch and installed package checks. The audio service accepted 16 KiB of silence in each mode. These tests used offline qubes and did not check routing, physical network devices, audible playback or the microphone. The disk extracted from the unsigned RPM matched the tested input. The separate native build checks and two-template repository rehearsal also passed.

---

## 2. Track 1 — Install the premade signed template (`freebsd-15`)

(Available once the signed binary release is published to `qubes-bsd-guests.repo` after live Qubes `HVM`/`PVH` verification.)

### 2a. Configure the repository and verify the GNU Privacy Guard (`GnuPG`) key (`dom0`)

Download `qubes-bsd-guests.repo` and `RPM-GPG-KEY-qubes-bsd-guests` in a dedicated download qube from `https://nio692001.github.io/qubes-bsd-guests/`, copy them to `dom0` via `qvm-run --pass-io`, and install them:

```sh
sudo cp qubes-bsd-guests.repo /etc/qubes/repo-templates/
sudo cp RPM-GPG-KEY-qubes-bsd-guests /etc/qubes/repo-templates/keys/
gpg --show-keys /etc/qubes/repo-templates/keys/RPM-GPG-KEY-qubes-bsd-guests
```

Verify that the primary fingerprint matches `68A2907FEDF3499F11AC01172B878FCC2AE93423` and the signing subkey matches `983BF3F363E1F669CF4A3BB3194A4118655619FB` before installing templates.

### 2b. Install `freebsd-15` and create an AppVM (`dom0`)

```sh
qvm-template list --available --repoid=qubes-bsd-guests
qvm-template install freebsd-15
qvm-prefs freebsd-15 memory 2048
qvm-prefs freebsd-15 qrexec_timeout 240
```

Create a green test AppVM:

```sh
qvm-create --template freebsd-15 --label green fbsd-test
qvm-prefs fbsd-test memory 2048
qvm-prefs fbsd-test qrexec_timeout 240
qvm-start fbsd-test
qvm-run fbsd-test xterm
```

### 2c. Optional `PVH` mode on the same disk (`OvmfXen`, zero stubdomain)

1. Build and install unpatched `edk2-stable202608` `OvmfXen` firmware in `dom0` as `/var/lib/qubes/vm-kernels/ovmfxen-202608/` (see Section 3c).
2. Inside the FreeBSD template (or StandaloneVM), configure the EFI boot target (`console="efi"`, `autoboot_delay="-1"`, `kernel="kernel.qubes"`) and shut down:

```sh
/usr/local/sbin/qubes-fbsd-kernel enable pvh
poweroff
```

3. In `dom0` (never use `PVH` for `sys-net` if it has `PCI` devices attached):

```sh
qvm-shutdown --wait <qube>
qvm-prefs <qube> virt_mode pvh
qvm-prefs <qube> kernel ovmfxen-202608
qvm-start <qube>
```

4. To return to default SeaBIOS `HVM`: inside the guest run `/usr/local/sbin/qubes-fbsd-kernel enable hvm` and `poweroff`, then in `dom0`:

```sh
qvm-prefs <qube> virt_mode hvm
qvm-prefs <qube> kernel ""
qvm-start <qube>
```

---

## 3. Track 2 — Build and install from official FreeBSD 15.1 media and public sources

Perform downloads and cryptographic checks inside a dedicated download or disposable qube before trusting any artifact.

### 3a. Phase 0 — Verify official FreeBSD 15.1 media and upstream source pins

FreeBSD publishes separate signed checksum files for installation ISOs versus VM disk images under the official [FreeBSD 15.1-RELEASE signatures catalogue](https://www.freebsd.org/releases/15.1R/signatures/) and [release announcement](https://www.freebsd.org/releases/15.1R/announce/). Download all verification artifacts in a dedicated download or disposable qube:

1. Official FreeBSD Security Officer OpenPGP key: `https://www.freebsd.org/security/` — verify the primary fingerprint `0BE3 3275 D74C 953C 79F8 1107 D9AD 2A18 0574 74CB` independently against at least two official FreeBSD references (such as `https://www.freebsd.org/security/` and the FreeBSD Handbook OpenPGP Keys appendix) before importing `freebsd-security-officer.asc` into an isolated keyring and trusting any signature.
2. Signed release announcement (`announce.asc`): `https://www.freebsd.org/releases/15.1R/announce.asc`
3. Signed VM image checksums (`CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64-vm.asc`): `https://www.freebsd.org/releases/15.1R/checksums/CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64-vm.asc` (for `FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz` under `https://download.freebsd.org/releases/VM-IMAGES/15.1-RELEASE/amd64/Latest/`)
4. Signed installer ISO checksums (`CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64.asc`): `https://www.freebsd.org/releases/15.1R/checksums/CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64.asc` (for `FreeBSD-15.1-RELEASE-amd64-disc1.iso` under `https://download.freebsd.org/releases/ISO-IMAGES/15.1/`)
5. System source tarball `src.txz`: prefer taking `/usr/freebsd-dist/src.txz` and `/usr/freebsd-dist/MANIFEST` directly from the verified `FreeBSD-15.1-RELEASE-amd64-disc1.iso` installation ISO, or download `https://download.freebsd.org/releases/amd64/15.1-RELEASE/src.txz` alongside `MANIFEST` and cross-check `MANIFEST` against `/usr/freebsd-dist/MANIFEST` from the authenticated ISO as well as `freebsd-src-snapshot/pins/files/FreeBSD-15.1-MANIFEST`.

Authenticate the signing key fingerprint in an isolated `GNUPGHOME` first, terminate immediately if any signature verification, decryption, reference comparison, or checksum check fails, and extract only authenticated signed text before verifying the downloaded image(s) and `src.txz` (omit only the unselected VM-image or ISO media line if you downloaded only one installation medium, while keeping `announce.asc`, the matching `.asc` verification/decrypt, and `MANIFEST`/`src.txz` verification):

```sh
(
  set -eu
  FREEBSD_SO_FPR="0BE33275D74C953C79F81107D9AD2A18057474CB"
  K=$(mktemp -d) && [ -n "$K" ] && [ -d "$K" ] || exit 1
  trap 'rm -rf "$K"' EXIT
  chmod 700 "$K" || exit 1

  # 1. Import and authenticate the FreeBSD Security Officer key in an isolated keyring:
  GNUPGHOME="$K" gpg --batch --import freebsd-security-officer.asc || exit 1
  gpg_fpr_out=$(GNUPGHOME="$K" gpg --with-colons --fingerprint) || exit 1
  fprs=$(printf '%s\n' "$gpg_fpr_out" | awk -F: '$1=="pub"{p=1; next} p && $1=="fpr"{print $10; p=0}') || exit 1
  [ "$fprs" = "$FREEBSD_SO_FPR" ] || { echo "FreeBSD Security Officer key fingerprint mismatch" >&2; exit 1; }

  # 2. Remove stale outputs, verify signatures, and decrypt only authenticated payloads:
  rm -f CHECKSUM.SHA256-vm CHECKSUM.SHA256-iso || exit 1
  GNUPGHOME="$K" gpg --verify announce.asc || exit 1
  GNUPGHOME="$K" gpg --verify CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64-vm.asc || exit 1
  GNUPGHOME="$K" gpg --output CHECKSUM.SHA256-vm --decrypt CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64-vm.asc || exit 1
  GNUPGHOME="$K" gpg --verify CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64.asc || exit 1
  GNUPGHOME="$K" gpg --output CHECKSUM.SHA256-iso --decrypt CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64.asc || exit 1

  # 3. Fail closed unless local reference files match the authenticated checksum/manifest lists:
  diff -u CHECKSUM.SHA256-vm freebsd-src-snapshot/pins/files/FreeBSD-15.1-CHECKSUM.SHA256 || exit 1
  diff -u MANIFEST freebsd-src-snapshot/pins/files/FreeBSD-15.1-MANIFEST || exit 1

  # 4. Verify the downloaded media (VM raw image and/or installer ISO) and src.txz strictly:
  vm_line=$(grep -F 'SHA256 (FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz) =' CHECKSUM.SHA256-vm) || exit 1
  [ -n "$vm_line" ] && [ "$(printf '%s\n' "$vm_line" | wc -l)" -eq 1 ] || exit 1
  printf '%s\n' "$vm_line" | sha256sum -c --strict - || exit 1

  iso_line=$(grep -F 'SHA256 (FreeBSD-15.1-RELEASE-amd64-disc1.iso) =' CHECKSUM.SHA256-iso) || exit 1
  [ -n "$iso_line" ] && [ "$(printf '%s\n' "$iso_line" | wc -l)" -eq 1 ] || exit 1
  printf '%s\n' "$iso_line" | sha256sum -c --strict - || exit 1

  src_line=$(awk '$1=="src.txz" {print $2 "  " $1; found=1; exit} END {exit !found}' MANIFEST) || exit 1
  [ -n "$src_line" ] || exit 1
  printf '%s\n' "$src_line" | sha256sum -c --strict - || exit 1
) || exit 1
```

Expected authenticated digests (`15.1-RELEASE` `amd64`):

1. `FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz` (`CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64-vm.asc`): `a8e2c0f8331be615ef008c167069076833a417e968ff6b7d8e83b4ac762e9409`
2. `FreeBSD-15.1-RELEASE-amd64-disc1.iso` (`CHECKSUM.SHA256-FreeBSD-15.1-RELEASE-amd64.asc`): verify against the decrypted `CHECKSUM.SHA256-iso` line above.
3. `src.txz` (`MANIFEST`): `cf5762da53fd52e1eaf0f9ceee9bf58cbe314c821031d0d9ffa76823185a89e1`

Pinned upstream build inputs verified automatically by `freebsd-src-snapshot/`:

| Component | Upstream source | Pinned commit / digest |
| --- | --- | --- |
| FreeBSD kernel & system source | FreeBSD `15.1-RELEASE` `src.txz` | `cf5762da53fd52e1eaf0f9ceee9bf58cbe314c821031d0d9ffa76823185a89e1` + 11 Xen patches (`series/freebsd-src/`) |
| Xen vchan headers/source | `xen-4.21.0.tar.gz` | `6b92967972576c87e210e4a3b9d6f3cf0080739971efcf3c114fe07a2681fe92` + calloc & close-unmap patches |
| `qubes-core-vchan-xen` | `QubesOS/qubes-core-vchan-xen` | Tag `mm_462339ee` (`462339ee7b81cab34255c3ea73f4de16c45c9892`) |
| `qubes-core-qubesdb` | `QubesOS/qubes-core-qubesdb` | Tag `mm_54ce9b26` (`54ce9b261b96270d4b68970deff36c32b77d72c4`) + patches `0001`–`0002` |
| `qubes-core-qrexec` | `QubesOS/qubes-core-qrexec` | Tag `mm_662cbf08` (`662cbf08f7433633470d34b5cd05676b035c609f`) + patches `0001`–`0007` |
| `qubesagent/firewall.py` | `QubesOS/qubes-core-agent-linux` (`release4.3`, `e1cf5585`) | `1c7f00bc60cbb5b6d240e46fa70815665607ccc0cb4e8f8f96eb90005c75396d` |
| `OvmfXen` (`PVH` only) | `https://github.com/tianocore/edk2.git` tag `edk2-stable202608` | `2970e5699ba6267f3384ffab20f96647578aebc8` (unpatched) |

To verify signed Qubes OS git tags during the agent build (`VERIFY_TAGS=1`), import the Qubes Master Signing Key (`427F11FD0FAA4B080123F01CDDFA1A3E36879494`) and Qubes developer keys into your build qube `GnuPG` keyring first.

### 3b. Phase 1 — Prepare a FreeBSD `15.1-RELEASE` build qube (`HVM`)

1. In `dom0`, create an `HVM` StandaloneVM (`fbsd-build`) with enough disk space for `src.txz` extraction and kernel compilation (`24G`+ recommended):

```sh
qvm-create --class StandaloneVM --property virt_mode=hvm --label orange fbsd-build
qvm-prefs fbsd-build kernel ""
qvm-prefs fbsd-build memory 4096
qvm-prefs fbsd-build maxmem 4096
qvm-prefs fbsd-build vcpus 4
qvm-prefs fbsd-build netvm sys-firewall
qvm-volume resize fbsd-build:root 24G
```

2. Install FreeBSD `15.1-RELEASE` from the verified official ISO (`GPT` + `UEFI` `ESP` + `UFS`) or write the verified decompressed `FreeBSD-15.1-RELEASE-amd64-ufs.raw` image to the VM root volume. Ensure dual console or VGA console access works during install.
3. Because a stock FreeBSD install has no Qubes agents yet and `sys-firewall` uses static point-to-point routing (no Dynamic Host Configuration Protocol (`DHCP`) server), read `qvm-prefs fbsd-build ip` and `qvm-prefs fbsd-build visible_gateway` in `dom0` and bring `xn0` up inside `fbsd-build`:

```sh
ifconfig xn0 inet <ip>/32 up
route add -host <visible_gateway> -iface xn0
route add default <visible_gateway>
printf 'nameserver 10.139.1.1\nnameserver 10.139.1.2\n' > /etc/resolv.conf
```

4. Install build dependencies inside `fbsd-build`:

```sh
pkg install -y git gmake pkgconf bash python3 xen-tools
```

Copy `freebsd-src-snapshot/` into `fbsd-build` (for example `/root/freebsd-src-snapshot`) alongside the verified `src.txz`.

### 3c. Phase 2 — Offline tests, from-source build, and optional `OvmfXen`

1. Verify offline clean-room build and library checks before downloading git sources:

```sh
cd /root/freebsd-src-snapshot
sh build/test-build-from-source.sh
sh pkg/qubes-vm-agent/test/unit/test-build-lib.sh
```

2. Compile the patched FreeBSD `15.1-RELEASE` `GENERIC` kernel with full modules (`FULL_MODULES=1`) and build the Qubes agents from pinned sources:

```sh
cd /root/freebsd-src-snapshot
FULL_MODULES=1 SRC_TXZ=/path/to/src.txz WORK=/tmp/fbsd-kern \
  sh pkg/qubes-vm-kernel-xen/build-fbsd-kernel-from-source.sh
WORK=/tmp/fbsd-agents sh build/build-agents-from-source.sh
```

(Pass `VERIFY_TAGS=1` to `build-agents-from-source.sh` if your `GnuPG` keyring holds the Qubes developer signing keys.)

3. Package the **core headless/netvm packages** `qubes-vm-agent` (`0.1.4.19`, without prebuilt audio/user-tools) and `qubes-vm-kernel-xen` (`15.1.0.5`), and write relative checksums inside `/tmp/fbsd-out` (so `/tmp/fbsd-out` is not embedded into `SHA256SUMS`):

```sh
mkdir -p /tmp/fbsd-out
FROM_SOURCE=1 LAB_REPO=0 PREVPKG=none F3TAR=none \
  QVHCI_SYSDIR=/tmp/fbsd-kern/src/sys \
  sh pkg/qubes-vm-agent/build-pkg.sh freebsd /tmp/fbsd-agents/agents-root /tmp/fbsd-out
sh pkg/qubes-vm-kernel-xen/build-kern-pkg.sh /tmp/fbsd-kern/out /tmp/fbsd-out 15.1.0.5
(cd /tmp/fbsd-out && sha256sum *.pkg > SHA256SUMS)
```

Notes:
1. `FROM_SOURCE=1` is the default and verifies `libxenvchan.so.4.21` against `BUILD-XENVCHAN.sha256` emitted by `build-agents-from-source.sh`. External `XENVCHAN` overrides require matching the pinned `75418f83` digest (`XENVCHAN_PIN_MODE=pinned`) unless `ALLOW_UNPINNED_XENVCHAN=1` is set explicitly.
2. If you do not want `qvhci.ko` USB passthrough, pass `QVHCI=0` instead of `QVHCI_SYSDIR=...`.
3. `FULL_MODULES=1` installs `/boot/kernel.qubes/*.ko` and generates `linker.hints` via `kldxref` so standalone installs (`pkg add`) have a self-contained module set matching the rebuilt kernel.

4. **Optional (`PVH` only): build `OvmfXen` in a Linux build qube** (skip if already installed in `dom0`):
   In a Linux qube with `gcc`, `make`, `nasm`, `acpica-tools` (`iasl`), `python3`, `git`, and Universal Unique Identifier (`UUID`) headers (`uuid-dev` or `libuuid-devel`):

```sh
rm -rf /tmp/ovmfxen
WORK=/tmp/ovmfxen bash /path/to/freebsd-src-snapshot/ovmfxen/build-ovmfxen.sh
cat /tmp/ovmfxen/out/BUILD.txt
```

Transfer `out/vmlinuz` (`OVMFXEN-RELEASE.fd`) and the 4096-byte zero `out/initramfs` to `dom0`, compare `sha256sum` against `BUILD.txt`, and install:

```sh
sha256sum vmlinuz initramfs
sudo mkdir -p /var/lib/qubes/vm-kernels/ovmfxen-202608
sudo install -m 0644 vmlinuz initramfs /var/lib/qubes/vm-kernels/ovmfxen-202608/
```

### 3d. Phase 3 — Transfer packages to a target FreeBSD 15.1 qube (`HVM` or `PVH`)

Create a target StandaloneVM `fbsd-gw` from verified official FreeBSD `15.1-RELEASE` media (`GPT` + `UEFI` `ESP` + `UFS`, with `bash`, `python3`, and `xen-tools` installed). Confirm `gpart show` on `fbsd-gw` has an `efi` partition holding `/EFI/BOOT/BOOTX64.EFI` (copy `/boot/loader.efi` into `/EFI/BOOT/BOOTX64.EFI` on the `ESP` if absent) before attempting `PVH` later.

1. Place `/tmp/fbsd-out/qubes-vm-agent-0.1.4.19.pkg`, `/tmp/fbsd-out/qubes-vm-kernel-xen-15.1.0.5.pkg`, and `/tmp/fbsd-out/SHA256SUMS` onto a small `FAT32` disk image partitioned with `gpart` in `fbsd-build`, **unmount that transfer filesystem inside `fbsd-build` first**, and attach the transfer disk to `fbsd-gw` via `qvm-block attach fbsd-gw <backend>:<dev>`.
   **Disk safety rule:** On Qubes guests with a private volume, `xbd1` is normally the guest `/rw` private disk (`qubes-rw-setup`) — **never** guess `/dev/xbd1p1` blindly and **never** run destructive `gpart destroy` while any transfer disk is attached. Inspect attachment order, transfer image size, partition layout, and active mounts inside `fbsd-gw` first, then substitute the verified partition name in `XFER_PART` (for example `xbd2p1` when `xbd1` is the private disk, or `xbd1p1` only when confirmed) and stop if `sha256sum -c --strict` fails:

```sh
geom disk list
gpart show
mount
# Set XFER_PART strictly to the verified, unmounted FAT32 transfer partition (never /dev/xbd0 or private xbd1):
XFER_PART=<verified-part>
mkdir -p /mnt && mount -t msdosfs -o ro "/dev/${XFER_PART}" /mnt
(cd /mnt && sha256sum -c --strict SHA256SUMS) || exit 1
```

2. Only after `sha256sum -c --strict SHA256SUMS` succeeds with exit `0`, install `qubes-vm-agent` first and `qubes-vm-kernel-xen` second, verify installed package integrity, unmount `/mnt`, and **detach the transfer disk in `dom0` (`qvm-block detach fbsd-gw <backend>:<dev>`)**:

```sh
pkg add /mnt/qubes-vm-agent-0.1.4.19.pkg
pkg add /mnt/qubes-vm-kernel-xen-15.1.0.5.pkg
pkg check -s qubes-vm-agent qubes-vm-kernel-xen
cd / && umount /mnt
```

Confirm `qvm-block ls fbsd-gw` in `dom0` shows no leftover transfer disk before continuing.

3. Configure guest isolation prerequisites (persistent `devfs` ruleset `qubes_xen=47` for `/dev/xen/*` `0600 root:wheel` and `qubes_agent_enable=YES`) and, **if `fbsd-gw` will provide network (`sys-firewall` / `sys-net`, `provides_network=True`)**, set `hw.xnb.hotplug_wait="1"` in `/boot/loader.conf` BEFORE rebooting (patch `0007` defaults it to `0`, `qubes-fbsd-kernel` does not set it, and `vif-route-qubes` refuses client `vif` attachment without it; plain non-network client qubes keep default `0`):

```sh
grep -q '^\[qubes_xen=47\]' /etc/devfs.rules 2>/dev/null || cat >> /etc/devfs.rules <<'EOF'
[qubes_xen=47]
add path 'xen/*' mode 0600 user root group wheel
EOF
sysrc devfs_system_ruleset=qubes_xen
service devfs restart
sysrc qubes_agent_enable=YES

# Only when fbsd-gw will set provides_network=True (sys-firewall / sys-net):
grep -qx 'hw.xnb.hotplug_wait="1"' /boot/loader.conf 2>/dev/null || echo 'hw.xnb.hotplug_wait="1"' >> /boot/loader.conf
```

4. Select your boot mode inside `fbsd-gw`:
   - **Default `HVM`:**

```sh
/usr/local/sbin/qubes-fbsd-kernel enable hvm
poweroff
```

   - **Optional `PVH` (`OvmfXen`, never for `sys-net`):**

```sh
/usr/local/sbin/qubes-fbsd-kernel enable pvh
poweroff
```

5. Configure `dom0` prefs (`qvm-prefs fbsd-gw qrexec_timeout 240`, plus `virt_mode pvh` & `kernel ovmfxen-202608` if `PVH`, or `virt_mode hvm` & `kernel ""` if `HVM`; for `sys-firewall` also set `qvm-prefs fbsd-gw provides_network True`) and start `fbsd-gw`.

6. **Verify `qrexec` first, lock the root password as required by strict guest isolation, and verify `service qubes_agent status` inside `fbsd-gw`:**
   - First verify from `dom0` that `qvm-run -u root fbsd-gw id` works (do **not** lock the root password until `qrexec` root access or console recovery is verified).
   - Once `dom0` `qrexec` works, lock the root account password (`pw usermod root -w no`) and verify kernel boot, `hotplug_wait` (for `provides_network=True` before attaching any downstream client qube), kernel mode helper, and `service qubes_agent status` (exits `0`):

```sh
# In dom0 first: qvm-run -u root fbsd-gw id
# Then inside fbsd-gw:
pw usermod root -w no
sysctl kern.bootfile hw.xnb.hotplug_wait
/usr/local/sbin/qubes-fbsd-kernel status
service qubes_agent status
/opt/qubes/bin/qubesdb-read /name

# Additional required check on network providers (provides_network=True) before attaching clients:
(
  set -eu
  [ "$(sysctl -n hw.xnb.hotplug_wait)" = 1 ] || { echo "hw.xnb.hotplug_wait != 1" >&2; exit 1; }
  [ -f /var/run/qubes/xl-devd.pid ] && pgrep -U 0 -F /var/run/qubes/xl-devd.pid >/dev/null &&
    pgrep -U 0 -f '^/usr/local/sbin/xl devd' >/dev/null || { echo "xl-devd not running" >&2; exit 1; }
  fwsvc=""
  if fwsvc=$(/opt/qubes/bin/qubesdb-read /qubes-service/qubes-firewall 2>/dev/null); then
    :
  else
    rc=$?
    [ "$rc" -eq 2 ] || { echo "qubesdb-read /qubes-service/qubes-firewall failed (rc=$rc)" >&2; exit 1; }
    fwsvc=1
  fi
  if [ "$fwsvc" != 0 ]; then
    [ -f /var/run/qubes/qubes-firewall.pid ] && pgrep -U 0 -F /var/run/qubes/qubes-firewall.pid >/dev/null &&
      pgrep -U 0 -f '[q]ubes-firewall-pf' >/dev/null || { echo "qubes-firewall not running" >&2; exit 1; }
  fi
) || exit 1
```

Expected: `kern.bootfile=/boot/kernel.qubes/kernel`, `hw.xnb.hotplug_wait=1` on `sys-firewall`/`sys-net` (`0` on non-network client qubes), `enabled: yes (hvm)` or `enabled: yes (pvh)`, and `qvm-run fbsd-gw uname -a` works from `dom0`. Note that `service qubes_agent status` exit `0` verifies `qubesdb-daemon` under `uid 0`, `qrexec-agent` running by PID file with `--no-fork-server`, `/var/run/qubes` `0755`, `/dev/xen/*` `0600`, `devfs` ruleset `qubes_xen (47)`, locked root password, and `qubesdb` reachability, while reporting `xl-devd` and `qubes-firewall` informatively without failing if absent — run the separate network-provider check block above on `sys-firewall`/`sys-net` (`provides_network=True`, accounting for whether Qubes service `qubes-firewall` is disabled via `0`) before attaching any downstream client qube.

7. **Safe rollback & emergency recovery:**
   - **Running guest rollback:** `/usr/local/sbin/qubes-fbsd-kernel disable && poweroff`. If currently in `PVH`, switch `dom0` back (`qvm-prefs fbsd-gw virt_mode hvm && qvm-prefs fbsd-gw kernel ""`) before booting stock `/boot/kernel/kernel`.
   - **Emergency `HVM` recovery:** at the FreeBSD boot menu press `3` ("Escape to loader prompt") and run `unload`, `set module_path="/boot/kernel;/boot/modules"`, `boot /boot/kernel/kernel`.
   - **Emergency `PVH` recovery:** `enable pvh` sets `autoboot_delay="-1"` and `beastie_disable="YES"`, which skips the loader prompt. Force-stop (`qvm-kill fbsd-gw`), switch `dom0` to `HVM` (`virt_mode hvm`, `kernel ""`), attach and boot the official FreeBSD `15.1-RELEASE` live ISO, mount your root partition on `/mnt`, and run `QUBES_ROOT=/mnt /mnt/usr/local/sbin/qubes-fbsd-kernel disable`.

---

## 4. Phase 4 — Template image assembly, updates, and known limits

1. **Track 1 full desktop template assembler (`build/image/mkimg-tmplx-freebsd-rel.sh`):**
   `build/image/mkimg-tmplx-freebsd-rel.sh` is the Track 1 template image assembler and **cannot be run with only the Track 2 headless/netvm core package outputs built in Phase 2**: it requires an already-prepared, cleanly shut down FreeBSD `15.1-RELEASE` Qubes `GPT` base root image (`BASE_IMG` with `freebsd-boot`, `efi` containing `/EFI/BOOT/BOOTX64.EFI`, `freebsd-swap`, `freebsd-ufs`, and Xorg/audio dependencies), plus a `PKGDIR` containing `qubes-vm-kernel-xen-15.1.0.5.pkg`, `qubes-vm-agent-0.1.4.19.pkg` **built with `AUDIO=` (`sndio` + `virtual_oss`)**, `qubes-vm-gui-agent-0.1.0.13.pkg` built with `build/gui/pkg/` (below), and FreeBSD's `doas-6.4_1.pkg` (`security/doas`):

```sh
BASE_IMG=/path/to/base.raw PKGDIR=/path/to/pkgs OUTDIR=/path/to/out \
  LAB_REPO=0 sh build/image/mkimg-tmplx-freebsd-rel.sh
```

   **GUI package (`build/gui/pkg/`, from Drop 3):** on the FreeBSD 15.1 builder, with the agents built and installed under `/opt/qubes` (`libvchan-xen`, `libqubesdb`), `xen-tools` installed, and the X packages installed into a staging root with `pkg -r` (`XROOT`):

```sh
# GUISRC: upstream qubes-gui-agent-linux with common/gui-agent-bsd/0001..0005 applied in order
# GUICOMMON: upstream qubes-gui-common; CAT: a verified FreeBSD:15:amd64 packagesite.pkg
GUISRC=/path/to/qubes-gui-agent-linux GUICOMMON=/path/to/qubes-gui-common XROOT=/path/to/xroot \
  OUT=/tmp/gui-out sh build/gui/pkg/build-gui-freebsd.sh
sh build/gui/install-gui-overlays.sh /tmp/gui-out
GUISRC=/path/to/qubes-gui-agent-linux CAT=/path/to/packagesite.pkg \
  sh build/gui/pkg/build-pkg-freebsd.sh /tmp/gui-out /path/to/pkgs
```

   The version comes from `build/gui/pkg/VERSION` (`0.1.0.13`) or `PKGVER`. The template's network tray overlay is built separately with `build/gui/build-network-tray.sh` and passed to the assembler as `TRAY_ROOT` (see `docs/DROP3.md`).

`mkimg-tmplx-freebsd-rel.sh` verifies `GPT` layout and `/EFI/BOOT/BOOTX64.EFI`, enables TRIM (`ufs-trim.sh`), installs the packages offline, runs `build/base/quiet-login.sh` (preventing login banner corruption of `qrexec` stdout), sets `qubes-fbsd-kernel enable hvm` as the default, purges temporary caches/logs, zeroes free blocks, and emits raw and gzipped `SHA-256` digests.

2. **How updates work:**
   - FreeBSD base errata and ports packages update inside the template via the Qubes updates proxy (`127.0.0.1:8082` when `qubes_updates_proxy` is enabled; `qubes-proxy.conf` uses plain `https` so all requests traverse the proxy while stock `qubes.UpdatesProxy` DNS resolution stays outside the offline template). `/boot/kernel.qubes/` is outside stock base kernel overwrites (`qubes-update-run` preserves it).
   - Qubes packages and kernel (`qubes-vm-agent`, `qubes-vm-kernel-xen`, `qubes-vm-gui-agent`) update via `qvm-template upgrade freebsd-15` (Track 1) or by rebuilding packages from `freebsd-src-snapshot/` (Track 2).

3. **Known limits (early testing):**
   - Prebuilt `audio` binaries (`qubes-audio-agent` / `virtual_oss`) ship inside the Track 1 template RPM; `freebsd-src-snapshot/` provides `guest/audio/` sources. Release 1's GUI package was prebuilt outside this tree; from Drop 3 it is built with `build/gui/pkg/`.
   - Outgoing user-level calls (`qvm-copy`, `qvm-move`, `qvm-open-in-vm`, window icons via `doas`) are enabled by default in graphical AppVMs and Disposable VMs, can be disabled in `dom0` with `qvm-service <qube> qubes-user-doas off` (changes take effect at next boot), and are disabled automatically on TemplateVMs, network qubes, and headless qubes. The Track 1 Release 3 template image includes both `security/doas` (`doas-6.4_1.pkg`, `/usr/local/bin/doas`) and the user-tools archive (`/usr/local/share/qubes/doas.conf.qubes`, `qvm-copy`, `qvm-open-in-vm`, and the `qubes-user-*` wrappers). On Track 2 systems, both prerequisites are required for `qubes-user-doas` to take effect: install `security/doas` (`pkg install doas`) and build `qubes-vm-agent` with `F3TAR=/path/to/user-tools.tar` pointing to the pinned user-tools archive checked by `pkg/qubes-vm-agent/build-pkg.sh` (`3981af1c`; the headless Track 2 recipe sets `F3TAR=none`, omitting `/usr/local/share/qubes/doas.conf.qubes`, so `qubes-user-calls-setup` stays off without that reference file).
   - Report bugs, test results, and hardware `PCI` passthrough findings in the [Qubes OS Forum testing thread](https://forum.qubes-os.org/t/freebsd-openbsd-opnsense-and-redox-os-as-qubes-4-3-guests-near-parity-with-a-linux-qube-looking-for-testers/44607). Report security vulnerabilities privately (do not file public issues with exploit details).
