# Devices Controller — base firmware design

Date: 2026-12-13
Status: approved by the owner on 2026-12-13
Revision 2: board corrected from Orange Pi Zero (H2+) to **Orange Pi Zero Plus
(H5)** and checked against the vendor's product page.

## 1. Intent

Build a Yocto firmware for an **Orange Pi Zero Plus (Allwinner H5, 64-bit)**
stacked on the **Orange Pi Zero NAS expansion board** with a **32 GB mSATA
SSD**. The result is a minimal, field-updatable base system: it boots from the
SSD, joins the network over Wi-Fi, accepts SSH logins, and can replace its own
root filesystem safely with automatic rollback.

This is a **base platform**. What the box will eventually control or host has
not been decided here; the request is explicitly "for now only a minimal
BusyBox system with SSH". Design choices therefore favour a small, clean
foundation that later features can be added to, not any particular application.

The reference for structure and conventions is the sibling project
`../vacuum_pump_controller` (called "the template"
below). **It targets a different board**: the Orange Pi Zero, a 32-bit H2+
machine, on Yocto scarthgap, booting from an SD card, updated with RAUC. This
project borrows the template's shape (kas build, layer layout, overlay scheme,
SSH flow, documentation pattern). Nothing board-level in the template is proven
on this board.

## 2. Goals

1. U-Boot lives in the board's onboard SPI NOR flash and boots the system with
   no SD card inserted.
2. The SSD holds two read-only SquashFS root slots (A/B) and one ext4 data
   partition.
3. Firmware updates with **SWUpdate**: write the inactive slot, switch to it,
   roll back automatically if the new slot fails to boot.
4. Wi-Fi works (onboard Realtek RTL8189FTV). Ethernet works too.
5. Minimal userland: BusyBox, Dropbear SSH, mDNS, zram swap. Nothing else.
6. The SSD can be provisioned from scratch **through U-Boot over the serial
   cable**, with no SSD-to-PC adapter.
7. Built on **Yocto 6.0 "Wrynose" (LTS)**, reproducibly, inside a container.

## 3. Non-goals (for this piece of work)

- Any application: MQTT broker, Node-RED, dial reader, web UIs.
- SWUpdate's web upload page, its daemon mode, hawkBit/suricatta, delta updates.
- Updating U-Boot through an update file.
- Production hardening: secure boot, signed FIT, dm-verity, managed PKI,
  password policy. The image ships in a development posture, as the template
  does.
- Booting from SD card (the SD slot stays a manual recovery path only).
- The expansion board's other functions: second SATA connector, IR receiver,
  microphone, audio/TV out.
- Graphics (the H5's Mali GPU is unused; the board has no display output of its
  own).
- A full-disk image (`.wic`) and any SD-card installer image.

## 4. Anti-goals (would make it a failure even if it boots)

- A hard-coded `/dev/sdX` anywhere. The SSD is a USB disk; its name can change
  when another USB drive is attached.
- Writes to SPI flash on every normal boot.
- An update path that can leave the board unbootable. Updates never touch
  U-Boot, and the running slot is never written.
- Edits inside upstream layers. All customisation lives in this repo's layer.
- Secrets in git (signing keys, Wi-Fi credentials).

## 5. Hardware facts

Sources: the vendor's product page
(`http://www.orangepi.org/html/hardWare/computerAndMicrocontrollers/details/Orange-Pi-Zero-Plus.html`),
the owner's photos, and the upstream Linux 6.18 and U-Boot 2026.01 sources.

| Item | Fact | Source |
|---|---|---|
| Board | Orange Pi Zero Plus | owner, vendor page |
| SoC | Allwinner H5, quad-core 64-bit Cortex-A53 (sun50i) | vendor page |
| RAM | 512 MB DDR3 | vendor page |
| SPI NOR | 2 MB. Chip marking reads Macronix `MX25L1606E` (16 Mbit); the upstream device tree for this board names the same chip. | vendor page, photo, kernel source |
| Wi-Fi | Realtek RTL8189FTV, 802.11 b/g/n, SDIO, external antenna fitted | vendor page, photo |
| Ethernet | 10/100/1000 Mbit, external PHY | vendor page, kernel source |
| USB | One USB-A host socket, one micro-USB OTG, two more host ports on the 13-pin header | vendor page |
| Console | 3-pin UART header, `ttyS0`, 115200 8N1 | vendor page |
| Power | Through micro-USB OTG | vendor page |
| Expansion board | Orange Pi Zero NAS expansion board. mSATA slot and SATA connector, each behind a USB-to-SATA bridge chip; two USB-A sockets. Connects through the 13-pin header. | photos |
| SSD | KingSpec MV-32, mSATA, 32 GB. To the SoC it is a **USB mass-storage device**. | photo |

Notes on these facts:

- **The board model rests on the owner's statement.** The SoC is under a
  heatsink in the photos and the other top-side markings are unreadable, so the
  photos neither confirm nor contradict it. The first step of bring-up confirms
  it (section 9).
- The vendor page contradicts itself: its introduction paragraph describes an
  "H2 SoC, 32-bit Cortex-A7, 256MB/512MB", while its specification table says
  H5, 64-bit Cortex-A53, 512 MB. The table matches the owner and is taken as
  correct.
- The bridge chip markings on the expansion board are unreadable. Treat the
  bridge model as unknown until `lsusb` on the target says.

**What upstream gives this board, and what it does not**

| | State upstream | Consequence |
|---|---|---|
| Kernel device tree | `sun50i-h5-orangepi-zero-plus` exists in Linux 6.18 | Use it |
| U-Boot board config | `orangepi_zero_plus_defconfig` exists in U-Boot 2026.01 | Use it |
| Yocto machine | **meta-sunxi has none for this board** (it has `orange-pi-zero-plus2`, a different board) | This repo's layer adds one |
| USB ports on the 13-pin header | **Disabled.** The device tree enables only `ehci0/ohci0` and `ehci1/ohci1` | Enable `ehci2`, `ohci2`, `ehci3`, `ohci3` in **both** U-Boot and the kernel, or neither sees the SSD. Which port the mSATA bridge uses is unknown; enable both |
| SPI flash in the kernel | Enabled in the device tree | Nothing to patch |
| Booting U-Boot from SPI flash | **Not enabled** in the board's U-Boot config, which has no SPI support at all | Add it. The sibling H5 board config `orangepi_pc2_defconfig` shows the needed options |
| Wi-Fi driver | **None in Linux 6.18** for the RTL8189FTV | Out-of-tree driver, own recipe (section 8.6) |
| Wi-Fi MAC address | The device tree gives the Wi-Fi node an alias so that U-Boot assigns it a per-board address | Verify on target |
| Ethernet | Supported in the device tree | Make sure the PHY driver is in the image |

## 6. Constraints

- **SPI flash layout.** The chip is 2 MB. SPL, the ARM Trusted Firmware stage
  and U-Boot get the first 1.5 MiB (`0x000000`–`0x17FFFF`). The redundant
  U-Boot environment sits at `0x180000` and `0x190000` (16 KiB each, 4 KiB
  sectors). The build must fail if `u-boot-sunxi-with-spl.bin` exceeds
  1.5 MiB. (Designer's call: the template kept U-Boot under 1 MiB on a 32-bit
  board; a 64-bit U-Boot with the firmware stage is larger, and the chip has
  the room.)
- **64-bit SoC.** U-Boot needs the ARM Trusted Firmware `bl31` stage; meta-sunxi
  and meta-arm provide it for this SoC family.
- **No initramfs.** The kernel mounts the SquashFS root directly. Everything
  needed to reach a USB disk (EHCI/OHCI, USB PHY, USB storage, UAS, SCSI disk)
  is built into the kernel, not modules. `rootwait` is required because USB
  enumerates late.
- **SquashFS uses gzip.** U-Boot reads the kernel out of the SquashFS slot, and
  gzip is the compressor its SquashFS driver is known to handle.
- **Build host is not a supported Yocto host** (Manjaro). Builds run in Docker
  through a vendored, pinned `kas-container`, as in the template.
- **Hardware validation is manual and done by the owner.** A successful build
  proves nothing about the board. Each hardware-dependent piece needs a step in
  an acceptance runbook.
- **Blank boards need FEL once.** A board with no U-Boot cannot be reached over
  UART, so the very first U-Boot flash goes over micro-USB with `sunxi-fel`.

## 7. Approaches considered

### 7.1 Update system: RAUC or SWUpdate — **SWUpdate chosen by the owner**

| | RAUC (template's way) | SWUpdate |
|---|---|---|
| Starting point | Port what the template has | Written fresh |
| A/B slots | Built in | A small script picks the slot that is not running |
| Rollback | Template decrements counters in SPI flash on every boot | U-Boot's own boot counter, active only while an update is on trial |
| On the target | Needs D-Bus and glib | Needs neither |
| Upload web page | None | Built in, optional |

SWUpdate was picked because it is lighter, which suits a minimal system, and
because its natural rollback scheme is the one the template's own README names
as the production design: normal boots do not write to flash, and an offline
device never rolls back by accident. RAUC's advantage was reuse of the
template's working setup; with a different board underneath, that advantage is
smaller than it first looked.

### 7.2 First-time SSD provisioning — **U-Boot over UART (owner's suggestion, proposed as the only route)**

- *Adapter and full-disk image:* write a `.wic` from a PC through an
  mSATA-to-USB adapter. Simple, but needs an adapter the owner does not have
  (the SSD is mSATA; an M.2 adapter does not fit).
- *SD-card installer image:* boots the board and writes the SSD. One more image
  to build and maintain.
- *U-Boot over UART:* U-Boot partitions the SSD, receives the SquashFS image by
  Y-modem and writes it to both slots. Needs only the serial cable that is
  already required for the console. Slow at 115200 baud, acceptable at a raised
  transfer speed. **Chosen.**

Because U-Boot does the partitioning and writing, the same step can be fed over
Ethernet instead of UART at almost no extra cost. That is included as a second
command.

### 7.3 Yocto release — **Wrynose (6.0 LTS) chosen by the owner**

Scarthgap (template) was set aside for the latest release. Blacksail (6.1) was
considered and dropped: it is a six-month release, and some layers track it
only on moving branches. Every layer needed here has a `wrynose` branch.

### 7.4 Init system — **systemd with BusyBox userland (designer's call)**

"Minimal BusyBox system" could mean BusyBox init. systemd is kept as PID 1
because the pieces borrowed from the template (networking, the writable
overlays, zram, mDNS, the hardware watchdog) are all built on it; BusyBox init
would mean rewriting each as init scripts for little gain. "Minimal" is
delivered through the package list.

### 7.5 Board support — **own machine definition (designer's call)**

meta-sunxi has no machine for the Orange Pi Zero Plus. Borrowing a similar
machine and overriding it would hide what the board really is. Adding a machine
definition in this repo's layer is a few lines, in the same form meta-sunxi
uses for its other H5 boards, and points at the upstream device tree and U-Boot
config that already exist for this exact board.

## 8. Design

### 8.1 Storage layout

**SPI NOR (2 MB)**

| Offset | Size | Contents |
|---|---|---|
| `0x000000` | 1.5 MiB | SPL + Trusted Firmware + U-Boot (`u-boot-sunxi-with-spl.bin`) |
| `0x180000` | 16 KiB | U-Boot environment |
| `0x190000` | 16 KiB | U-Boot environment, redundant copy |
| rest | — | unused |

**SSD (GPT)**

| # | GPT name | Size | Contents |
|---|---|---|---|
| 1 | `rootfs_a` | 3 GiB | SquashFS, slot A, read-only |
| 2 | `rootfs_b` | 3 GiB | SquashFS, slot B, read-only |
| 3 | `data` | rest of disk | ext4, persistent |

Slot size was set by the owner at 3 GiB each. That leaves roughly 23 GiB for
`data` on this SSD.

The first partition starts at 1 MiB and each next one where the one before it
ends, so every partition starts on a 1 MiB boundary. U-Boot's `gpt write`
otherwise starts the first partition at block 34, the first free block, which
is 1 KiB past a 4 KiB boundary: each 4 KiB block of the ext4 filesystem on
`data` would then lie across two 4 KiB units of the SSD.

Partitions are always found **by GPT name or partition UUID**, never by device
node. The design assumes exactly one provisioned disk is attached.

### 8.2 Boot chain

```
BROM (SD first, then SPI)
  → SPL from SPI NOR
  → Trusted Firmware (bl31) + U-Boot from SPI NOR
  → load environment from SPI NOR
  → start USB, find the disk that has a partition named rootfs_a
  → read /boot/fitImage (kernel + device tree) out of the selected SquashFS slot
  → boot kernel with root=<that exact partition>, rootfstype=squashfs ro rootwait
  → systemd
```

- The kernel and device tree are one FIT file at `/boot/fitImage` **inside each
  slot**, as in the template. A slot is self-contained: updating the slot
  updates the kernel. The file must be a real file, not a symlink (U-Boot's
  SquashFS reader does not follow symlinks).
- U-Boot tells the kernel which partition to mount by **partition UUID** taken
  from the partition it actually loaded the kernel from, and passes the slot
  letter on the kernel command line (for example `devctl.slot=A`) so userspace
  knows which slot is running.
- If the selected slot cannot be loaded at all, U-Boot tries the other slot
  rather than stopping at a prompt.

### 8.3 Update and rollback (SWUpdate)

**Environment variables in SPI flash**

| Variable | Meaning |
|---|---|
| `devctl_slot` | Slot to boot: `A` or `B` |
| `upgrade_available` | `1` while a freshly installed slot is on trial, else `0` |
| `bootcount` | Boot attempts during a trial |
| `bootlimit` | `3` |

This is U-Boot's standard boot-counter feature with the counter stored in the
environment. U-Boot only counts while `upgrade_available=1`, so a normal boot
performs **no flash write**.

**Update flow**

1. The owner copies a `.swu` file to the board and runs one command over SSH
   (a small wrapper around `swupdate`).
2. The wrapper reads the running slot from the kernel command line and tells
   SWUpdate to install into the other one.
3. SWUpdate verifies the file's signature, streams the SquashFS image straight
   into the inactive partition, and checks its hash.
4. Only then does it set `devctl_slot` to the new slot, `upgrade_available=1`,
   `bootcount=0`. The redundant environment makes that switch atomic.
5. The owner reboots.

**Trial and rollback**

- On each trial boot U-Boot increments `bootcount`. When it exceeds
  `bootlimit`, U-Boot runs its alternate boot command: switch `devctl_slot`
  back, clear `upgrade_available` and `bootcount`, save, boot the old slot.
- A slot on trial that U-Boot cannot load at all counts as a failed trial
  immediately: U-Boot rolls back without waiting for the counter.
- A small systemd service confirms a good boot: once the system reaches
  `multi-user.target`, if `upgrade_available=1` it clears `upgrade_available`
  and `bootcount`. It writes nothing when no update is on trial. It confirms
  only when the running slot is the one `devctl_slot` names and `data` is
  mounted; otherwise it leaves the trial open.
- "Reached multi-user" is an interim health criterion, same as the template's.
  Real health checks belong with the applications that come later.
- Two settings borrowed from the template make failed boots actually count:
  the kernel reboots 10 s after a panic, and systemd feeds the SoC's hardware
  watchdog so a hung userspace resets. The template uses 16 s, the hardware
  maximum on its SoC; the H5 shares that watchdog design, to be confirmed on
  target.

**The update file**

- One `.swu` per build, containing a signed description and the SquashFS image.
  It describes both slots; the wrapper selects which one applies.
- Signed with a development RSA key generated by a script, as the template does
  for RAUC. Keys are gitignored. The public key is baked into the read-only
  root, outside `/etc`, so it cannot be shadowed by the writable overlay.
- It carries a hardware-compatibility name so a file built for another board is
  refused.
- SWUpdate runs as a command only: no daemon, no web page, no network listener.

**Out of scope here:** updating U-Boot through an update file.

### 8.4 Root filesystem and persistent data

- Root is the read-only SquashFS slot.
- `/data` is the ext4 partition. `/etc` and `/root` are writable overlays whose
  upper layers live on `/data`, using the same mechanisms as the template.
  `/var/log` is volatile. (Since 2026-12-27 the journal in it is on `/data`:
  `2026-12-27-journal-on-ssd-design.md`.)
- Anything that must survive reboots and slot switches lives on `/data` or in
  the `/etc` overlay: SSH host keys and the claimed login key, the hostname,
  Wi-Fi credentials changed at runtime.
- **The board formats `data` itself on first boot** if, and only if, the
  partition holds no recognisable filesystem. It must never reformat a
  partition that has a filesystem, even a damaged one.
- **A `data` filesystem that will not mount** (designer's call) is first given
  an automatic non-interactive repair (`e2fsck -p`); repairing is not
  reformatting. If it still will not mount, the boot **continues in a degraded
  state** rather than halting:
  - no overlays, so the system runs on the image's defaults and nothing
    persists;
  - **network login is off** (Dropbear does not start), because the claimed key
    lives on `data` and the image default is an empty root password — a claimed
    board must not silently reopen;
  - a trial update is **not** confirmed, so an update that broke `data`
    handling rolls back by itself;
  - the console says plainly what happened. Recovery is from the serial
    console: repair by hand, or re-provision.
- Because provisioning creates `data` at its full size, the template's
  grow-on-first-boot service is not needed.

### 8.5 Provisioning

**U-Boot into SPI flash**

- Blank board: over micro-USB in FEL mode, `sunxi-fel -p spiflash-write 0
  u-boot-sunxi-with-spl.bin`. The current sunxi-tools source carries SPI flash
  settings for the H5; an older packaged version may not.
- Fallback if that fails: start U-Boot in RAM with `sunxi-fel uboot`, then use
  the UART method below.
- Board that already runs this U-Boot: over UART from the U-Boot prompt
  (receive the file, then update the U-Boot area of flash). The environment
  area is not touched.
- A new default environment does not override one already saved in flash. The
  README must say how to reset it.

**The SSD, from the U-Boot prompt**

One command (working name `provision_ssd`) that:

1. Starts USB and refuses to continue unless exactly one USB storage device is
   present.
2. Asks for a typed confirmation, since it erases the disk.
3. Writes the GPT from 8.1.
4. Receives the SquashFS image over the serial line by Y-modem, at a raised
   baud rate for the duration of the transfer. The rate is a variable; 1.5
   Mbaud is the expected fast setting on this SoC, 115200 the safe fallback.
5. Writes that image into both slots.
6. Wipes the start of the `data` partition, so no old filesystem survives and
   the first boot formats it.
7. Sets `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`, saves.

A second command does the same but fetches the image over Ethernet instead of
step 4.

**Provisioning is a factory reset** (designer's call). It always destroys the
persistent data, including on an SSD that was provisioned before: hostname,
SSH claim and Wi-Fi settings start fresh every time. There is no "rewrite the
slots but keep data" command in this piece of work; keeping data while
replacing the system is what an update is for.

The image sent here is the same SquashFS artifact that goes into the `.swu`.
It has to fit in RAM during provisioning, which is no concern at a few tens of
MB on a 512 MB board. A much larger future image would be provisioned small and
then updated, since SWUpdate streams.

Expected timing, to be measured: a 64-bit image will be somewhat larger than
the template's, perhaps 40 MB. That is roughly an hour at 115200 baud, six to
seven minutes at 1.5 Mbaud, seconds over Ethernet.

### 8.6 Networking

(The Wi-Fi part is changed by `2026-12-29-wifi-access-point-design.md`: a USB dongle,
`home0`, joins the home network, and the built-in adapter is the board's own access
point, `ap0`.)

- systemd-networkd. `eth0` and `wlan0` both use DHCP; Ethernet is preferred
  when both are up. Time comes from NTP.
- **Ethernet** is Gigabit through an external PHY. The upstream device tree
  describes it; the image must carry the matching PHY and MAC drivers.
- **Wi-Fi** is a Realtek RTL8189FTV. Linux 6.18 has no driver for it, and
  meta-sunxi has no recipe for one. The driver is the out-of-tree `rtl8189fs`
  (repository `jwrdegoede/rtl8189ES_linux`, branch `rtl8189fs`), built by a
  recipe in this repo's layer. That branch is actively kept up with new
  kernels: its latest changes, from September 2026, adapt it to 6.12.x and 7.x
  kernel interfaces. This replaces the template's XR819 driver and firmware
  recipes entirely.
- wpa_supplicant runs on `wlan0`. Credentials are injected at build time from a
  gitignored file, as in the template, and can be changed at runtime through
  the `/etc` overlay. The regulatory country code comes from that same file
  rather than being hard-coded.
- `wlan0` must have a stable MAC address that is unique per board. The
  device tree is set up for U-Boot to supply one; whether the driver uses it
  has to be checked on target.

### 8.7 SSH, mDNS, zram

- **SSH:** Dropbear with the template's claim-on-first-login flow. The first
  network login as root generates a key, shows the private half once, and
  turns password login off. `/root` is on the data partition so the key
  survives updates. The serial console stays as the recovery path.
- **mDNS:** Avahi. The hostname is `devices-controller-<last six hex digits of
  the eth0 MAC>`, set on first boot and kept. The board advertises its SSH
  service.
- **zram:** compressed RAM swap sized at half of RAM, lz4, as in the template.

### 8.8 Machine, kernel and U-Boot

- **Machine:** a new `orange-pi-zero-plus` machine definition in this repo's
  layer, built on meta-sunxi's 64-bit Allwinner include, naming the upstream
  device tree `allwinner/sun50i-h5-orangepi-zero-plus.dtb` and the U-Boot
  config `orangepi_zero_plus_defconfig`.
- **Kernel:** linux-mainline 6.18.x from meta-sunxi, 64-bit. meta-sunxi's
  configuration already builds in USB storage, SCSI disk, SquashFS and the SPI
  NOR driver. A configuration fragment in this repo's layer adds what is
  missing: UAS, overlayfs built in, zram, the wireless core the Wi-Fi driver
  needs, reboot on panic. One device-tree patch enables USB ports 2 and 3.
- **Not borrowed from the template:** its kernel patches. They are written
  against the H2+ board's device tree (SPI flash, LEDs, thermal trip points,
  relay GPIO, 1-Wire) and none applies here. CPU thermal protection uses what
  upstream defines for the H5; the builder checks the sensor driver is enabled.
  (Since 2026-12-26 the CPU also has the speeds to slow down with:
  `2026-12-26-cpu-thermal-throttling-design.md`.)
- **U-Boot:** 2026.01 from openembedded-core with meta-sunxi's additions,
  including the Trusted Firmware stage. This repo adds: booting from SPI flash
  in SPL and SPI flash support in U-Boot proper; environment in SPI flash,
  redundant; the boot counter; SquashFS reading; USB ports 2 and 3 enabled in
  its device tree; the commands the boot and provisioning scripts need; and a
  built-in default environment holding those scripts.
- Device-tree patches are generated against the real source trees, never
  hand-edited. This is the template's rule and it stays.

### 8.9 Build system and repository

```
devices_controller/
  kas/                         build configuration + lock file pinning every layer
  Makefile                     keys, build, dump, shell, clean (as in the template)
  scripts/                     pinned kas-container, key generation
  meta-devices-controller/     the only layer that is ours
  docs/superpowers/{specs,plans,runbooks}/
  README.md, CLAUDE.md
```

- Layers: bitbake, openembedded-core, meta-yocto, meta-openembedded, meta-arm,
  meta-sunxi, meta-swupdate, all on `wrynose` (bitbake on its matching
  branch), each pinned to a commit in the lock file.
- Wrynose has no combined `poky` repository; bitbake, openembedded-core and
  meta-yocto are listed separately.
- Names (designer's call): layer `meta-devices-controller`, distro `devctl`,
  recipe and script prefix `devctl-`, image `devices-controller-image`, update
  file `devices-controller-update`.

**Build outputs**

| File | Use |
|---|---|
| `u-boot-sunxi-with-spl.bin` | Flash to SPI NOR |
| `devices-controller-image-orange-pi-zero-plus.squashfs` | Send to U-Boot when provisioning |
| `devices-controller-update-orange-pi-zero-plus.swu` | Install with SWUpdate |

### 8.10 Porting notes: what cannot be copied from the template

**Because the board is different**

- 32-bit to 64-bit: kernel image type, FIT load addresses, and the Trusted
  Firmware stage in U-Boot all differ.
- The template's U-Boot device-tree addition and its kernel device-tree patches
  are for the H2+ board. Only the idea carries over.
- The XR819 Wi-Fi recipes are replaced by the Realtek driver recipe.

**Because the Yocto release is different**

- The kernel FIT image is produced by a different mechanism in Wrynose. Getting
  it into `/boot/fitImage` inside the root filesystem as a real file needs a
  new approach.
- `debug-tweaks` no longer exists; it was split into separate image features.
  The template notes that Dropbear's empty-password permission came from it,
  and the claim-on-first-login flow depends on that.
- Recipes refer to their unpacked sources differently.
- meta-sunxi's kernel recipe now merges configuration fragments natively; the
  template's manual merge step is not needed.
- The template pinned an old `kas-container` only because scarthgap would not
  build on a newer host compiler. Pick a version whose container is a supported
  Wrynose build host.

**Because the update system is different**

- All RAUC pieces (slot configuration, boot script, mark-good service, bundle
  recipe) are replaced by the SWUpdate design in 8.3.

## 9. Verification

- **Parse level:** `make dump`.
- **Build level:** full `make build` produces the three outputs. Build-time
  checks fail the build if U-Boot exceeds 1.5 MiB, if `/boot/fitImage` is not a
  real file in the image, or if the update file is unsigned.
- **Script level:** shell scripts with logic (slot selection, hostname,
  SSH claim, first-boot format decision) get host-run tests, following the
  template's `tests/` pattern.
- **Hardware level:** an acceptance runbook under `docs/superpowers/runbooks/`,
  run by the owner. It must cover at least:
  - **Board identity, before anything else:** `sunxi-fel version` over
    micro-USB reports an H5. If it reports anything else, stop; this design is
    for the wrong board.
  - U-Boot boots from SPI with no SD card and sees the SSD.
  - Provisioning over UART, with the transfer time recorded, and over Ethernet.
  - First boot formats `data`; second boot leaves it alone.
  - Re-provisioning an SSD that was used before gives a fresh `data`.
  - A deliberately damaged `data` gives a degraded boot: serial login works,
    SSH does not, nothing was reformatted, a trial update is not confirmed.
  - Root is read-only; `/etc` and `/root` changes persist.
  - Ethernet links at Gigabit and gets an address; Wi-Fi associates and gets an
    address; `wlan0` keeps the same MAC across reboots; SSH claim works; the
    `.local` name resolves from another machine; zram swap is active.
  - Update A→B and back; a deliberately broken update rolls back after three
    attempts; power cut during an update leaves the running slot bootable.
  - No environment write on a normal boot.
  - Plugging a second USB drive in does not change which disk boots.

Suggested bring-up order, because each stage needs the previous one working on
real hardware: (0) confirm the SoC; (1) U-Boot in SPI seeing the SSD;
(2) provisioning and boot to a serial login; (3) network, SSH, mDNS, zram;
(4) update and rollback.

## 10. Risks

1. **Nothing board-level is proven.** The template runs on a different board.
   Every stage of the boot chain is new on this one.
2. **Booting from SPI flash.** Upstream U-Boot does not enable it for this
   board. It is enabled for a sibling H5 board, so it should work, but it is
   untested here.
3. **USB from U-Boot.** Ports 2 and 3, the bridge chip's behaviour with
   U-Boot's USB storage driver, and settle delays are all unproven. Everything
   after stage 1 depends on this.
4. **U-Boot size.** A 64-bit U-Boot with the firmware stage and the added
   features must fit in 1.5 MiB. Trimming unused features may be needed.
5. **Wi-Fi driver.** Out-of-tree and vendor-derived. It is actively maintained
   for new kernels, but has not been built here against 6.18. Ethernet is the
   fallback.
6. **Reading a 64-bit kernel out of SquashFS over USB.** The template proved
   the idea only from an SD card, on 32-bit, with an older U-Boot.
7. **UAS with the bridge chip under Linux.** Some bridges need UAS switched
   off.
8. **UART at high speed.** Whether U-Boot's Y-modem and the owner's USB-serial
   adapter hold 1.5 Mbaud is unknown. Fallbacks: 115200, or Ethernet.
9. **Power and heat.** The H5 draws more and runs hotter than the H2+, and the
   SSD adds load, all through a micro-USB supply.
10. **No watchdog between U-Boot and systemd.** A kernel that hangs silently
    before systemd starts is not reset. The template has the same gap.

## 11. Left to the builder

- Exact kernel and U-Boot configuration symbols, and how U-Boot's device tree
  is extended in this U-Boot version.
- How the FIT image is built and placed under Wrynose.
- The kas file structure for the split repositories, the commit pins, and the
  `kas-container` version.
- SWUpdate's build configuration and the exact update-description contents.
- The Wi-Fi driver recipe: the commit to pin, build options, and whether the
  driver needs firmware files.
- Script implementations, names of services and commands, time-outs, the
  serial transfer helper on the PC side if one is worth having.
- How `wlan0` gets its stable unique MAC address if the driver ignores the one
  U-Boot supplies.
- README and CLAUDE.md contents, following the template's shape.
