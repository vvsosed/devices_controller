# Devices Controller base firmware: hardware acceptance runbook

The owner runs this on the real Orange Pi Zero Plus at the bench. Run the
stages in order; each one needs the previous one to have passed. If a step does
not show what it must, stop there, write down what you saw (copy the console
output), and take it back to the builder.

Stages 0 and 1 and steps 2.2 and 2.4 to 2.13 were run on the board on
2026-12-14; 2.1, 2.12 (repeated), 2.14, 2.15, 3.1, 3.3 and 3.6 to 3.8 on
2026-12-16; 3.4, 3.9, 3.10, 3.13 to 3.15, 3.17 to 3.19, the checks of 3.11
and 3.12, and 4.1 to 4.3 on 2026-12-19; 4.14, before 4.4, and part 1 of 4.4
on 2026-12-21; part 2 of 4.4 reported on 2026-12-23; 4.5 to 4.11, 4.13
and then 4.12 on 2026-12-23, run by Claude Code over SSH from the PC (for
4.8 to 4.13 it also read the serial console, and typed 4.12's recovery on
it; the power cut of 4.10 and the U-Boot prompts of 4.11 by the owner);
5.2 (without its meter readings), 5.3 and 5.4 on 2026-12-26, read by Claude
Code over SSH and, for 5.4, on the serial console.
Their results below are taken from the console output of those runs.
Nothing else in this runbook has been run on the board yet. "Must see" says
what the design expects; "Result" is for what you actually saw.

Related: spec `docs/superpowers/specs/2026-12-13-base-firmware-design.md`
(sections 8.2, 8.4, 8.5 and 9), plan `docs/superpowers/plans/2026-12-13-base-firmware.md`.

| Stage | Proves | Hardware gate |
|---|---|---|
| 0 | The SoC is an H5 | 1 |
| 1 | U-Boot boots from SPI flash and sees the SSD | 1 |
| 2 | U-Boot provisions the SSD (part 1) and the board boots from it (part 2) | 2 |
| 3 | Ethernet, Wi-Fi, SSH claim, the `.local` name, zram, the watchdog | 3 |
| 4 | Updates: install into the other slot, trial and confirmation, refusals, rollback, power loss | 4 |
| 5 | The clock module: safe to connect, sets the time without a network, is corrected by NTP, may be missing | 5 |

**Results header** (filled in by the owner; the steps below have the details)

| | |
|---|---|
| Date of the run | 2026-12-14: stages 0 and 1, steps 2.2 and 2.4 to 2.13 (2.12 not complete); 2026-12-16: 2.1, 2.12, 2.14, 2.15, 3.1, 3.3, 3.6 to 3.8; 2026-12-19: 3.4, 3.9, 3.10, 3.13 to 3.15, 3.17 to 3.19, the checks of 3.11 and 3.12, 4.1 to 4.3; 2026-12-21: 4.14 (before 4.4), 4.4 part 1; 2026-12-23: 4.4 part 2 (date reported), 4.5 to 4.11, 4.13, 4.12; 2026-12-24: 3.19 at level 0; 2026-12-25: 3.20 |
| Board (marking, revision; SoC from 0.1) | SoC H5 (`soc=00001718(H5)`), `Model: Xunlong Orange Pi Zero Plus`; marking and revision not recorded |
| Build commit | `cb841a7` up to the first run of 2.2; `b67edde` from 2.5 on; image of `70b4523` from the repeat of 2.8 on (U-Boot unchanged); image of `3ec1bbb` from 3.19 on; image of `912550a` from 4.14 on, installed by update (U-Boot unchanged); images of `5a68abd` for 3.19 at level 0 and of `99ffe2c` for 3.20, installed by update (U-Boot unchanged) |
| U-Boot size (bytes) and sha256 | 853893, `cfeb71fe7920daac4d5254943e8db1c269dc318085060b52896d3b878837c5e9` (`cb841a7`); 853893, `60548152c6d79a129bccb8a643c5c39feba4e73efa40e062ea971fcc315d9e24` (`b67edde`) |
| Image size (bytes), `.squashfs` | 46297088 (`cb841a7`, `b67edde`); 46301184 (`70b4523`, `912550a`); 50327552 (`99ffe2c`) |
| Update file sha256 (stage 4) | |
| Transfer time over the serial line (2.2), speed used | about 16 minutes at 500000 (the sender's figure: 47470 bytes/s); no stopwatch time recorded |
| Speed shown by TFTP (2.3) | |
| Gates passed (1, 2, 3, 4, 5) | 1 |

---

## Before you start

**Host tools**

- `sunxi-tools`, for `sunxi-fel`, built from its git repository
  (`https://github.com/linux-sunxi/sunxi-tools`; `make sunxi-fel` needs
  libusb, zlib and libfdt, which comes with the device tree compiler). The
  packaged release 1.4.2 is too old: it has no `spiflash-` commands, so step
  1.1 ends with `Invalid command spiflash-write`, and its `uboot` command
  predates the FIT format of this build's U-Boot (step 1.1a). `sunxi-fel`
  without arguments lists the commands a build has. Where a command below
  says `sunxi-fel`, give the path of the one you built.
- `picocom`, the serial terminal.
- `lrzsz`, for Y-modem transfers. Its sender is `sb`; some distributions
  install it under another name, such as `lsb` or `lrzsz-sb` (Arch, Manjaro).
  Use the name yours has in the commands below.
- For stage 2 only: a TFTP server. The commands in 2.3 use `dnsmasq`.
- For stage 3 only: an SSH client (`ssh`) on a PC in the same network as the
  board, and a way for that PC to resolve `.local` names (Avahi with
  `nss-mdns`, or systemd-resolved with mDNS on, or macOS/Windows built in).

**No SD card in the slot**, except the FEL card where step 0.1 asks for it:
this U-Boot can also keep its environment on an SD card (support for that
stays enabled so that U-Boot can start over FEL), and whenever both
environment copies in SPI flash are invalid, as on the first boot, it loads
the environment from a card that carries a `uboot.env` file and then saves to
that card instead of the SPI flash.

**File**

Copy the U-Boot image out of the build (the deploy name is a link, so use
`cp -L`) and note its size and checksum:

```sh
cp -L build/tmp/deploy/images/orange-pi-zero-plus/u-boot-sunxi-with-spl.bin .
stat -c %s u-boot-sunxi-with-spl.bin
sha256sum u-boot-sunxi-with-spl.bin
```

Build commit: `cb841a7` Size (bytes): 853893 sha256: `cfeb71fe7920daac4d5254943e8db1c269dc318085060b52896d3b878837c5e9`

From step 2.5 on: build commit `b67edde`, size 853893, sha256
`60548152c6d79a129bccb8a643c5c39feba4e73efa40e062ea971fcc315d9e24`

**Wiring**

- USB-serial adapter (3.3 V) on the board's 3-pin UART header: adapter GND to
  GND, adapter RX to board TX, adapter TX to board RX.
- Micro-USB cable from the host to the board's micro-USB port. It powers the
  board and carries FEL.
- NAS expansion board on the 13-pin header, mSATA SSD fitted. It is first
  needed in step 1.4.

**Serial console**

```sh
picocom -b 115200 --send-cmd 'sb --ymodem -k -vv' /dev/ttyUSB0
```

The adapter may appear under another name (`ls /dev/ttyUSB* /dev/ttyACM*`).
picocom keys: `C-a C-b` sets the baud rate, `C-a C-s` sends a file, `C-a C-x`
quits.

`--ymodem` matters whenever the sender is not called `sb`: it picks its
protocol from its name, and under any other name it starts as a Z-modem
sender. The file then seems to go through (`Transfer complete` on the PC),
but the end of the transfer is not the one U-Boot waits for, and U-Boot
prints `Timed out` and `## Binary (ymodem) download aborted`. `-k` sends
1 KiB blocks instead of 128-byte ones.

**Changing speed for a transfer.** The commands that receive a file
(`provision_ssd`, `devctl_flash_uboot`) switch to the speed in `devctl_baud`
for the transfer and back to 115200 after it. U-Boot leads and picocom
follows:

1. Wait for `## Switch baudrate to <speed> bps and press ENTER ...`. Then
   `C-a C-b`, type that speed, and press Enter. picocom keeps that Enter for
   itself, so press Enter once more for U-Boot, which answers with
   `## Ready for binary (ymodem) download ...`. (Without the second Enter the
   transfer still starts, 20 seconds later: the waiting sender then sends a
   probe of its own, and U-Boot takes the carriage return in it for the
   Enter.)
2. `C-a C-s` and the file name. U-Boot waits a little under a minute for the
   sender to start.
3. Wait for `## Switch baudrate to 115200 bps and press ESC ...`. Then
   `C-a C-b`, type `115200`, press Enter, then Esc.

**Transfer speed.** `devctl_baud` is 1500000 unless you set another value,
and the adapter has to offer that speed. Not every adapter does: the classic
CP2102 stops at about 1 Mbaud. The board's UART can only produce 1500000
divided by a whole number (750000, 500000, 375000, 300000, 250000, ...; 115200
is close enough to 1500000/13). With such an adapter, set the fastest of
those speeds that it has before you run the command; for a CP2102:

```
setenv devctl_baud 500000
```

At 500000 a transfer carries at most 50 KB/s, about 20 seconds per MB. The
setting lasts until the next reset, and longer once the environment is saved
(provisioning saves it at its end).

**Power-cycling.** A USB-serial adapter can keep the board partly powered
through the UART lines. If the board does not reset cleanly when you unplug
the micro-USB cable, unplug the adapter as well.

---

## Stage 0: the SoC is an H5

### 0.1 Board identity over FEL

**Do.** Put the board in FEL mode and connect the micro-USB cable to the host.

- A board with nothing in its SPI flash enters FEL by itself when no SD card
  is inserted.
- A board with something in SPI flash boots that instead. Make an SD card
  that carries sunxi-tools' `fel-sdboot.sunxi` (in the sunxi-tools source
  tree under `bin/`) and boot with it inserted. Writing the card erases it;
  replace `<sd-card-device>` with the card's whole-disk device as `lsblk`
  shows it:

  ```sh
  sudo dd if=fel-sdboot.sunxi of=<sd-card-device> bs=1024 seek=8 && sync
  ```

`lsusb` should list a device with ID `1f3a:efe8`. If `sunxi-fel` reports that
it cannot find a FEL device while `lsusb` lists it, run it with `sudo`.

**Command**

```sh
sunxi-fel version
```

**Must see.** The output names the SoC as `H5`, for example
`AWUSBFEX soc=00001718(H5) ...`. Anything else (H3, H2+, A64, ...): **stop**.
The design is for the wrong board.

**Result:** PASS (2026-12-14):
`AWUSBFEX soc=00001718(H5) 00000001 ver=0001 44 08 scratchpad=00007e00 00000000 00000000`;
`lsusb` listed `1f3a:efe8`.

---

## Stage 1: U-Boot from SPI flash, and the SSD

### 1.1 Write U-Boot into SPI flash over FEL

**Do.** Board in FEL mode as in 0.1. Run the command from the folder that
holds `u-boot-sunxi-with-spl.bin`.

**Command**

```sh
sunxi-fel -p spiflash-write 0 u-boot-sunxi-with-spl.bin; echo "exit=$?"
```

**Must see.** The progress bar reaches 100 % and `exit=0`, with no error
message.

**Result:** PASS (2026-12-14), with a `sunxi-fel` built from git:
`100% [================================================]   854 kB,   77.6 kB/s`,
`exit=0`. The packaged sunxi-tools 1.4.2 had answered
`Invalid command spiflash-write`, `exit=1`.

If it says `Invalid command spiflash-write`, your `sunxi-fel` is too old:
see "Host tools". If it fails in another way, use 1.1a instead; otherwise go
on to 1.2.

### 1.1a (only if 1.1 failed) Write U-Boot from a U-Boot started in RAM

**Do.**

1. Start picocom (see "Serial console") and leave it running.
2. Put the board in FEL mode again (power-cycle it into FEL, as in 0.1).
3. On the host, start U-Boot in RAM:

   ```sh
   sunxi-fel uboot u-boot-sunxi-with-spl.bin
   ```

   The console shows U-Boot starting. Press a key during the countdown to get
   the `=>` prompt. Messages that loading the environment from FAT or MMC
   failed are expected here.
4. At the prompt, receive the file by Y-modem and write it into SPI flash.
   If your adapter cannot do 1500000, set `devctl_baud` first (see "Transfer
   speed" under "Serial console").

   ```
   run devctl_flash_uboot
   ```

   When U-Boot says to switch speed and press ENTER: `C-a C-b`, enter the
   speed it names, press Enter, then Enter again. Then `C-a C-s` and give the
   file name `u-boot-sunxi-with-spl.bin`. When the transfer ends and U-Boot
   says to switch back to 115200 bps and press ESC: `C-a C-b`, enter
   `115200`, press Enter, then Esc. The command then writes the U-Boot area
   of the flash, but only if the file carries the Allwinner boot header and
   fits the 1.5 MiB area; it never touches the environment area.

**Must see.** `## Total Size      = 0x... = <n> Bytes`, with `<n>` equal to the
file size you noted under "File". Then `SF: Detected ...` and a line
`... bytes written, ... bytes skipped ...` with no error.

**Do not** run `saveenv` in a U-Boot started over FEL. Write the flash only.

If the transfer fails, set a lower speed (see "Transfer speed"; with
`setenv devctl_baud 115200` there is no speed switching, and it takes longer)
and repeat step 4.

**Result:** not run: 1.1 passed.

### 1.2 Boot from SPI flash

**Do.** Remove the SD card, if any. Keep picocom running at 115200.
Power-cycle the board. Press a key when the countdown appears.

**Must see**

- The SPL reports booting from SPI: `Trying to boot from sunxi SPI`.
- The U-Boot banner for version 2026.01: `U-Boot 2026.01...`.
- On this first boot only: `*** Warning - bad CRC, using default environment`
  (the environment area is still blank; step 1.6 writes it). U-Boot then also
  tries an environment on an SD card and reports that it found none; that is
  expected too.
- `Hit any key to stop autoboot`, and after the key press the `=>` prompt.

Without a key press, U-Boot starts USB after 2 seconds and looks for a disk
with a partition named `rootfs_a`. An SSD that has not been provisioned has
none, so it stops at the prompt anyway.

**Result:** PASS (2026-12-14): `Trying to boot from sunxi SPI`;
`U-Boot 2026.01-g (Jan 05 2026 - 20:49:22 +0000) Allwinner Technology`;
`CPU:   Allwinner H5 (SUN50I)`, `Model: Xunlong Orange Pi Zero Plus`,
`DRAM:  512 MiB`; `*** Warning - bad CRC, using default environment`, then
`Loading Environment from FAT... MMC: no card present`; the `=>` prompt
after a key press.

### 1.3 SPI flash detected

**Command**

```
sf probe
```

**Must see.** `SF: Detected <chip> ... total 2 MiB`. The board is expected to
carry an `mx25l1606e`.

**Result:** PASS (2026-12-14):
`SF: Detected mx25l1606e with page size 256 Bytes, erase size 4 KiB, total 2 MiB`
(chip name: mx25l1606e)

### 1.4 USB and the SSD

**Commands**

```
usb start
usb storage
usb tree
usb info
dm tree
```

**Must see.** `usb storage` lists the SSD as a hard disk of roughly 30 GB.

Record:

- The bridge's vendor:product ID: in `usb info`, the line
  ` - Vendor: 0x....  Product 0x....` of the mass-storage device.
  `0x152d` : `0x0578` (`JMicron USB to ATA/ATAPI Bridge`)
- Which port it is on: in `dm tree`, the `usb@...` controller above the
  `usb_mass_storage` entry. `usb@1c1c000` or `usb@1c1c400` is header port 2,
  `usb@1c1d000` or `usb@1c1d400` is header port 3; any other `usb@...` is one
  of the board's own sockets.
  `usb@1c1c000` (header port 2), at 480 Mb/s

If the SSD is not listed, run `usb reset` (a second `usb start` does nothing
once USB has started) and repeat `usb storage`. If it appears only then,
record that, set a power-good delay (milliseconds), save, and retest after a
power-cycle:

```
setenv usb_pgood_delay 2000
saveenv
```

Then power-cycle, stop at the prompt, and run `usb start` and `usb storage`.
Record the delay that works; it is not in the built-in environment yet, so the
builder needs the value.

Appears only after `usb reset`: no (the first `usb start` found it). Delay
that works: none needed

If the SSD never appears, record the `usb tree` and `dm tree` output and stop:
everything after this stage depends on it.

**Result:** PASS (2026-12-14):
`Device 0: Vendor: JMicron  Rev: 0404 Prod: Generic`, `Type: Hard Disk`,
`Capacity: 30208.0 MB = 29.5 GB (61865984 x 512)`.

### 1.5 Built-in environment

**Command**

```
printenv devctl_slot bootlimit
```

**Must see**

```
devctl_slot=A
bootlimit=3
```

**Result:** PASS (2026-12-14): `devctl_slot=A`, `bootlimit=3`.

### 1.6 The environment survives a power-cycle

**Do.** Save twice: the environment has two copies, and each `saveenv` writes
the other one. Then power-cycle, stop at the prompt, and print a variable.

**Commands**

```
saveenv
saveenv
```

(power-cycle, press a key at the countdown)

```
printenv devctl_slot
```

**Must see.** Each `saveenv` ends with `OK`. During the boot after the
power-cycle, the environment loads from SPI flash with **no** `bad CRC`
warning. `printenv` shows `devctl_slot=A`.

**Result:** PASS (2026-12-14): both `saveenv` ended with `OK`
(`Valid environment: 1`, then `2`). After the power-cycle,
`Loading Environment from SPIFlash... SF: Detected mx25l1606e ...` and `OK`,
with no `bad CRC` warning; `devctl_slot=A`.

---

## Gate 1 summary

| Step | Result |
|---|---|
| 0.1 SoC is H5 | PASS: `soc=00001718(H5)` |
| 1.1 / 1.1a U-Boot written (which one, which speed) | PASS: 1.1, over FEL, with a `sunxi-fel` built from git; 1.1a not needed |
| 1.2 Boots from SPI flash | PASS |
| 1.3 2 MiB flash detected (chip) | PASS: mx25l1606e |
| 1.4 SSD seen (vendor:product, port, delay needed) | PASS: `152d:0578`, `usb@1c1c000` (header port 2), no delay needed |
| 1.5 Built-in environment | PASS |
| 1.6 Environment survives a power-cycle | PASS |

---

## Stage 2: provisioning the SSD, and booting from it

Part 1 (2.1 to 2.6) partitions and fills the SSD from the U-Boot prompt, over
the serial line and over the network, checks that wrong input writes nothing,
and updates U-Boot from the prompt. Part 2 (2.7 to 2.15) boots Linux from the
SSD: the first boot, the data partition and the writable overlays, the boot
that goes on without them, and a run under load.

**Files.** Besides `u-boot-sunxi-with-spl.bin` (see "File" under "Before you
start"), this stage needs the root filesystem image, which
`bitbake devices-controller-image` builds; a build without it cannot run
this stage yet. Copy it out of the build and note its size:

```sh
cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-image-orange-pi-zero-plus.squashfs .
stat -c %s devices-controller-image-orange-pi-zero-plus.squashfs
```

Image size (bytes): 46297088 (the builds of `cb841a7` and of `b67edde`);
46301184 (the build of `70b4523`)

**Boot from SPI flash, never over FEL, for this part.** The provisioning
commands end by saving the environment. A U-Boot started over FEL keeps its
environment on an SD card, not in SPI flash, so it would erase and write the
whole SSD and then fail at that last step.

**Stop at the prompt at every power-cycle.** Once the SSD is provisioned
(2.2), U-Boot boots from it after the 2-second countdown unless you press a
key.

### 2.1 This build's U-Boot, with its default environment

A saved environment is kept when U-Boot is replaced, and the one saved in 1.6
may come from an earlier build that has no provisioning commands.

**Do.** If the flash holds U-Boot from an earlier build than the one under
test, first write this build's `u-boot-sunxi-with-spl.bin` as in 1.1 (or
1.1a). Remove the SD card, power-cycle, and stop at the prompt.

**Commands**

```
env default -a
saveenv
saveenv
printenv provision_ssd
```

**Must see.** `## Resetting to default environment`, each `saveenv` ending
with `OK`, and `provision_ssd=run devctl_prov_check devctl_prov_confirm && ...`.
If `printenv` says `## Error: "provision_ssd" not defined`, the flash still
holds an older U-Boot: repeat 1.1.

**Result:** (2026-12-16) The owner ran the commands in the session of 2.12,
before provisioning; the console output was not recorded.

### 2.2 Provision the SSD over the serial line

**Do.** The SSD must be the only USB storage device: no USB stick in any port.
picocom runs at 115200 as in "Serial console". At the prompt:

```
run provision_ssd
```

Then:

1. At `This erases the whole USB disk. Type ERASE to go on:`, type `ERASE`
   and press Enter.
2. At `## Switch baudrate to <speed> bps and press ENTER ...` (`<speed>` is
   `devctl_baud`: 1500000 unless you set another, see "Transfer speed"):
   `C-a C-b`, enter that speed, press Enter, then Enter again.
3. At `## Ready for binary (ymodem) download to 0x42000000 at <speed> bps...`:
   `C-a C-s`, give the file name
   `devices-controller-image-orange-pi-zero-plus.squashfs`, and start a
   stopwatch as you press Enter.
4. When `sb` has finished and U-Boot says
   `## Switch baudrate to 115200 bps and press ESC ...`: stop the stopwatch,
   then `C-a C-b`, enter `115200`, press Enter, then Esc.

U-Boot then checks the image, writes the partition table, the image into
both slots and zeros over the start of `data`, and saves the environment.

**Must see**

- `## Total Size      = 0x... = <n> Bytes`, with `<n>` equal to the image
  size you noted.
- `Writing GPT: success!`
- Three `usb write: device 0 block # ...` lines, each ending in
  `blocks written: OK`; the third has `count 32768` (16 MiB).
- The save of the environment, three lines (the number after
  `Valid environment:` is `1` or `2`, the copy just written):

  ```
  Saving Environment to SPIFlash... Erasing SPI flash...Writing to SPI flash...done
  Valid environment: 2
  OK
  ```

Then check the result:

```
part list usb 0
sqfsls usb 0:1 /boot
sqfsls usb 0:2 /boot
printenv devctl_slot upgrade_available bootcount
```

**Must see.** `part list` shows three partitions, `"rootfs_a"`,
`"rootfs_b"` and `"data"`; for the first two, End LBA minus Start LBA is
`0x5fffff` (3 GiB). Their Start LBA values are `0x00000800`, `0x00600800`
and `0x00c00800`: each partition starts on a 1 MiB boundary. (`0x00000022`
for the first one means U-Boot is older than the build under test, or its
saved environment is: repeat 2.1.) Both `sqfsls` list `fitImage`. `printenv` shows
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. Copy the three `guid:`
lines of `part list` into the result: a new partition table gets new ones.

If the transfer fails (`sb` reports errors, or U-Boot prints
`## Binary (ymodem) download aborted`), nothing was written. If U-Boot does
not answer the Esc afterwards, power-cycle the board and stop at the prompt.
Check the send command against "Serial console", set a lower speed (see
"Transfer speed") and run `provision_ssd` again. With
`setenv devctl_baud 115200` U-Boot does not ask to switch speed, and the
transfer runs at about 11 KB/s, roughly 1.5 minutes per MB of image (the
network route in 2.3 is much faster). provision_ssd saves the environment at
its end, so the speed stays set afterwards.

Transfer time (mm:ss): ______________ (no stopwatch time recorded; the
sender reported 47470 bytes/s for the 46297088 bytes, about 16:15)
Speed used: 500000

**Result:** (2026-12-14) Two runs.

- First run, build `cb841a7`: every "Must see" line of the step as it then
  stood. `## Total Size      = 0x02c27000 = 46297088 Bytes`,
  `Writing GPT: success!`, three `usb write` lines ending in
  `blocks written: OK` (blocks 34, 6291490 and 12582946; counts 90424, 90424
  and 32768), the save ending in `OK`; `fitImage` (11534816 bytes) in both
  slots; `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. The
  partitions started at `0x00000022`, `0x00600022` and `0x00c00022`, which
  is not a 4 KiB boundary; commit `b67edde` followed from that.
- Second run, after U-Boot was updated to the build of `b67edde` (2.5) and
  the environment reset: PASS on the checks after provisioning. Start LBA
  `0x00000800`, `0x00600800`, `0x00c00800`; End LBA `0x006007ff`,
  `0x00c007ff`, `0x03afffde`; `fitImage` (11534816 bytes) in both slots;
  `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. The output of the
  provisioning run itself, and whether it went over the serial line or the
  network, were not recorded.

(partition GUIDs of the second run: `rootfs_a`
`c0855e98-d397-4254-9762-d6dfb9f80d60`, `rootfs_b`
`7df8ac76-2cb9-46dd-bdb7-8456c08f15cf`, `data`
`ab0d7bc2-ccb5-49da-9431-b87a7964cbef`)

### 2.3 Provision the SSD over the network

**Do.** Connect the board's Ethernet port to the network of the PC, which
needs a DHCP server (a home router is one). On the PC, serve the image by
TFTP from a folder that only holds it; with dnsmasq, which then serves TFTP
and nothing else:

```sh
sudo mkdir -p /srv/tftp
sudo cp devices-controller-image-orange-pi-zero-plus.squashfs /srv/tftp/
sudo chmod 644 /srv/tftp/devices-controller-image-orange-pi-zero-plus.squashfs
sudo dnsmasq --no-daemon --port=0 --enable-tftp --tftp-single-port --tftp-root=/srv/tftp
```

If the PC runs a firewall, allow UDP port 69 in. Find the PC's address on
that network with `ip -4 addr`. At the U-Boot prompt, with that address in
place of `<pc-address>`:

```
setenv serverip <pc-address>
run provision_ssd_net
```

Type `ERASE` when asked.

**Must see**

- `DHCP client bound to address ...`
- `TFTP from server <pc-address>; our IP address is ...`, a row of `#`, a
  speed, and `Bytes transferred = <n> (... hex)` with `<n>` equal to the
  image size. (If the DHCP server names a TFTP server of its own, the command
  still uses `serverip`.)
- Then the same as in 2.2: `Writing GPT: success!`, three `usb write` lines
  ending in `blocks written: OK`, and the save ending in `OK`.

Then repeat the checks of 2.2 (`part list usb 0`, both `sqfsls`, `printenv`).
The `guid:` lines differ from those of 2.2; copy them into the result for 2.4.

Speed shown by TFTP: ______________

**Result:** ______________ (partition GUIDs: ______________)

### 2.4 Wrong input writes nothing

In each case below, U-Boot must print the message given, and **no**
`Writing GPT`, `usb write` or `Saving Environment` line. After all four,
`part list usb 0` must still show the `guid:` lines you copied in 2.3 (2.2 if
you skipped 2.3), and `printenv devctl_slot upgrade_available bootcount` must
still show `A`, `0`, `0`. If the board was power-cycled since the
provisioning, `bootcount` shows `1` instead: U-Boot counts every start in
memory, and saves the count only while an update is on trial. 2.8 reads the
saved value.

a. **Wrong word.** `run provision_ssd`, then type `erase` (lower case).
   Must see `Not confirmed. Nothing was written.`, and no request to switch
   speed. Then `run provision_ssd` again and type `don't`. Must see
   `syntax error`, then `Not confirmed. Nothing was written.`, and no request
   to switch speed. (U-Boot reads the answer back into a command line, and
   the single quote leaves that line unfinished. If U-Boot asks to switch
   speed instead, that is a fault: send nothing, power-cycle the board
   (nothing is written before a file has arrived), and report it.)

b. **Transfer cancelled.** `run provision_ssd`, type `ERASE`, switch speed
   and start sending the `.squashfs` as in 2.2. While it runs, stop the sender
   from a second terminal on the PC: `pkill -x sb` (or the name your `sb` has).
   U-Boot stops at once if the sender sent a cancel as it quit, otherwise
   when its retries run out, after about 40 seconds.
   Must see `## Binary (ymodem) download aborted`. Then switch back to 115200
   and press Esc as U-Boot asks. After a cancelled transfer U-Boot may not
   answer that Esc, at either speed: power-cycle the board then and stop at
   the prompt (nothing was written), and note it in the result.

c. **Wrong file.** `run provision_ssd`, type `ERASE`, and send a file that is
   not a SquashFS image: the `.swu` update file if the build has one yet,
   otherwise `u-boot-sunxi-with-spl.bin`. Must see
   `Not a SquashFS image. Nothing was written.`

d. **Two USB drives.** Plug a USB stick into a free USB port, then
   `run provision_ssd`. Must see
   `More than one USB storage device: unplug all but the SSD. Nothing was written.`,
   and no `ERASE` question. Unplug the stick afterwards and run `usb reset`,
   so that the SSD is USB device 0 again for the check above.

**Result:** (2026-12-14) a (`erase`) PASS a (`don't`) PASS b PASS (Esc
answered afterwards: no, neither at 115200 nor at 500000; the board was
power-cycled) c PASS d PASS
GUIDs unchanged: yes, after `usb reset`; `bootcount=1` after the power-cycle.
c and d are as the owner reported their messages; which file was sent in c
was not recorded.

### 2.5 Update U-Boot from the prompt

**Do.** Write the same `u-boot-sunxi-with-spl.bin` into SPI flash from the
running U-Boot:

```
run devctl_flash_uboot
```

Switch speed when asked, send `u-boot-sunxi-with-spl.bin` with `C-a C-s`,
then switch back and press Esc when asked, as in 2.2.

**Must see.** `## Total Size      = 0x... = <n> Bytes` with `<n>` the size of
`u-boot-sunxi-with-spl.bin`; `SF: Detected ...`; and
`<w> bytes written, <s> bytes skipped ...`, where `<w>` plus `<s>` is that
size (the flash already holds this file, so most or all of it is skipped).
Then power-cycle and stop at the prompt: the boot shows **no** `bad CRC`
warning (the environment area was not touched), and `printenv devctl_slot`
shows `devctl_slot=A`.

**Result:** (2026-12-14) The update itself was as required, with the build
of `b67edde`, a file that differs from the one the flash held:
`## Total Size      = 0x000d0785 = 853893 Bytes`,
`SF: Detected mx25l1606e ...`, and
`212992 bytes written, 640901 bytes skipped in 3.396s, speed 257248 B/s`
(212992 + 640901 = 853893). The boot right after the update was not
recorded. A later boot, after the environment had been reset and saved again
and the SSD provisioned, showed no `bad CRC` warning and `devctl_slot=A`.

### 2.6 The U-Boot update refuses a wrong file

**Do.** `run devctl_flash_uboot`, and send the `.squashfs` instead (the
transfer takes as long as in 2.2; the check comes after it).

**Must see.** `No Allwinner boot header: not a U-Boot image. Flash not changed.`
and no `SF:` or `bytes written` line. Then power-cycle and stop at the prompt:
U-Boot starts as before, with no `bad CRC` warning, and
`printenv devctl_slot` shows `devctl_slot=A`.

**Result:** PASS (2026-12-14), at 500000 (the sender's figure: 47486 bytes
per second): `## Total Size      = 0x02c27000 = 46297088 Bytes`, then, after
Esc, `No Allwinner boot header: not a U-Boot image. Flash not changed.`, with
no `SF:` or `bytes written` line. U-Boot answered the Esc after this
completed transfer. The next start, stopped at the prompt, loaded the
environment with `OK` and no `bad CRC` warning, and `printenv devctl_slot`
showed `devctl_slot=A`.

---

## Stage 2, part 2: booting from the SSD

**Before you start.** The SSD was provisioned in 2.2 or 2.3 with this
build's image and is the only USB storage device attached, unless a step
says otherwise. picocom runs at 115200. In this part, do **not** press a key
at the U-Boot countdown unless a step says so: U-Boot then boots the SSD by
itself.

**Logging in.** At the prompt that ends in `login:`, type `root` and press
Enter. The development image has no root password, so no password is asked
for. Commands below that start with `#` are typed at the Linux shell
(without the `#`).

**What the first seconds look like.** Before systemd starts, a small script
(the pre-init) finds the partition named `data` on the disk Linux booted
from, creates its filesystem if it is blank, mounts it on `/data`, and puts
the writable `/etc` on it. If any of that fails, it prints

```
DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.
```

and the boot goes on without `/data` (a "degraded boot"). Only 2.13 expects
that line; anywhere else it is a fault.

### 2.7 First boot from the SSD

**Do.** Power-cycle the board. Do not press a key.

**Must see** on the console, in this order:

- U-Boot: `Hit any key to stop autoboot`, USB starting, a line
  `<n> bytes read in ...` (the kernel file read from the SSD), and
  `Starting kernel ...`.
- Kernel messages, then this line once (`X` is a letter, the `3` is the
  `data` partition):
  `data-prepare: /dev/sdX3 is blank: creating the filesystem`.
  A few seconds of silence may follow while the filesystem is created.
- **No** line starting with `DEVCTL: /data is not available`.
- systemd's start-up messages, then the login prompt.

Log in, then:

```
# cat /proc/cmdline
# mountpoint /data
# grep -e ' /data ' -e ' /etc ' -e ' /root ' /proc/mounts
# systemctl --failed
```

**Must see**

- `/proc/cmdline` holds `root=PARTUUID=<guid>`, where `<guid>` is the
  `rootfs_a` GUID you copied in 2.3 (2.2 if you skipped 2.3; upper or lower
  case does not matter), and `devctl.slot=A`, `rootfstype=squashfs`, `ro`,
  `rootwait`.
- `/data is a mountpoint`.
- Three lines from `/proc/mounts`:
  `/dev/sdX3 /data ext4 rw,...`,
  `/data/overlay-etc/upper /etc overlay rw,...` and
  `overlay /root overlay rw,...`.

**Record.** The output of `systemctl --failed`. It is expected to say
`0 loaded units listed.` If it lists a unit, run
`systemctl status <unit> --no-pager` for each one and copy the output: it
does not stop this stage, but the builder needs it.

**Result:** PASS (2026-12-14, image of `b67edde`), with one failed unit.
On the console: `11534816 bytes read in 453 ms (24.3 MiB/s)`,
`Starting kernel ...`, once
`data-prepare: /dev/sda3 is blank: creating the filesystem` (about 11
seconds passed before `EXT4-fs (sda3): mounted filesystem`), no
`DEVCTL: /data is not available` line, and the login prompt. After the
login: `/data is a mountpoint`, and the three mounts
`/dev/sda3 /data ext4 rw,relatime`,
`/data/overlay-etc/upper /etc overlay rw,relatime,...` and
`overlay /root overlay rw,relatime,...`.
(`/proc/cmdline`:
`console=ttyS0,115200 root=PARTUUID=c0855e98-d397-4254-9762-d6dfb9f80d60 rootfstype=squashfs ro rootwait devctl.slot=A`;
failed units: `1 loaded units listed.`,
`systemd-networkd-persistent-storage.service`, with
`status=238/STATE_DIRECTORY` and
`Failed to set up special execution directory in /var/lib: Read-only file system`.
In the boot log the unit starts before `Bind mount volatile /var/lib`, the
step that makes `/var/lib` writable; commit `70b4523` followed from that:
the unit is masked.)

### 2.8 SPI flash and U-Boot environment seen from Linux

The environment tools on Linux (`fw_printenv`, `fw_setenv`) use
`/etc/fw_env.config`, which assumes 4 KiB flash sectors.

**Commands**

```
# cat /sys/class/mtd/mtd0/name
# cat /sys/class/mtd/mtd0/size
# cat /sys/class/mtd/mtd0/erasesize
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see**

- `size` is `2097152`.
- `erasesize` is `4096`. **If it is anything else, stop here and report it,
  with the three values. Do not run `fw_setenv`** or anything that writes
  the environment from Linux: the configuration would not match the flash.
- `fw_printenv` prints `devctl_slot=A`, `upgrade_available=0` and
  `bootcount=0`, and no error message.

**Result:** FAIL (2026-12-14, image of `b67edde`): Linux has no SPI flash.
`ls /sys/class/mtd/` prints nothing, `/sys/kernel/debug/devices_deferred`
holds `1c68000.spi`, and `fw_printenv devctl_slot upgrade_available bootcount`
prints `Cannot initialize environment`. The boot log has
`platform 1c68000.spi: deferred probe pending: (reason unknown)`, and the
journal of `devctl-confirm-boot` has
`the U-Boot environment cannot be read (fw_printenv -n upgrade_available failed with exit status 1): nothing confirmed`.
The kernel of this image was built without the driver of the DMA controller
(`CONFIG_DMA_SUN6I is not set`); the device tree gives SPI0 two DMA
channels, and the SPI driver does not start without that driver. Commit
`dd98b85` followed from that.

Repeated on the image of `70b4523`, which has the driver: PASS
(2026-12-14). name `spi0.0` size `2097152` erasesize `4096` fw_printenv
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`, no error message. On
the same boot `systemctl --failed` said `0 loaded units listed.` (see 2.7).

### 2.9 Read-only root, writable /data, /etc and /root

**Commands**

```
# touch /x
# date > /data/devctl-test
# date > /etc/devctl-test
# date > /root/devctl-test
# cat /data/devctl-test /etc/devctl-test /root/devctl-test
# sync
```

**Must see.** `touch: /x: Read-only file system` (the root filesystem is
read-only). The three `date > ...` commands print nothing, and `cat` prints
three dates and times (they may differ by a second; the board has no
battery-backed clock (before stage 5), so the date itself may be wrong).
Write them down: 2.10 looks for them.

**Result:** PASS (2026-12-14). The three files were written: read back after
the reboot of 2.10, each holds `Fri Mar 13 15:41:30 UTC 2026`. `touch /x`,
run on the same image on a later boot (2026-12-16), said
`touch: /x: Read-only file system`. (times written:
`Fri Mar 13 15:41:30 UTC 2026`, the same in all three)

### 2.10 Second boot: nothing formatted, files kept

**Do.** `# reboot`. Do not press a key at the countdown. Log in again.

**Must see** on the console: **no** `is blank: creating the filesystem` line
this time, and no `DEVCTL: /data is not available` line. Instead it shows
`data-prepare: e2fsck -p /dev/sdX3 exited with <n>`: the filesystem was
checked, not created. Record `<n>`; `0` is expected, `1` means the check
repaired something.

Then:

```
# mountpoint /data
# cat /data/devctl-test /etc/devctl-test /root/devctl-test
```

**Must see.** `/data is a mountpoint`, and the three files hold the times
you wrote down in 2.9.

**Result:** (2026-12-14) After the reboot: `/data is a mountpoint`, and
the three files hold the time written in 2.9. The console lines of that boot
were not recorded. (e2fsck exit code: not recorded for that boot; `0` on the
boot of 2.14, also a later boot of an existing filesystem)

### 2.11 The USB bridge, and whether it uses UAS

The image has no `lsusb`; the same information is in sysfs and in the
kernel log.

**Commands**

```
# grep -H . /sys/bus/usb/devices/*/idVendor /sys/bus/usb/devices/*/idProduct /sys/bus/usb/devices/*/product
# ls /sys/bus/usb/drivers/uas/ /sys/bus/usb/drivers/usb-storage/
# dmesg | grep -i -e 'usb ' -e 'uas' -e 'usb-storage' -e 'scsi' -e ' sd ' -e 'error' -e 'reset'
```

**Record**

- The SSD bridge's vendor and product ID (the `idVendor` and `idProduct`
  files of the same device directory; its `product` names it). It should be
  the ID you recorded in 1.4. `152d` : `0578` (`1-1`,
  `USB to ATA/ATAPI Bridge`), as in 1.4.
- Whether it uses UAS: an entry such as `1-1:1.0` under `drivers/uas/`, and
  `scsi host0: uas` in the log, mean yes; an entry under
  `drivers/usb-storage/` and `scsi host0: usb-storage` mean no.
  UAS: no (`1-1:1.0` is under `drivers/usb-storage/`, nothing under
  `drivers/uas/`; `scsi host0: usb-storage 1-1:1.0`).
- Any `error`, `reset` or `I/O error` line about the disk: copy it.
  None. The log has
  `usb-storage 1-1:1.0: Quirks match for vid 152d pid 0578: 1000000` and
  `sd 0:0:0:0: [sda] Disabling FUA`: the kernel's own setting for this
  bridge. The lines with `error` or `reset` in the output are not about the
  disk: `musb-sunxi 1c19000.usb: probe with driver musb-sunxi failed with error -22`
  (the micro-USB port) and three lines of the Wi-Fi driver.

**If the disk misbehaves** (such lines appear, the boot stalls on the disk,
or later steps show disk errors), turn UAS off for this bridge and repeat
2.10 and this step. Power-cycle, press a key at the countdown, and at the
U-Boot prompt, with the IDs recorded above in place of `<vid>` and `<pid>`
(four hex digits each, no `0x`):

```
setenv devctl_extra_args usb-storage.quirks=<vid>:<pid>:u
saveenv
boot
```

After the boot, `cat /proc/cmdline` must end in that setting, and the
bridge must now be listed under `drivers/usb-storage/`.

**Result:** (2026-12-14, image of `b67edde`) Recorded as above; the disk
did not misbehave. (quirk set: no)

### 2.12 Re-provisioning starts /data again

**Do.** Power-cycle the board and press a key at the countdown. Provision
again as in 2.3 (or 2.2): `setenv serverip <pc-address>` and
`run provision_ssd_net`, then `ERASE`. When it has finished, type `boot`.

**Must see**

- On the console, the first-boot line again:
  `data-prepare: /dev/sdX3 is blank: creating the filesystem`.
- After logging in:

  ```
  # mountpoint /data
  # ls /data/devctl-test /etc/devctl-test /root/devctl-test
  ```

  `/data is a mountpoint`, and `ls` reports
  `No such file or directory` for all three files: what was kept on `data`
  before is gone.

**Result:** PASS (2026-12-16). The three files were written, then the SSD was
provisioned over the serial line with the image of `70b4523` built with the
Wi-Fi credentials file. The boot after it showed
`data-prepare: /dev/sda3 is blank: creating the filesystem`, then
`EXT4-fs (sda3): mounted filesystem ... r/w`; after the login
`/data is a mountpoint`, and `ls` reported `No such file or directory` for
all three files. The output of the provisioning itself was not recorded.

(An earlier provisioning on 2026-12-14, with the image of `70b4523` without
credentials, also left the three files absent, but whether they had been
written before it was not recorded.)

### 2.13 Unusable data partition: the boot goes on degraded

This step damages the `data` partition on purpose and checks that the board
still boots to a login, without formatting it.

**Do.** Logged in after 2.12:

```
# dev=$(/usr/libexec/devctl/devctl-slot partition data); echo "$dev"
```

It must print a device ending in `3`, for example `/dev/sda3`. If it prints
nothing or an error, stop and report it. Then overwrite the first 4 MiB of
that partition with random bytes and restart at once, without unmounting
anything (so nothing writes the filesystem's own data back afterwards):

```
# dd if=/dev/urandom of="$dev" bs=1M count=4
# sync
# echo b > /proc/sysrq-trigger
```

The board restarts immediately. Do not press a key at the countdown.

**Must see** on the console:

- **No** `is blank: creating the filesystem` line: the partition is not
  blank, so it must never be formatted.
- `data-prepare: e2fsck -p /dev/sdX3 exited with <n>`, with `<n>` not `0`,
  then `data-prepare: cannot mount /dev/sdX3 on /data`.
- The line
  `DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.`,
  once from the pre-init and once more when systemd has started.
- The login prompt. Log in as usual.

Then:

```
# mountpoint /data
# ls -A /data
# systemctl status root.mount --no-pager
# systemctl --failed
```

**Must see**

- `/data is not a mountpoint`.
- `ls -A /data` prints nothing: nothing was created there.
- `root.mount` (the writable `/root`) is `inactive (dead)` with a line
  `ConditionPathIsMountPoint=/data was not met`: it was skipped, not failed.
- `systemctl --failed` does not list `root.mount` or
  `devctl-overlayfs-root-overlays.service`. Copy anything it does list.

**Recover.** Make the partition blank again so that the next boot creates a
new filesystem, then reboot (this is a new login, so look the device up
again; it must print the same device ending in `3`):

```
# dev=$(/usr/libexec/devctl/devctl-slot partition data); echo "$dev"
# dd if=/dev/zero of="$dev" bs=1M count=16
# sync
# reboot
```

**Must see** after the reboot: the first-boot line
`data-prepare: /dev/sdX3 is blank: creating the filesystem`, no `DEVCTL:`
line, and after logging in `mountpoint /data` says `/data is a mountpoint`.

**Result:** (2026-12-14, image of `70b4523`) The degraded boot was as
required. `devctl-slot partition data` printed `/dev/sda3`. After the damage
and the restart the console showed no `is blank` line, then
`data-prepare: e2fsck -p /dev/sda3 exited with 8`,
`data-prepare: cannot mount /dev/sda3 on /data`, the `DEVCTL:` line from the
pre-init and once more from systemd
(`echo[520]: DEVCTL: /data is not available - DEGRADED BOOT: ...`), and the
login prompt. After the login: `/data is not a mountpoint`, `ls -A /data`
printed nothing, `root.mount` was `inactive (dead)` with
`ConditionPathIsMountPoint=/data was not met`, and `systemctl --failed` said
`0 loaded units listed.` Between the `dd` and the restart, `sync` and the
shell made the kernel print `EXT4-fs error (device sda3)` lines: the
mounted filesystem had just been overwritten. After the recovery commands
and the reboot the console showed
`data-prepare: /dev/sda3 is blank: creating the filesystem`, then
`EXT4-fs (sda3): mounted filesystem ... r/w`, with no `DEVCTL:` line between
them; the output of the recovery commands was not recorded. After the login:
`/data is a mountpoint`. (e2fsck exit code: 8; recovered: yes)

### 2.14 A second USB drive does not change the boot disk

**Do.** Logged in after 2.13, note the `root=PARTUUID=...` value that
`# cat /proc/cmdline` shows: it names the SSD's `rootfs_a`. Then plug a USB
stick (any content, not provisioned with this firmware) into a free USB
port, `# reboot`, and do not press a key.

**Must see.** The board boots to the login prompt as in 2.10, with no
`DEVCTL:` line. Then:

```
# cat /proc/cmdline
# /usr/libexec/devctl/devctl-slot rootdev
# grep ' /data ' /proc/mounts
```

`root=PARTUUID=` has the same value as before the stick was added.
`devctl-slot rootdev` prints a device ending in `1`, and the `/data` line
names the device with the same letter ending in `3` (both on the SSD; the
letter itself may differ from earlier boots).

Unplug the stick afterwards.

**Result:** PASS (2026-12-16, image of `70b4523`). `/proc/cmdline` had
`root=PARTUUID=e1882082-9fce-40f4-a65c-184324ac1358` before the stick and
with it. With the stick the SSD was `sdb`, not `sda`:
`devctl-slot rootdev` printed `/dev/sdb1`, and `/proc/mounts` has
`/dev/sdb3 /data ext4 rw,relatime`. On the console:
`data-prepare: e2fsck -p /dev/sdb3 exited with 0`, then
`EXT4-fs (sdb3): mounted filesystem 178073f6-...`, the filesystem created in
the recovery of 2.13, and no `DEVCTL:` line between them.

### 2.15 Thirty minutes under load

**Do.** Logged in, note the temperatures at rest, then start load on all four
CPU cores and on the SSD:

```
# cat /sys/class/thermal/thermal_zone*/temp
# for i in 1 2 3 4; do (while :; do :; done) & done
# (while :; do dd if=/dev/zero of=/data/load bs=1M count=256 2>/dev/null; sync; rm -f /data/load; done) &
```

Leave it for 30 minutes, watching the console from time to time. Then:

```
# cat /sys/class/thermal/thermal_zone*/temp
# uptime
# dmesg | grep -i -e 'error' -e 'reset' -e 'disconnect' -e 'voltage' -e 'thermal'
# kill $(jobs -p)
# rm -f /data/load
```

(If `kill` leaves anything running, `reboot` stops it all.)

The temperatures are in thousandths of a degree Celsius (`45123` is
45.1 °C).

**Must see.** The board did not restart (`uptime` shows more than 30
minutes), and the console and the `dmesg` lines show no USB disconnect, disk
reset or I/O error. A restart, a disconnect or a disk error under load
points to the power supply (under-voltage): record it and report it.

**Result:** PASS (2026-12-16, image of `70b4523`). temperatures at rest
______________ (not recorded) after 30 minutes `53283` and `55308` (53.3 and
55.3 °C); `uptime` `up 33 min, load average: 6.94, 6.91, 6.04`; errors: none
about the USB or the disk, and no disconnect or voltage line. The `dmesg`
lines with `error` or `reset` are from the start-up: the micro-USB port
(`musb-sunxi ... failed with error -22`), the Wi-Fi driver, and the name of
a systemd unit.

---

## Gate 2 summary

| Step | Result |
|---|---|
| 2.1 This build's U-Boot, default environment saved | Run by the owner on 2026-12-16; output not recorded |
| 2.2 Provisioned over the serial line (transfer time, speed) | First run PASS at 500000, about 16 minutes (the sender's figure); second run, on the 1 MiB layout: checks PASS, run output not recorded |
| 2.3 Provisioned over the network (TFTP speed) | |
| 2.4 Wrong word, cancelled transfer, wrong file, two drives: nothing written | PASS; after the cancelled transfer U-Boot did not answer Esc until a power-cycle |
| 2.5 U-Boot updated from the prompt, environment kept | Update as required (212992 bytes written, 640901 skipped); the boot right after it was not recorded |
| 2.6 U-Boot update refuses the `.squashfs` | PASS |
| 2.7 First boot: `data` created, login, `/data`, `/etc`, `/root` mounted (failed units) | PASS; one failed unit on the image of `b67edde`, `systemd-networkd-persistent-storage.service`; none on the image of `70b4523` |
| 2.8 mtd0 size and erasesize, `fw_printenv` | FAIL on the image of `b67edde` (no `/dev/mtd0`); PASS on the image of `70b4523`: size 2097152, erasesize 4096, `fw_printenv` reads the environment |
| 2.9 Root read-only; `/data`, `/etc`, `/root` writable | PASS |
| 2.10 Second boot: nothing formatted, files kept | Files kept; e2fsck exit code not recorded for that boot, 0 on the boot of 2.14 |
| 2.11 USB bridge ID, UAS yes/no, quirk needed | `152d:0578`, UAS no, no quirk needed |
| 2.12 Re-provisioning empties `/data` | PASS |
| 2.13 Damaged `data`: degraded boot, nothing formatted, login works; recovered | PASS: degraded boot as required (e2fsck exit code 8), nothing formatted, login works; recovered (filesystem created again and mounted) |
| 2.14 Second USB drive: same boot disk | PASS; the SSD became `sdb` and was still found |
| 2.15 30 minutes under load: no restart (temperatures) | PASS; 53.3 and 55.3 °C after 30 minutes, at rest not recorded |

---

## Stage 3: network, SSH, the `.local` name, zram, watchdog

Steps 3.1, 3.3 and 3.6 to 3.8 were run on 2026-12-16, and 3.4, 3.9, 3.10,
3.13 to 3.15, 3.17 to 3.19 and the checks of 3.11 and 3.12 on 2026-12-19, all
without an Ethernet cable; nothing else in this stage has been run. It checks
what stage 2 could
not: Ethernet and Wi-Fi with DHCP, the board's name on the network, the claim
of the device by its owner over SSH, compressed RAM swap, and the hardware
watchdog. Steps 3.1 to 3.15 and 3.17 leave the board as they found it, 3.16 is
optional and resets the board, and 3.18 damages `data` on purpose, so it comes
last.

**Before you start**

1. **Wi-Fi credentials.** In the repository, copy
   `meta-devices-controller/recipes-connectivity/devctl-network/files/wifi-credentials.env.example`
   to `wifi-credentials.env` in the same directory and put your network's
   name (`WIFI_SSID`), passphrase (`WIFI_PSK`) and two-letter country
   (`WIFI_COUNTRY`) in it. The file is ignored by git: never commit it. Its
   values are written in clear into the image and the update file, and stay
   in `build/` and `sstate-cache/`: treat those as secret and do not hand
   them to anyone. Then build with `make build` (README, "Build"). Without
   the file the build still works, prints a warning, and ships a placeholder
   network (`CHANGE_ME`) that is turned off (`disabled=1`): Wi-Fi joins no
   network, and 3.3 fails. The same goes for the board's own access point
   (3.23): `AP_SSID` and `AP_PSK`.
2. **Install the new image.** Stage 2 is the only way to install an image
   yet: provision the SSD again with this build's
   `devices-controller-image-orange-pi-zero-plus.squashfs`, as in 2.2 or 2.3
   (boot from SPI flash, stop at the prompt, `run provision_ssd` or
   `run provision_ssd_net`, `ERASE`, then `boot`). **This erases the whole SSD
   including `/data`**: the files you made in stage 2, the hostname, the SSH
   host key and any key from an earlier claim are gone, and the first boot
   creates `data` again (2.12 shows this). The board is unclaimed again.
3. **U-Boot.** Stage 3 needs no change to it. If the sha256 of
   `u-boot-sunxi-with-spl.bin` in the deploy directory of your build is the
   one you noted under "File" for Gate 2 (since the partitions were moved
   to 1 MiB boundaries, commit `b67edde`, it starts `60548152`; the full
   value is in the deploy directory:
   `sha256sum build/tmp/deploy/images/orange-pi-zero-plus/u-boot-sunxi-with-spl.bin`),
   U-Boot in the SPI flash is current: do not write it again. If it differs,
   write it as in 1.1 and run 2.1 before installing the image.
4. **Network.** Ethernet cable from the board to a network with a DHCP server
   (a home router is one). The Wi-Fi network from the credentials file is in
   range and the board gets its address from DHCP there too. The PC from
   which you run the `ssh` steps is on the same network.

**The Ethernet interface's name.** The kernel calls the on-SoC interface
`eth0`; udev may rename it `end0`. The board takes its name from the on-SoC
interface only: it tries `end0` first, then `eth0`, and skips any interface
that is a USB device (a USB Ethernet adapter can be `eth0` once the on-SoC
one is `end0`; do not plug one in for this stage). Commands below use
`$eth`, which you set once per login on the board (it holds that interface):

```
# eth=$(for n in end0 eth0; do [ -e /sys/class/net/$n ] && ! readlink -f /sys/class/net/$n/device | grep -q /usb && echo $n && break; done); echo $eth
```

**Wi-Fi.** The driver creates two interfaces, `wlan0` and `wlan1`. Only
`wlan0` is configured and used. `wlan1` exists and stays down: that is
expected, and nothing waits for it.

**From the image that added 3.23 on**, the home network is joined by the USB
Wi-Fi dongle, `home0`, and the built-in adapter is the board's own access
point, `ap0`. Read `home0` for `wlan0` in 3.3 to 3.5, 4.3 and 4.12, also in the
name of its service and of its file in `/etc/wpa_supplicant`; the dongle must be
in the board. Instead of `wlan1`, the built-in adapter's first interface (as a
rule `wlan0`) is the one that stays down and `unmanaged`. In 3.4 the address of
`home0` is the dongle's own: the three places named there are the built-in
driver's. The results recorded in these steps are from the images before.

Log in on the serial console as in "Logging in" of stage 2, part 2. Commands
that start with `#` are typed on the board, those that start with `$` on the
PC. `<id>` below is the six hex digits at the end of the board's name.

### 3.1 First boot: no failed unit, and the name

**Do.** After the install in "Before you start", the board boots into the
new image. Log in on the serial console and run:

```
# systemctl --failed
# cat /proc/sys/kernel/hostname
# cat /etc/hostname
# cat /sys/class/net/$eth/address
# systemctl status devctl-mdns-hostname.service --no-pager
# journalctl -b -u devctl-mdns-hostname.service --no-pager
```

**Must see**

- `systemctl --failed` lists `0 loaded units`. If it lists a unit, copy the
  output of `systemctl status <unit> --no-pager`.
- The hostname is `devices-controller-<id>`, where `<id>` is the last six hex
  digits of the `$eth` address, in lower case (the address `02:42:ac:a1:b2:c3`
  gives `devices-controller-a1b2c3`). `/etc/hostname` holds the same name.
- `devctl-mdns-hostname.service` is `active (exited)`.
- If the hostname is just `devices-controller`, the board found no usable
  Ethernet address (none, unreadable, or all zero): the journal says so
  (`no usable on-SoC Ethernet address after 10s`). Stop and report it with the output of
  `ip -br link` and `cat /sys/class/net/*/address`.

Write `<id>` down: **<id> = ______________**

**Result:** PASS (2026-12-16). `systemctl --failed` said
`0 loaded units listed.`; the hostname and `/etc/hostname` are both
`devices-controller-<id>`, with the last six hex digits of the `eth0`
address; `devctl-mdns-hostname.service` is `active (exited)`,
`status=0/SUCCESS`.

### 3.2 Ethernet: 1000 Mb/s and a DHCP address

The image has no `ethtool`; the kernel's files give the same information.

**Commands**

```
# cat /sys/class/net/$eth/speed /sys/class/net/$eth/duplex /sys/class/net/$eth/operstate
# ip addr show $eth
# networkctl list --no-pager
```

**Must see.** `1000`, `full` and `up`. `ip addr` shows an `inet` address with
`dynamic` (from DHCP) on `$eth`, and `networkctl list` shows `$eth` as
`routable` and `configured`. If the speed is `100`, the cable or the switch
port is the first suspect: try another. If there is no address, copy
`journalctl -u systemd-networkd --no-pager | tail -n 30`.

**Result:** speed ______ address ______________

### 3.3 Wi-Fi: associated, with a DHCP address; wlan1 stays down

**Commands**

```
# ip addr show wlan0
# iw dev wlan0 link
# ip -br link show wlan1
# networkctl list --no-pager
# journalctl -b -u wpa_supplicant@wlan0 --no-pager | tail -n 20
```

**Must see**

- `iw dev wlan0 link` says `Connected to <bssid>` and shows the `SSID:` of
  your network, a frequency and a signal level. `ip addr show wlan0` has an
  `inet` address with `dynamic`.
- `wlan1` is listed and is `DOWN`; `networkctl list` shows it as
  `unmanaged`. That is expected. If `wlan1` is up or configured, copy the
  output and report it.
- No other interface is missing, and `systemctl --failed` still lists
  nothing.

**If it does not associate** (`Not connected.`): look at the journal lines
above for `authentication` or `4-way handshake` failures (a wrong
passphrase) or `no network with SSID found` (wrong name, out of range, or a
5 GHz-only network: the chip is 2.4 GHz). Check the name only, not the
passphrase:
`# grep -e ssid -e country /etc/wpa_supplicant/wpa_supplicant-wlan0.conf`.
`ssid="CHANGE_ME"` means the credentials file was missing at build time: go
back to "Before you start", step 1. Do not paste the passphrase line into a
report.

**Result:** PASS (2026-12-16). `iw dev wlan0 link` said `Connected to ...`
at 2462 MHz, `tx bitrate: 72.2 MBit/s`; `wlan0` had an `inet` address marked
`dynamic`, and `networkctl list` showed it `routable` and `configured`.
`wlan1` was `DOWN` and `unmanaged`. `eth0` was `no-carrier`: no cable was
connected. (SSID: the owner's network, not written here; signal: -52 dBm)

### 3.4 The Wi-Fi address stays the same across three reboots

The Wi-Fi driver takes the address of `wlan0` from one of three places, in
this order: the chip's own stored address (its efuse), then the device tree's
`local-mac-address` (U-Boot fills that in), then a random address that starts
with `00:e0:4c`. A random address changes at every boot, and then the router
would see a new device each time.

**Do.** Record the address now, then reboot three times (`# reboot`, log in)
and record it after each:

```
# cat /sys/class/net/wlan0/address
```

Once, to see which source was used:

```
# find /sys/firmware/devicetree/base -name local-mac-address
# dmesg | grep -i -e 'mac addr' -e efuse
```

If `find` lists a file under a `wifi@` node, `hexdump -C <file>` shows its
bytes (the board's `od` does not take `-An -tx1`): when they are the address
shown, the device tree gave it. The driver takes the device tree's address
only when the chip's own is not valid, and prints `assign random MAC` when it
has neither. Copy the outputs. In an image whose driver prints nothing
(level 0, 3.19), `dmesg` shows none of the driver's lines; the `hexdump`
comparison is what counts.

**Must see.** The same address after every reboot (four readings, all
equal), and not an address that starts `00:e0:4c` with changing bytes after
that prefix. **If the address changes from one boot to the next, stop and
report it with the four readings and the outputs above: a fix task is needed
(spec section 11).** Do not go on to the next steps expecting a fixed address
on the network.

**Result:** PASS (2026-12-19). Four equal readings: `12:01:91:` followed by
the three bytes of `<id>`, before the first reboot (and on 2026-12-16) and
after each of three. Source: the device tree. `hexdump -C` of
`soc/mmc@1c10000/wifi@1/local-mac-address` shows the same six bytes; the
driver says `ERROR invalid phy efuse and read from file fail, will use driver
default!!`, then `rtw_macaddr_cfg mac addr:` with that address, and no
`assign random MAC` line.

### 3.5 Both links up: the default route prefers Ethernet

**Commands**

```
# ip route
# ip route get 192.0.2.1
```

**Must see.** Two default routes: `default via ... dev $eth ... metric 10`
and `default via ... dev wlan0 ... metric 20`, and `ip route get` names
`$eth`, not `wlan0` (the address is only a documentation address; nothing is
sent).

Then unplug the Ethernet cable, wait 10 seconds and run `ip route get
192.0.2.1` again: it must now name `wlan0`. Plug the cable back in, wait for
the DHCP address (`ip -br addr show $eth`) and check that `ip route get`
names `$eth` again.

**Result:** ______________

### 3.6 The clock is synchronised

**Command** (the board has no battery-backed clock (before stage 5); it
learns the time over the network, which can take a minute after the network
is up):

```
# timedatectl
```

**Must see.** `System clock synchronized: yes` and `NTP service: active`,
and a date and time that are right. If it still says `no` after five
minutes: `# timedatectl timesync-status` and
`# journalctl -u systemd-timesyncd --no-pager | tail -n 20`, and copy them (the
board needs to reach an NTP server on the internet).

**Result:** PASS (2026-12-16, over Wi-Fi). `System clock synchronized: yes`,
`NTP service: active`, and the time agreed with the PC's.

### 3.7 The `.local` name, with one mDNS responder

**On the board**

```
# systemctl status avahi-daemon --no-pager
# resolvectl status | grep -i -e mdns -e llmnr
# journalctl -b -u avahi-daemon --no-pager | grep -i -e conflict -e withdrawing -e registering
```

**Must see.** `avahi-daemon` is `active (running)`. In the `resolvectl`
output every `mDNS` and `LLMNR` setting is `no` (or `-mDNS`, `-LLMNR`):
systemd-resolved must not answer mDNS next to Avahi. The journal has a line
`Registering new address record ... on $eth` (or `end0`; `wlan0` without an
Ethernet cable) and **no** `Host name conflict` line. On a network with IPv6
one `Withdrawing address record for fe80::... on <interface>` is normal:
Avahi publishes the link-local address only until the interface has another
IPv6 address. A withdrawn address of any other kind is not expected.

**From the PC** (with `<id>` from 3.1):

```sh
$ ping -c 3 devices-controller-<id>.local
$ avahi-resolve -n devices-controller-<id>.local      # if avahi-utils is installed
$ avahi-browse -rt _ssh._tcp                          # if avahi-utils is installed
```

**Must see.** `ping` gets replies. `avahi-browse` lists the service
`Devices Controller SSH on devices-controller-<id>` on port 22.

If the name does not resolve from the PC but the board's address (from 3.2)
answers `ping`, the board's side may still be right: check that your PC
resolves `.local` names at all (for example with another device's name).

**Result:** PASS (2026-12-16, over Wi-Fi). `avahi-daemon` is
`active (running)`; all four `resolvectl` lines have `-LLMNR -mDNS`. The
journal registers the addresses on `wlan0`, has no conflict line, and has one
`Withdrawing address record for fe80::... on wlan0`, right after a global
IPv6 address was registered. From the PC: `ping` of the `.local` name
`3 received, 0% packet loss`, and `avahi-browse` lists
`Devices Controller SSH on devices-controller-<id>`, port 22, over IPv4 and
IPv6.

### 3.8 Before the claim: the serial console does not claim

**Do.** On the serial console (log in again if you rebooted):

```
# ls -l /root/.ssh/authorized_keys
# grep DROPBEAR /etc/default/dropbear
# stat -c %a /root
# systemctl status dropbear.socket --no-pager
```

**Must see.** `No such file or directory` for the key file;
`DROPBEAR_EXTRA_ARGS` contains `-B` and does **not** contain `-s`; `700`; and `dropbear.socket` is
`active (listening)`. Logging in on the serial console, as you just did, must
not have started the claim: nothing was printed about a key.

A board that already ran an image older than this stage's (one without the
SSH claim) keeps `/root` at `755`: the mode is applied only when
`/data/upper/root` is first created.
With the install in "Before you start" this does not apply, because the
install made `data` anew. If you skipped it and `stat` prints `755`, run
`# chmod 0700 /data/upper/root`, then reboot, or provision again.

**Result:** PASS (2026-12-16). No key file;
`DROPBEAR_EXTRA_ARGS=" -B"`; `700`; `dropbear.socket` is
`active (listening)`, `Accepted: 0`. Nothing about a key was printed on the
serial console.

### 3.9 The first SSH login claims the device

**Do.** On the PC, with `<id>` from 3.1:

```sh
$ ssh root@devices-controller-<id>.local
```

Answer `yes` to the host-key question. The root password is empty: press
Enter at `password:` if it asks.

**Must see.** The claim prints a banner, `This is the ONLY time this key will
be shown`, and a block that starts `-----BEGIN OPENSSH PRIVATE KEY-----`.
Copy the whole block (from the first line of `-----BEGIN` to the last of
`-----END`) into a file `devctl-<id>-id_ed25519` on the PC, then:

```sh
$ chmod 600 devctl-<id>-id_ed25519
```

**The claim is complete only when this line appears, after the key:**

```
Password login is now disabled for this device.
```

Do not log out before you have saved the key and seen the line.

**If the line does not appear**, the key may not be valid yet. Log in again
without the key and read what the device says:

```sh
$ ssh -o PubkeyAuthentication=no root@devices-controller-<id>.local
```

The messages begin with `devctl-ssh-claim:`. `not claimed, the key shown is
NOT valid, the next login tries again` means nothing changed: this login
makes a new key, so discard the old one. `claimed: the key shown is valid and
password login is off` means it did finish: keep the key. `the key shown is
installed, but password login may still be on: check /etc/default/dropbear`
means the key works and `-s` may be missing: on the serial console look at
`grep DROPBEAR /etc/default/dropbear`, and copy the output. `cannot write to
/root/.ssh` or `cannot edit /etc/default/dropbear` mean a mount or a file is
not as it should be: copy the message and `mount | grep -e /root -e /etc`.

`could not take the claim lock /run/devctl-ssh-claim.lock: another session is claiming this device; if none is, restarting the device clears the lock.`
(or the same after `the claim lock /run/devctl-ssh-claim.lock exists`)
means another login is claiming the board, or a claim was cut off. Close
every other SSH session to the board and log in again. If the line comes
again with no other session open, restart the board on the serial console
(`# reboot`) and log in again.

`WARNING: an SSH key is installed but password login is still ON.` is
followed by two lines:
`If you hold the private key for /root/.ssh/authorized_keys, add -s to DROPBEAR_EXTRA_ARGS in /etc/default/dropbear to turn password login off.`
and
`If you do not, leave -s out: remove /root/.ssh/authorized_keys and log in again over SSH to be given a new key.`
A key is installed and `-s` is missing. Find out whether the key you saved
is that key (this runs no claim):

```sh
$ ssh -i devctl-<id>-id_ed25519 -o IdentitiesOnly=yes -o PreferredAuthentications=publickey root@devices-controller-<id>.local true; echo "exit $?"
```

`exit 0` means you hold it: add `-s` on the board, as the line says, and
check:

```
# sed -i 's/^DROPBEAR_EXTRA_ARGS="\(.*\)"/DROPBEAR_EXTRA_ARGS="\1 -s"/' /etc/default/dropbear; sync
# grep DROPBEAR /etc/default/dropbear
```

The `DROPBEAR_EXTRA_ARGS` line must now end in ` -s"`; go on with 3.10. Any
other result (`Permission denied`, or you discarded the key after a
`NOT valid` line, or saved none): never add `-s`, it would lock SSH out.
Remove the key file instead, then log in again as at the start of this step:
a new key is shown.

```
# rm /root/.ssh/authorized_keys; sync
```

**Result:** (2026-12-19) The owner made the claim; its output is not recorded
here, because it holds the private key. What the claim leaves behind was seen
in 3.11: the key file, written at the time of the claim, and `-s`. Whether
the confirming line appeared: ______________

### 3.10 Password login is refused now

**Do.** On the PC:

```sh
$ ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive root@devices-controller-<id>.local
```

**Must see.** `Permission denied`; no shell, and no claim message. (Press
Enter if it asks for a password.)

**Result:** PASS (2026-12-19), seen after the second claim of 3.17: the same
command printed `Permission denied (publickey).` and gave no shell: the board
offers no password method. After the first claim it was not recorded.

### 3.11 The key works

**Do.**

```sh
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local
```

then on the board:

```
# stat -c %a /root
# grep DROPBEAR /etc/default/dropbear
# ls -l /root/.ssh/authorized_keys
```

**Must see.** The login needs no password and prints no key and no claim
message. `stat` prints `700`; `DROPBEAR_EXTRA_ARGS` now contains `-s` as well
as `-B`; `authorized_keys` exists.

**Result:** (2026-12-19) On the board: `700`;
`DROPBEAR_EXTRA_ARGS=" -B -s"`; `authorized_keys` exists (`-rw-------`,
`root`, 112 bytes). The login itself was not recorded: ______________

### 3.12 After a reboot the key still works, with no host-key warning

**Do.** `# reboot` (over SSH, or on the serial console). When the board is
back, from the PC:

```sh
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local
```

**Must see.** The login works, with no password question, and **no**
`WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` and no new-host question:
the SSH host key lives in `/etc/dropbear` on the `/etc` overlay and is the
same after the reboot. On the board, `stat -c %a /root` still prints `700`.
If the warning appears, do not remove the old entry; copy the whole message
and report it.

**Result:** (2026-12-19) After the reboot `stat -c %a /root` printed `700`.
The login itself (key accepted, no host-key warning) was not recorded:
______________

### 3.13 The name is unchanged after the reboot

**Commands** (on the board):

```
# cat /proc/sys/kernel/hostname
# cat /etc/hostname
# journalctl -b -u devctl-mdns-hostname.service --no-pager
```

**Must see.** The same `devices-controller-<id>` as in 3.1, in both files.
The journal shows the service started and finished without a message: the
file already had a name, so the script did nothing.

**Result:** PASS (2026-12-19). Both files hold the same
`devices-controller-<id>` as in 3.1. The journal of this boot has only the
`Starting` and `Finished` lines of the service, and nothing from the script.

### 3.14 zram swap: about half of the RAM

**Commands**

```
# cat /proc/swaps
# swapon --show
# zramctl
# grep MemTotal /proc/meminfo
# systemctl status dev-zram0.swap zram-swap.service --no-pager
# dmesg | grep -i zram
```

**Must see.** `/dev/zram0` is in `/proc/swaps` as a swap device (type
`partition`) with a size of about half of `MemTotal` (the sizes are in KiB
in `/proc/swaps` and `MemTotal`; the swap is about 2 % less than half,
because the script gives `zramctl` half of `MemTotal` as `KB`, units of
1000 bytes, and one page goes to the swap header).
`zramctl` shows `ALGORITHM` `lz4`. Both units are `active`. `dmesg` shows no
error about zram and no attempt to load a module.

**Result:** PASS (2026-12-19). MemTotal `485944 kB`, swap size `237276`
(`231.7M`), algorithm `lz4`. Both units are active; the kernel log has
`zram: Added device: zram0` at 0.24 s, no error and no module load.

### 3.15 The watchdog is armed

**Commands**

```
# systemctl show -p RuntimeWatchdogUSec
# dmesg | grep -i -e watchdog -e wdt
# cat /sys/class/watchdog/watchdog0/timeout /sys/class/watchdog/watchdog0/state
# journalctl -b --no-pager | grep -i watchdog
```

**Must see.** `RuntimeWatchdogUSec=16s`. The kernel log has a line like
`sunxi-wdt 1c20ca0.watchdog: Watchdog enabled (timeout=16 sec, nowayout=0)`.
systemd (PID 1) prints `Using hardware watchdog /dev/watchdog0: 'sunxi-wdt'`
and `Watchdog running with a hardware timeout of 16s.`: it has opened the
watchdog, set the time, and feeds it from then on. The files `timeout` and
`state` exist only in a kernel built with `CONFIG_WATCHDOG_SYSFS`, which this
image does not have (seen 2026-12-19): `No such file or directory` is
expected for both. In a kernel that has them, `timeout` prints `16` and
`state` prints `active`. If systemd's two lines are missing, or name another
time, copy all four outputs and report them.

**Result:** PASS (2026-12-19), by the kernel's and systemd's lines.
`RuntimeWatchdogUSec=16s`;
`sunxi-wdt 1c20ca0.watchdog: Watchdog enabled (timeout=16 sec, nowayout=0)`;
`Using hardware watchdog /dev/watchdog0: 'sunxi-wdt', version 0.`;
`Watchdog running with a hardware timeout of 16s.` The board was still up two
minutes later. `timeout` and `state`: `No such file or directory`.

### 3.16 (Optional, resets the board) The watchdog fires

This step stops systemd from running, on purpose, to see the board reset by
itself. It ends with the board restarting. Skip it if you do not want that.
Nothing was run to confirm that this method works on this board.

**Do.** On the serial console, because SSH will drop:

```
# sync
# kill -SEGV 1
```

systemd's crash handler freezes PID 1 without rebooting (its default). With
nothing feeding the watchdog, the SoC resets the board about 16 seconds
later.

**Must see.** A line from systemd that says it caught a signal and is
freezing (`Freezing execution.`), no further output, and then, within about
30 seconds, the U-Boot start-up banner again. The board then boots into the
login prompt as usual. If nothing happens within one minute, note the last
console lines, power-cycle the board, and report it: the watchdog may not be
armed, or `kill -SEGV 1` may not have frozen systemd on this system.

**Result:** ______________ (seconds until restart: ______)

### 3.17 Lost key: recovery from the serial console

If the private key is lost, or the claim did not finish, the serial console
gets the owner back in. This step does it once, on purpose, and claims again.

**Do.** On the serial console, logged in:

```
# rm /root/.ssh/authorized_keys
# sed -i 's/ -s"$/"/' /etc/default/dropbear
# grep DROPBEAR /etc/default/dropbear
# sync
```

(Without the `sed`, remove ` -s` from the `DROPBEAR_EXTRA_ARGS` line with
any editor.) Then from the PC, which has the same host key as before so no
warning is expected:

```sh
$ ssh root@devices-controller-<id>.local
```

**Must see.** `grep` shows `DROPBEAR_EXTRA_ARGS` with `-B` and without `-s`.
The login claims again as in 3.9: a **new** private key and the line
`Password login is now disabled for this device.` Save the new key. The old
key no longer works (`Permission denied`), the new one does, and password
login is refused as in 3.10.

**Result:** (2026-12-19) The owner removed the key file and `-s` on the serial
console and claimed again; the console's output and the claim's are not
recorded here (the claim's holds the private key). From the PC, with
`IdentitiesOnly=yes` and public keys only: the old key
`Permission denied (publickey).`, `exit 255`; the new key `exit 0`. The
password login of 3.10: `Permission denied (publickey).` Whether `grep`
showed `-B` without `-s`, and whether the confirming line appeared:
______________

### 3.18 Degraded boot: SSH is refused, the serial console works

This repeats the damage of 2.13: it overwrites the start of the `data`
partition, so **`data` is lost** (the claim, the host key and the hostname
file). Do it last.

**Do.** Follow 2.13 from "**Do.**" up to and including the restart (the
`dev=...` line, `dd`, `sync`, `echo b`) and do not press a key at the
countdown. Log in on the serial console. Then:

```
# mountpoint /data
# cat /proc/sys/kernel/hostname
# ls /etc/hostname
# systemctl --failed
# systemctl status devctl-mdns-hostname.service dropbear.socket --no-pager
```

and from the PC:

```sh
$ ping -c 3 devices-controller-<id>.local
$ ssh root@devices-controller-<id>.local
```

**Must see**

- The serial console works and shows the `DEVCTL: ... DEGRADED BOOT` line.
  `/data is not a mountpoint`.
- The hostname is still `devices-controller-<id>` for this boot (the service
  sets it from the MAC address even though `/etc` is read-only), and
  `ls /etc/hostname` says `No such file or directory`.
- `devctl-mdns-hostname.service` is `active (exited)` and is **not** failed;
  `systemctl --failed` lists nothing. `dropbear.socket` is `inactive (dead)`
  with `ConditionPathIsMountPoint=/data was not met`.
- From the PC, `ping` may work (the network does not need `/data`), but `ssh`
  is **refused** (`Connection refused`): Dropbear is off in a degraded boot.

**Recover** as in 2.13 ("**Recover.**": zero the partition and reboot). The
board comes back with a new, empty `data`: it is **unclaimed** again, has a
new SSH host key, and the PC will warn about the changed host key. Remove the
old entry with `ssh-keygen -R devices-controller-<id>.local` and, if you want
to keep using the board, claim it again as in 3.9.

**Result:** PASS (2026-12-19). The serial console showed
`echo[520]: DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.`
and the login prompt; the lines before it (the pre-init's, `e2fsck`) were not
recorded. `/data is not a mountpoint`; the hostname is
`devices-controller-<id>`; `ls /etc/hostname`: `No such file or directory`;
`systemctl --failed`: `0 loaded units listed.`
`devctl-mdns-hostname.service` is `active (exited)`, `status=0/SUCCESS`, and
its journal has `cannot write /etc/hostname (read-only /etc in a degraded
boot?): 'devices-controller-<id>' is set for this boot only`.
`dropbear.socket` is `inactive (dead)`,
`ConditionPathIsMountPoint=/data was not met`. From the PC: `ping` 3 of 3
(over IPv6), `ssh`: `Connection refused`. The recovery was done by
provisioning the SSD again (stage 4, "Before you start"): its first boot
printed `data-prepare: /dev/sda3 is blank: creating the filesystem` and
`EXT4-fs (sda3): mounted filesystem ... r/w`, and `/etc/hostname` holds the
name again.

### 3.19 One log daemon, and a quiet Wi-Fi driver

This step needs an image built at or after the commit
`fix: one log daemon, and the Wi-Fi driver logs errors only`; the level `0`
comes with the commit `rtl8189fs: the Wi-Fi driver prints nothing`. It changes
nothing on the board and can be run whenever the board is up: before 3.18,
after its recovery, or in stage 4 on a slot that an update wrote.

**Commands**

```
# ps | grep -e klogd -e syslogd
# cat /sys/module/8189fs/parameters/rtw_drv_log_level
# journalctl -b --no-pager | wc -l
# journalctl -b --no-pager | grep -c RTW
# journalctl -b --no-pager | grep -c 'kernel\['
```

**Must see.** `ps` lists only the `grep` itself: neither `klogd` nor
`syslogd` runs, and journald is the only log daemon. The level is `0`: the
driver prints nothing, so the `RTW` count is `0` too, and no `RTW:` line
comes out on the serial console. (An image between the two commits has `2`,
which is not errors only: every level keeps the levels below it, and level
1 prints the whole connection, from `start auth` to the keys, on the serial
console too.) The last count is `0`: a line tagged `kernel[<number>]` is a
second copy of a kernel line, made by `klogd`. To read everything the driver
can say while looking for a Wi-Fi fault, raise the level until the next
restart:
`# echo 4 > /sys/module/8189fs/parameters/rtw_drv_log_level`.

**Result, image of `70b4523`, which does not have the change** (2026-12-19):
`klogd` and `syslogd` both run; the level is `4`; the boot's journal has 2445
lines, 1492 of them `RTW`; kernel lines are there a second time as
`kernel[<number>]`. After `echo 2` into the parameter by hand the driver
logged nothing in two minutes (4 lines in the two minutes before).

**Result, image with the change, against the Must-see of then (level `2`, `RTW`
a small part):** PASS on the counts (2026-12-19, image of
`3ec1bbb` provisioned on the SSD, its first boot). `ps` listed only the
`grep`; the level is `2`; the boot's journal has 687 lines, 84 of them `RTW`,
and `0` tagged `kernel[`. Which lines the 84 are: ______________

**Result, image with level `0`:** PASS (2026-12-24, image of `5a68abd`,
installed into slot B by an update, confirmed at its first start; run by
Claude Code over SSH and on the serial console from the PC). `ps` listed
only the command's own shell and the `grep`; the level is `0`; the boot's
journal has 581 lines, `0` of them `RTW`, and `0` tagged `kernel[`; `dmesg`
has no `RTW` line. On the serial console no `RTW:` line from U-Boot to the
`login:` prompt and in the two minutes after it, Wi-Fi joined
(`wpa_state=COMPLETED`); the only line naming the driver is the kernel's
`8189fs: loading out-of-tree module taints kernel.` The four `RTW:` lines
in the capture came before `reboot: Restarting system`: the shutdown of the
slot A image, at level `2`.

### 3.20 Administration tools: tmux, nano, curl, rsync; no vi

This step needs an image built at or after the commit
`devctl: tmux, curl, rsync and nano; BusyBox without vi`. It changes nothing
on the board but two files in `/tmp`, which is in RAM.

**Commands.** Over SSH, in the login shell:

```
# echo "$EDITOR $VISUAL"
# tmux -V; nano --version | head -n 1
# curl --version | head -n 1; rsync --version | head -n 1
# command -v vi || echo "no vi"; busybox vi
# curl -sS -o /dev/null -w '%{http_code}\n' https://example.com
# tmux new-session -d -s check -x 80 -y 24 'nano /tmp/tmux-check'; sleep 1
# tmux capture-pane -p -t check | head -n 1
# tmux show-options -s editor; tmux show-options -g -w mode-keys
# tmux kill-session -t check
# TERM=xterm-kitty sh -l -c 'echo "$TERM"'; TERM=vt220 sh -l -c 'echo "$TERM"'
```

From the PC, in the repository:

```
$ rsync -av -e "ssh -i devctl-<id>-id_ed25519" README.md root@devices-controller-<id>.local:/tmp/
```

On the serial console: `# echo "$TERM"`, then `# nano /tmp/nano-check`, type
a line, `Ctrl-O`, `Enter`, `Ctrl-X`, then `# cat /tmp/nano-check`.

**Must see.** `nano nano`. A version line from each of the four programs
(without a UTF-8 locale tmux stops with `need UTF-8 locale` instead). `no vi`,
and `busybox vi` answers `vi: applet not found`. `200` from curl: HTTPS works
with the CA bundle. The line `capture-pane` shows is nano's title bar
(`GNU nano`): nano draws inside tmux, where the terminal is `screen`.
`editor nano` and `mode-keys emacs`: tmux took nano from `VISUAL`, not vi.
`xterm-256color`, then `vt220`: a login shell on a terminal whose name the
terminal database lacks (kitty's `xterm-kitty`) gets `xterm-256color`, and one
the database has keeps its name. rsync lists `README.md` and ends with
`sent ... bytes`. On the serial console `vt220` (systemd's name for a serial
terminal when `/usr/share/terminfo` lacks the one the terminal reports; the
image has no `/usr/share/terminfo`), and nano draws its screen and the file
holds the line typed.

**Result:** PASS (2026-12-25, image of `99ffe2c` installed into slot B and
confirmed). Over SSH, in a login shell (`sh -l`): `nano nano` (a non-login
shell has neither). `tmux 3.6a`, `GNU nano, version 9.0`, `curl 8.19.0`
(OpenSSL 3.5.9), `rsync version 3.5.1`. `no vi`; `busybox vi` answers
`vi: applet not found`, exit 127. curl `200`. `capture-pane` shows nano's
title bar, `GNU nano 9.0  /tmp/tmux-check`. `editor nano`, `mode-keys emacs`.
`xterm-256color`, then `vt220`. rsync from the PC listed `README.md` and ended
with `sent ... bytes`; the copy on the board has the same SHA-256 as the PC's.
On the serial console, run by Claude Code from the PC (a script typing the
keys; it answered the console's cursor-position query with 24 rows and 80
columns, as a terminal does): `vt220`; nano drew its title bar
(`GNU nano 9.0  /tmp/nano-check`) and its two help lines, `Ctrl-O`, `Enter`
wrote the file (`[ Wrote 1 line ]`), `Ctrl-X` returned to the prompt, and
`cat` shows the line typed.

---

### 3.21 The CPU slows down when it is hot

This step needs an image built at or after the commit
`linux: the CPU slows down at 80 degrees`. Nothing gets hot: the kernel is told
a simulated temperature. **Never write 100000 or more into `emul_temp`:** that
is the limit at which the kernel shuts the board down.

**1. The sensor and the speeds.** Over SSH, in one session for parts 1 to 3:

```
# P=/sys/devices/system/cpu/cpufreq/policy0; Z=/sys/class/thermal/thermal_zone0
# C=/sys/class/thermal/cooling_device0
# cat $P/scaling_driver $P/scaling_governor $P/scaling_available_frequencies
# cat $Z/type $Z/temp $C/type $C/max_state
# grep ths /proc/interrupts; sleep 5; grep ths /proc/interrupts
# sleep 10; read f < $P/scaling_cur_freq; echo $f
# (while :; do :; done) & L=$!
# sleep 2; cat $P/scaling_cur_freq
```

**Must see.** `cpufreq-dt`, `schedutil`, `408000 648000 816000`. `cpu-thermal`
with the real temperature, `cpufreq-cpu0`, `2`. The count of `ths`, the
temperature sensor, rises by about 20 or more in the 5 seconds: only this tells
the kernel about a real temperature, the simulated one goes around it. At rest
`408000` or `648000`. Under load `816000`.

If you stop anywhere before the end of part 3, clean up. A simulated temperature
that stays hides the real one, and the CPU would not slow down at 80 °C:

```
# kill $L; echo 0 > $Z/emul_temp; echo 816000 > $P/scaling_max_freq
```

(A restart does the same.)

**2. Hot, then cool again.** The load from part 1 still runs:

```
# for t in 79000 82000 84000 81000 79000 70000; do echo $t > $Z/emul_temp; sleep 2; echo "$t: state $(cat $C/cur_state), $(cat $P/scaling_cur_freq)"; done
# echo 0 > $Z/emul_temp; sleep 2; cat $Z/temp $C/cur_state
```

**Must see.** Six lines:

| Simulated | State | Speed | Why |
|---|---|---|---|
| 79000 | 0 | 816000 | below the limit |
| 82000 | 1 | 648000 | over 80 °C: one step |
| 84000 | 2 | 408000 | still rising: the second step |
| 81000 | 1 | 648000 | falling: one step back |
| 79000 | 1 | 648000 | not yet below 78 °C |
| 70000 | 0 | 816000 | cool again |

Then the real temperature, and `0`.

**3. The speed is real, and many changes of it.** The numbers above are what the
kernel believes. The same work, timed at both speeds, shows what the CPU does.
Then 4000 changes under load, each one waited for, and the end of the load;
about two minutes. (If the line that starts with `i=0` does not end within five
minutes, stop it with `Ctrl-C`, record it and clean up as above: a change did
not happen.) The pause, `sleep 0.01`, is needed: when the limit goes down and up
again within a few milliseconds, the kernel's speed control (`schedutil`) can
miss it, and the CPU stays at the low speed until its load changes. The cooling
does not do that: the sensor reports only every 250 ms.

```
# to() { echo $1 > $P/scaling_max_freq; f=; until [ "$f" = $1 ]; do read f < $P/scaling_cur_freq; done; sleep 0.01; }
# work() { time sh -c 'i=0; while [ $i -lt 200000 ]; do i=$((i+1)); done' 2>&1 | grep real; }
# to 408000; work; to 816000; work
# i=0; while [ $i -lt 2000 ]; do to 408000; to 816000; i=$((i+1)); done; echo "done: $i"
# kill $L; cat $P/scaling_max_freq
# dmesg | grep -i -e cpufreq -e 'opp' -e thermal -e 'rcu.*stall' -e 'WARNING:'
# uptime; systemctl --failed --no-legend
```

**Must see.** The first `real` time is about twice the second. `done: 2000`,
`816000`. From `dmesg` no error, stall or `WARNING:` (`Registered thermal
governor` and `No trip points found for thermal-sensor id=1`, the graphics unit,
are normal). The board did not restart, and no failed unit.

**4. Ten restarts.** U-Boot sets the CPU's clock in another way than the kernel,
so the first change after a start is one that part 3 does not have. It comes
before systemd, where no watchdog helps. On the PC, about 15 minutes:

```
$ b() { ssh -o ConnectTimeout=5 -o ServerAliveInterval=5 -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local "$@"; }
$ for n in 1 2 3 4 5 6 7 8 9 10; do b reboot; sleep 45; until b 'echo "up $(cut -d. -f1 /proc/uptime) s, $(systemctl is-system-running --wait), warnings: $(dmesg | grep -c WARNING:)"'; do sleep 5; done; done
```

**Must see.** Ten lines, each with less than 120 s, `running` and
`warnings: 0`. If no line comes for five minutes, stop with `Ctrl-C`, record
what the serial console shows, and only then switch the board off and on.

**Result:** PASS (2026-12-26, run by Claude Code over SSH from the PC; the image
built from the change that added this step, installed by update into slot B).
Sensor count 20 in 5 seconds. At rest `648000` (the same after the ten
restarts), under load `816000`. The six lines as in the table, then the real
temperature (39.3 °C) and `0`. The two times 8.25 s and 4.09 s. `done: 2000`
after 94 s, `816000`; from `dmesg` only the two normal lines; no failed unit.
Ten restarts: up 22 to 27 s, `running`, `warnings: 0` each time; the serial
console, recorded meanwhile, shows no error.
The first try of part 3, without the pause in `to()`, did not end: the CPU
stayed at 408 MHz under load with the limit at 816 MHz. A limit of 648 MHz for
one second freed it. Measured then: without the pause it stuck 16 times in 55
pairs of changes, with it 0 times in 600. Also run, at about the pace of the
sensor: 60 times a simulated 82 °C and 70 °C, 0.3 s apart, under load: 60 times
`648000` and 60 times back to `816000`.

### 3.22 The log survives a restart

This step needs an image built at or after the commit
`journal: keep the log on the SSD, 500 MB at most`, and an update that is
confirmed (`fw_printenv upgrade_available` says `0`): part 3 is a start that
would count in a trial. Over SSH.

**1. Where the log is.**

```
# grep ' /var/volatile/log/journal ' /proc/mounts
# journalctl -b --no-pager | grep 'System Journal'
# journalctl --disk-usage; ls /data/log/journal
# journalctl --no-pager | grep -c 'PRIVATE KEY'
# systemctl --failed --no-legend
```

**Must see.** The partition of `/data` (ext4) at `/var/volatile/log/journal`. A
line `System Journal (/var/log/journal/...) is ..., max 500M, ...`. One directory
with a long name. `0`. No failed unit.

**2. A normal restart.** With the serial console open: only there can you see
whether the log's directory is unmounted.

```
# logger -t devctl-test "one, before a normal restart"; reboot
```

and after it:

```
# journalctl --list-boots --no-pager
# journalctl -b -1 -t devctl-test --no-pager
# journalctl -b -1 -n 3 --no-pager
```

**Must see.** On the serial console, while the board shuts down,
`Unmounted Journal on the persistent partition.` and no `Failed unmounting` for
it. (After the start nothing tells: the pre-init repairs `/data` before the kernel
mounts it.) Then at least two starts, the line `one`, and the last lines of the
start before, from its shutdown.

**3. A sudden restart.** The last command resets the board at once, as a crash
would; the SSH session hangs (leave it with `Enter`, `~`, `.`).

```
# logger -t devctl-test "two, 70 s before the reset"; sleep 70
# logger -t devctl-test "three, at the reset"; echo b > /proc/sysrq-trigger
```

and after it:

```
# journalctl -b -1 -t devctl-test --no-pager
# systemctl is-system-running --wait; systemctl --failed --no-legend
```

**Must see.** The line `two`. The line `three` may be missing: the log is written
to the SSD once a minute. `running`, no failed unit. A line that a journal file
was `corrupted or uncleanly shut down, renaming and replacing` is normal here;
the old file can still be read. (The SSD keeps its power in this test. A real
power cut can also lose what is in the SSD's own cache.)

**4. Without `/data`, and with a mount that fails.** Neither is real: a test file
in `/run` changes the mount unit until it is deleted or the board restarts. In
one session:

```
# U=var-volatile-log-journal.mount; F=systemd-journal-flush.service; T=/run/systemd/system/$U.d/test.conf; R=$(date +%s)
# mkdir -p ${T%/*}
# n() { journalctl -q -D $1/log/journal -t devctl-test -o cat --no-pager 2>/dev/null | grep -c "$2"; }
# again() { systemctl stop $F $U; rmdir /var/volatile/log/journal 2>/dev/null; systemctl daemon-reload; systemctl start $F; logger -t devctl-test $1-$R; sleep 1; echo "$1: flush $(systemctl is-active $F), mount $(systemctl is-active $U); in /run $(n /run $1-$R), /var/volatile $(n /var/volatile $1-$R), /data $(n /data $1-$R)"; }
# printf '[Unit]\nConditionPathIsMountPoint=/no-such\n' > $T; again no-data
# printf '[Mount]\nWhat=/proc/no-such\n' > $T; again failed-mount
# rm $T; again normal
# systemctl reset-failed; systemctl --failed --no-legend; journalctl -t devctl-test --no-pager | tail -n 3
```

**Must see.**

| Line | Flush | Mount | `/run` | `/var/volatile` | `/data` |
|---|---|---|---|---|---|
| `no-data` | active | inactive | 1 | 0 | 0 |
| `failed-mount` | inactive | failed | 1 | 0 | 0 |
| `normal` | active | active | 0 | 1 | 1 |

Each `systemctl stop` warns that the unit `changed on disk`, and at `failed-mount`
systemd says that a dependency failed: that is the test.
(`normal`: `/var/volatile/log/journal` and `/data/log/journal` are the same
directory.) No failed unit at the end, and all three lines: what was in RAM has
moved to the SSD.

**5. With the next update.** After it is installed and confirmed:
`# journalctl --list-boots --no-pager` also has the starts of the other slot.

**Result:** parts 1 to 4 PASS (2026-12-27, run by Claude Code over SSH from the
PC, the serial console recorded meanwhile; the image built from the change that
added this step, installed by update into slot A and confirmed). Part 5 PASS
(2026-12-29, after the update to slot B, read there): 11 starts, 8 of slot A and 3 of B.
Part 1: the mount as described, `max 500M`, 10.1 MB in use, one directory, `0`, no
failed unit. Part 2: on the serial console
`Unmounted Journal on the persistent partition.`, then `Unmounted /data.`, no
`Failed unmounting`; after it two starts, the line `one`, and last lines from the
shutdown. Part 3: three starts, `two` is there, `three` is not; `running`, no failed
unit, slot A as before. Part 4: the three rows as in the table; no failed unit at
the end, and all three lines on the SSD.

### 3.23 The two networks

**Before.** The dongle (chip MT7601) is plugged straight into the board. The image
was built with `AP_SSID` and `AP_PSK` in the credentials file.

**Do**, after a normal start:

```
# networkctl list --no-pager
# ip -br -4 addr
# iw dev home0 link | grep -c '^Connected'
# wpa_cli -i ap0 status | grep -E '^(wpa_state|mode|freq|key_mgmt)='
# cat /proc/sys/net/ipv4/ip_forward
# systemctl is-enabled wpa_supplicant@wlan0
# systemctl is-active wpa_supplicant@home0 wpa_supplicant@ap0
# systemctl --failed --no-legend; systemctl is-system-running
# dmesg | grep -c -E 's6_validate|WARNING:'
```

**Must see**

- `networkctl`: `home0` `routable` and `configured`; `ap0` `routable` and `configured`
  (if it shows `no-carrier` until a device has joined, it is `configuring` and has no
  address until then: let a device join and look again); the built-in adapter's first
  interface, as a rule `wlan0`, `off` and `unmanaged`.
- `ip`: an address of the home network on `home0`; `192.168.77.1/24` on `ap0`.
- `1`; then, in any order, `wpa_state=COMPLETED`, `mode=AP`, `freq=2412`,
  `key_mgmt=WPA2-PSK`.
- `ip_forward` is `1`.
- `masked`; then `active` twice.
- No failed unit, `running`, and `0` lines from `dmesg`.

Do not copy network names, passphrases or hardware addresses into the result.

**Result:** PASS, image of `4e0c15a`, 2026-12-29, run by Claude Code over SSH from the
PC, after the update (installed to slot B, confirmed at the first start). `home0`
`routable` and `configured`, -53 dBm, on the home router's channel 11; `ap0` `routable`
and `configured` with `192.168.77.1/24` before any device had joined; `wlan0` `off` and
`unmanaged`. `wpa_state=COMPLETED`, `mode=AP`, `freq=2412`, `key_mgmt=WPA2-PSK`;
`ip_forward` `1`; `masked`, `active` twice; no failed unit, `running`, `0` lines. The
start took 14.7 s (kernel and user space).

### 3.24 A device on the access point

**Do.** A phone (its mobile data switched off) joins the board's network and opens a
web page it has not opened before. Then, from a PC or a terminal program on the
phone, still on the access point:

```
$ ssh -i devctl-<id>-id_ed25519 root@192.168.77.1 true && echo by address
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local true && echo by name
```

From a PC on the home network, the second command again. On the board, look at the
addresses it gave out, restart the network service, and open another web page on the
phone:

```
# networkctl status ap0 --no-pager | grep -A5 'Offered DHCP leases'
# systemctl restart systemd-networkd; sleep 10; networkctl list --no-pager
```

**Must see.** The web page opens: that takes the address, the board's DNS and NAT
together. SSH works to the address and to the name on the access point, and to the
name on the home network. The phone's address is between `192.168.77.100` and
`192.168.77.199`. After the restart of networkd both interfaces are as before and
the second page opens; the phone did not have to be joined again.

**Result:** PASS, image of `4e0c15a`, 2026-12-29. By the owner: a phone without mobile
data joined, and new web pages opened before and after the restart of networkd. By
Claude Code over SSH: the phone's address was `.113`; the restart left both interfaces
as before, and the phone's connection was the one from before it. With the PC on the
access point (`.132`): SSH by address (same host key) and by name, which leads to
`192.168.77.1` there; DNS and a web page over the board. SSH by name from the home
network.

### 3.25 The router and the dongle go away

**Before.** The phone of 3.24 is on the access point. Serial console connected: this
step cuts SSH over the home network.

**Do.**

1. Note how long the present start took:
   `# journalctl -b -o cat --no-pager | grep 'Startup finished'`.
2. Switch the home router off for a minute, then on. On the serial console, once the
   router is ready:
   `# date; until ping -c 1 -W 1 $(ip -4 route show default dev home0 | awk '{print $3; exit}') >/dev/null 2>&1; do sleep 1; done; date`
   (stop it with `Ctrl-C` after five minutes).
3. Pull the dongle out, wait ten seconds, put it back, and wait until
   `networkctl list --no-pager` shows `home0` as `routable`. Three times, once in
   another USB port if one is free.
4. `# reboot` with the dongle pulled out. After the start:
   `# journalctl -b -o cat --no-pager | grep 'Startup finished'; systemctl --failed --no-legend; systemctl is-system-running`.
   Then put the dongle in.

**Must see.**

- The phone stays on the access point the whole time in 2 and 3, and reaches the
  board at `192.168.77.1`.
- `home0` is on the network again within a minute of the router being ready, and each
  time the dongle is back, without a restart and without a command.
- The start without the dongle is not longer than the one noted by more than a few
  seconds (90 seconds more is the fault this step looks for), no failed unit, and the
  access point is there. The dongle put in later joins by itself.

**Result:** PASS, image of `4e0c15a`, 2026-12-29; router and dongle by the owner, the
rest by Claude Code from the journal and on the serial console. The phone stayed
connected through the router's outage and three pulls of the dongle: one connection of
more than an hour.

- Router switched off and on: `home0` was back 2 min 16 s after it was lost, the
  router's own start included, and half a minute before the PC.
- Dongle pulled out three times (10, 32 and 77 s): an address 3 s after it was put
  back each time. Always the same USB port, there is no other free one.
- Start without the dongle: 14.5 s, the one before 14.7 s; no failed unit, `running`,
  `wpa_supplicant@home0` inactive, `ap0` up with its address. Put in later, the dongle
  had `home0` connected 5 s afterwards. The phone had not joined again 50 s after this
  start; the owner then connected it by hand.
- The router came back on channel 1, the access point's own (it was on 11 before): its
  channel is on "automatic".

### 3.26 One hour of load on both adapters

**Before.** At least two devices are on the access point, their screens may be off.
Each has opened a web page since it joined, so that the board knows its address. The
serial console is connected and **recorded**: a restart by itself is what this step
looks for, and only the console shows a crash. For example, in a terminal of its own:
`$ picocom -b 115200 --logfile wifi-load-console.txt /dev/ttyUSB0`.

**Do, on the PC** (on the home network, in the repository; `<PC>` is its address):

```sh
$ mkdir -p build/wifi-load && head -c 20M /dev/urandom > build/wifi-load/file
$ python3 -m http.server 18080 --directory build/wifi-load
```

That serves one file of random bytes to the home network; stop it with `Ctrl-C`
afterwards. In another terminal:

```sh
$ scp -O -i devctl-<id>-id_ed25519 docs/superpowers/runbooks/wifi-load-test.sh root@devices-controller-<id>.local:/run/
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local
```

**Do, on the board:**

```
# systemd-run --collect --unit=wifi-load-test sh /run/wifi-load-test.sh 20 http://<PC>:18080/file
# journalctl -fu wifi-load-test
```

The test runs as a service, so it goes on when the SSH session ends. `--collect` lets
it be started again after a `FAIL`, and leaves no failed unit behind. What it does and
when it fails is at the top of the script. Stop it early with
`# systemctl stop wifi-load-test`.

If the first `heavy` line says `loaded 1 of 2 devices`, one device answers no ping:
the test will fail, so stop it and look at that device.

**Must see.** 20 rounds, each `heavy` line with every device loaded (`loaded 2 of 2
devices`), and the last line `PASS`. On the serial console no `U-Boot SPL` line after
the start of the test: the board did not restart. If it did, keep the recording.

**Result:** PASS, image of `4e0c15a`, 2026-12-29, run by Claude Code over SSH with two
phones of the owner on the access point and the serial console recorded: 20 rounds in
65 minutes, every `heavy` line `loaded 2 of 2 devices`, last line `PASS`; no
`U-Boot SPL` on the console, the same boot id before and after, no failed unit, and
`home0` connected all the time.

- The router answered 2600 of 2600 pings, and all 60 downloads brought data: 3.8 to
  10.1 Mbit/s each under load, two at a time (the router on channel 11, 20 MHz).
- Both phones were back 2 to 6 s after they were thrown off in 17 of the 20 rounds, and
  after 10, 21 and 24 s in the other three.
- 39 to 46 °C. Free memory 414800 kB after round 1 and 408200 kB at the end, between
  406456 and 416348 kB on the way.
- The kernel's only message in that time: `hrtimer: interrupt took 630646 ns`, once,
  in round 1.

### 3.27 The kernel's messages survive a crash

This step needs an image built at or after the commit
`systemd: put the kernel's kept messages into the log`, and an update that is
confirmed (`fw_printenv upgrade_available` says `0`): parts 3 and 4 are starts that
would count in a trial. Over SSH, with the serial console connected. Parts 3 and 4
hang the SSH session (leave it with `Enter`, `~`, `.`).

After every restart, these commands show what this start found. The second prints all
kept records one after the other, `console-ramoops-0` first; each ends with a line that
starts with `ECC:`.

```
# journalctl -b -t systemd-pstore --no-pager
# journalctl -b -t systemd-pstore -o cat --output-fields=FILE --no-pager > /run/kept.txt; wc -l /run/kept.txt
# grep -n -e devctl-test -e 'Kernel panic' -e 'Restarting system' -e '^ECC:' /run/kept.txt
# systemctl is-system-running --wait; systemctl --failed --no-legend; ls /sys/fs/pstore
```

**Must see, each time.** `running`, no failed unit, and nothing in `/sys/fs/pstore`: what
was copied is deleted there. `ECC: No errors detected`; if it says
`ECC: N Corrected bytes, M unrecoverable blocks`, write the numbers into the result.

**1. The memory.**

```
# dmesg | grep ramoops
# grep 50000000 /proc/iomem
# systemctl is-enabled systemd-pstore; systemctl --failed --no-legend
```

**Must see.** `ramoops: using 0x80000@0x50000000, ecc: 16`. A line
`50000000-5007ffff : reserved`. `enabled`, no failed unit. Lines like
`ramoops: error in header, 5` and `ramoops: uncorrectable error in header` are normal
after the power was off or the older slot ran: there was nothing to read.

**2. A normal restart.** `# reboot`, then the commands above.

**Must see.** `PStore console-ramoops-0.` and no `dmesg-ramoops`. The last message before
the `ECC:` line is `reboot: Restarting system`, which `journalctl -k -b -1` does not have.

**3. A crash the kernel notices.** As in 4.13, with a line of our own before it:

```
# sync; echo devctl-test-3 > /dev/kmsg; echo c > /proc/sysrq-trigger
```

**Must see.** A restart after about 10 seconds. Then both `PStore console-ramoops-0.` and
`PStore dmesg-ramoops-0.`; the `grep` shows `devctl-test-3`,
`Kernel panic - not syncing: sysrq triggered crash` and the `ECC:` line twice, in this
order.

**4. A stop the kernel does not notice.** As in 3.16:

```
# sync; echo devctl-test-4 > /dev/kmsg; kill -SEGV 1
```

**Must see.** A restart by the watchdog within about 30 seconds. Then only
`PStore console-ramoops-0.`, with `devctl-test-4` a few lines before the `ECC:` line.

**5. Without power.** `# poweroff`, unplug the board for a minute, plug it in again.

**Must see.** A normal start. `-- No entries --` for the first command.

**Result:** PASS, image of `6630b85` in slot A, 2026-12-29, run by Claude Code over SSH
with the serial console recorded; the owner cut the power in part 5. After every start
`running`, no failed unit, `/sys/fs/pstore` empty; `ECC: No errors detected` for every
record. The board was at about 44 °C before the update; a hot board was not tested.

- Part 1, the first start after the update from slot B: `using 0x80000@0x50000000, ecc:
  16`, `50000000-5007ffff : reserved`, `enabled`, `-- No entries --`. Three lines
  `error in header` and one `uncorrectable error in header` before it.
- Part 2: `PStore console-ramoops-0.` only, 438 lines from the kernel's first one to
  `reboot: Restarting system`. The log of that start does not have this last line.
- Part 3: restart 11.3 s after the panic line. Both records, each with `devctl-test-3`,
  the panic line and the call trace. The first begins 8 s into its start, at the copying.
  The log of that start has the panic line too, but nothing after it.
- Part 4: restart 16.8 s after `devctl-test-4`. `PStore console-ramoops-0.` only, ending
  with `devctl-test-4` and `watchdog: watchdog0: watchdog did not stop!`.
- Part 5: `-- No entries --`; five lines `uncorrectable error in header`. 9.5 minutes
  from `reboot: Power down` to `U-Boot SPL`; how much of that the board was unplugged
  was not measured.

---

## Gate 3 summary

| Step | Result |
|---|---|
| 3.1 First boot: no failed unit; name `devices-controller-<id>` (`<id>`) | PASS |
| 3.2 Ethernet: speed, DHCP address | |
| 3.3 Wi-Fi: associated, DHCP address; `wlan1` down | PASS, signal -52 dBm |
| 3.4 `wlan0` address the same across three reboots (source) | PASS: four equal readings; from the device tree |
| 3.5 Default route prefers Ethernet, and Wi-Fi takes over without it | |
| 3.6 Clock synchronised | PASS, over Wi-Fi |
| 3.7 `.local` name resolves; one mDNS responder; SSH service advertised | PASS, over Wi-Fi |
| 3.8 Serial login does not claim; `/root` is `700` | PASS |
| 3.9 First SSH login: key shown once, confirming line seen | Claimed (key file and `-s` seen in 3.11); the claim's output not recorded |
| 3.10 Password login refused | PASS, seen after the second claim (3.17) |
| 3.11 Key works | The three checks on the board as expected; the login not recorded |
| 3.12 Reboot: key accepted, no host-key warning | `/root` is `700` after the reboot; the login not recorded |
| 3.13 Name unchanged after the reboot | PASS |
| 3.14 zram swap: size, lz4 | PASS: 237276 of 485944, `lz4` |
| 3.15 Watchdog armed (16 s) | PASS by the kernel's and systemd's lines; no `timeout` and `state` files in this kernel |
| 3.16 (optional) Watchdog fires: restart after (seconds) | |
| 3.17 Lost-key recovery: claims again with a new key | Old key refused, new key works, password refused; the serial console's output not recorded |
| 3.18 Degraded boot: SSH refused, serial works, no failed unit | PASS; recovered by provisioning the SSD again |
| 3.19 One log daemon; quiet Wi-Fi driver (level `0`) | PASS, image of `5a68abd`: level 0, 581 lines, 0 `RTW` (journal, `dmesg`, serial console), no second copies, neither daemon. Before it, PASS against the level-`2` Must-see, image of `3ec1bbb`: 687 lines, 84 `RTW`, no second copies, level 2, neither daemon (`70b4523`: 2445, 1492, copies, level 4, both) |
| 3.20 Administration tools: tmux, nano, curl, rsync; no vi | PASS, image of `99ffe2c`: over SSH, from the PC (rsync) and on the serial console (`vt220`, nano) |
| 3.21 CPU speeds at rest and under load; slows down at a simulated 82 °C and recovers; 4000 changes of speed; ten restarts | PASS, with a simulated temperature |
| 3.22 The log is on the SSD and survives a normal and a sudden restart; without `/data`, or with a failed mount (both simulated), it stays in RAM | PASS |
| 3.23 The two networks: `home0` on the home network, `ap0` on channel 1 | PASS, image of `4e0c15a`; run by Claude Code over SSH |
| 3.24 A device on the access point: address, internet, SSH from both networks | PASS, image of `4e0c15a`; by the owner and by Claude Code over SSH |
| 3.25 Router and dongle go away and come back; a start without the dongle | PASS, image of `4e0c15a`; one USB port only; the router came back on channel 1 |
| 3.26 One hour of load with two devices: `PASS`, no restart | PASS, image of `4e0c15a`: 20 rounds, 2600 of 2600 pings, no restart; run by Claude Code over SSH, serial console recorded on the PC |
| 3.27 The kernel's messages from before a restart, a crash and a freeze are in the log; none after a power cut | PASS, image of `6630b85`; run by Claude Code over SSH, power cut by the owner |

---

## Stage 4: updates

"Before you start" and 4.1 to 4.3 were done on 2026-12-19, with the build of
`3ec1bbb`. On 2026-12-21 4.14 was run next, before 4.4, with the build of
`912550a`, and the update files of "Before you start" were made again from
that build (step 5); 4.4 to 4.11 followed, then 4.13 before 4.12 (4.12
ends the claim and SSH). Stage 4 has been run in full.
It checks the update path:
`devctl-update` writes a signed update file into the slot that is not
running and sets the U-Boot environment so that the next start tries that
slot ("the trial"); `devctl-confirm-boot.service` ends the trial once the
system is up; U-Boot returns to the old slot when the new one cannot be
loaded, or when three starts in a row were not confirmed. Steps 4.1 to 4.7
leave the board working; 4.8 to 4.12 break a slot, the environment or `data`
on purpose and show the way back; 4.13 crashes the kernel and stops systemd;
4.14 installs a newer build twice. Do them in order: each step says which
slot runs before and after it.

**How the trial works** (for reading the outputs below). The U-Boot
environment holds `devctl_slot` (the slot to start, `A` or `B`),
`upgrade_available` (`1` while a trial runs) and `bootcount`. A successful
`devctl-update` writes `devctl_slot=<new>`, `upgrade_available=1`,
`bootcount=0` in one write. While `upgrade_available` is `1`, U-Boot adds one
to `bootcount` and saves the environment at every start, before its
countdown. Every save of the environment prints these three lines
(`Valid environment:` gives the copy just written, `1` or `2`: the two copies
take turns):

```
Saving Environment to SPIFlash... Erasing SPI flash...Writing to SPI flash...done
Valid environment: 2
OK
```

Below, "a save" means these three lines. (Source: U-Boot 2026.01, the
revision this firmware builds: `env/env.c` prints the first part and `OK`,
`env/sf.c` the rest, for an environment with two copies in SPI flash.)

When the system is up (after `multi-user.target`), on the new slot, with
`/data` mounted, `devctl-confirm-boot.service` writes `upgrade_available=0`,
`bootcount=0`. If that never happens, the fourth start shows, in this order:
a save (`bootcount` becomes 4), the line
`Warning: Bootlimit (3) exceeded. Using altbootcmd.`, the countdown, a second
save (the return: `devctl_slot` is set to the other slot,
`upgrade_available=0`, `bootcount=0`) and the other slot starting
(`common/autoboot.c`: the count is saved before the bootlimit check, which
comes before the countdown). A start of the new slot without `/data` (a
degraded boot) is not confirmed either: there `devctl-confirm-boot.service`
writes nothing, prints a line saying so on the console, and restarts the
board by itself, so the starts are counted without anyone there (4.12). If
the new slot cannot even be loaded, U-Boot
goes back at once, in the same start: a save before the countdown, the load
error after it, a second save (the return) and the other slot starting. With
`upgrade_available=0` U-Boot saves nothing at start.

**Before you start**

1. **Build.** A build made at or after the commit
   `fix: the kernel has the DMA driver the SPI flash controller waits for`
   (`dd98b85`; in an older image Linux has no `/dev/mtd0`, see 2.8, and
   nothing in this stage can work), with the Wi-Fi credentials file of
   stage 3 in place: `make build`. The author's build of commit `70b4523`
   (made without a credentials file, which changes the image but not
   U-Boot) made these; yours may differ in name and checksum, except U-Boot:

   | File in `build/tmp/deploy/images/orange-pi-zero-plus/` | Size (bytes) | sha256 |
   |---|---|---|
   | `u-boot-sunxi-with-spl.bin` | 853893 | `60548152c6d79a129bccb8a643c5c39feba4e73efa40e062ea971fcc315d9e24` |
   | `devices-controller-image-orange-pi-zero-plus.squashfs` | 46301184 | `c2f1f6c35e42d6d3e280609bbf8ad341cf329703d6f99176de3c88e56a7bd483` |
   | `devices-controller-update-orange-pi-zero-plus.swu` | 46304768 | `436e00af91fe5616dcc846cabb61728712f7d8d7bb44eb0f0e306c239b717ea5` |

2. **U-Boot.** Stage 4 needs no change to it: the sha256 of
   `u-boot-sunxi-with-spl.bin` is the one above, the same as for stage 3. If
   yours is the same, the SPI flash already holds it: do not write it again.
   If it differs, write it as in 1.1 and run 2.1 first.
3. **Copy the files out of the build, before any special build below** (those
   builds replace the files the deploy names point to). In the repository on
   the PC:

   ```sh
   $ mkdir -p build/gate4
   $ cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-image-orange-pi-zero-plus.squashfs build/gate4/
   $ cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-update-orange-pi-zero-plus.swu build/gate4/update.swu
   $ sha256sum build/gate4/*
   ```

   `build/` is ignored by git; everything for this stage goes into
   `build/gate4`. Write down the sha256 of `update.swu`.

   Update file sha256: ______________ (2026-12-19: not written here, because
   that build holds the owner's Wi-Fi credentials. The four values the PC
   printed in 5 and the board's `sha256sum` in 6 matched; `df -h /data`
   showed `176.8M` used.)

4. **Install the new image** the stage 2 way, as in "Before you start" of
   stage 3 (provision the SSD with `build/gate4/devices-controller-image-orange-pi-zero-plus.squashfs`,
   2.2 or 2.3). This erases `/data`: the board is unclaimed. Boot it, check
   the name as in 3.1 and claim it as in 3.9, keeping the key file
   `devctl-<id>-id_ed25519`. The board now runs slot A, and both slots hold
   this image, which is also the image inside `update.swu` (the same bytes:
   both come from one build).
5. **Three special update files.** All three are made on the PC and are
   for this stage only.

   **a. One byte changed.** A copy of `update.swu` with one byte of the
   root file system image (20,000,000 bytes into the file, inside the image)
   changed. The signature still matches the description; the image's
   checksum no longer does.

   ```sh
   $ cd build/gate4
   $ cp update.swu one-byte.swu
   $ b=$(od -An -tu1 -j 20000000 -N1 one-byte.swu | tr -d ' ')
   $ printf "$(printf '\\%03o' $(( (b + 1) % 256 )))" | dd of=one-byte.swu bs=1 seek=20000000 conv=notrunc status=none
   $ cmp -l update.swu one-byte.swu
   $ cd ../..
   ```

   **Must see.** `cmp -l` prints exactly one line: `20000001` and two octal
   byte values that differ by one (or `377` and `0`).

   **b. Signed with another key.** A second development key pair and a
   build that signs with it. The private key stays in `build/gate4`; never
   copy it anywhere else or into any document.

   ```sh
   $ DEVCTL_KEYS_DIR=build/gate4/other-keys ./scripts/gen-dev-keys.sh
   $ echo 'DEVCTL_KEYS_DIR = "${TOPDIR}/gate4/other-keys"' > build/gate4/other-key.conf
   $ DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c 'bitbake -R "$BUILDDIR/gate4/other-key.conf" devices-controller-update'
   $ cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-update-orange-pi-zero-plus.swu build/gate4/other-key.swu
   ```

   `gen-dev-keys.sh` ends with `keys: created build/gate4/other-keys/...`
   and a warning about development keys. The build ends without an error.

   **c. An image whose init is broken.** A build whose `/sbin/init` (the
   pre-init) exits at once; everything else in its image is as in the
   normal one. When init exits, the kernel is expected to stop with a panic
   and restart the board 10 seconds later (4.9 checks it). The line `# devctl-preinit` is needed by the
   image checks; there must be no `{` or `}` in the file.

   ```sh
   $ printf '#!/bin/sh\n# devctl-preinit\n# Gate 4 test image only: this init stops at once.\necho "GATE4: broken init, exiting"\nexit 1\n' > build/gate4/broken-preinit.sh.in
   $ echo 'OVERLAYFS_ETC_INIT_TEMPLATE:pn-devices-controller-image = "${TOPDIR}/gate4/broken-preinit.sh.in"' > build/gate4/broken-init.conf
   $ DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c 'bitbake -R "$BUILDDIR/gate4/broken-init.conf" devices-controller-update'
   $ cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-update-orange-pi-zero-plus.swu build/gate4/broken-init.swu
   ```

   Then `make build` once more, so that the names in the deploy directory
   lead to a normal build again (its files may get new names and
   checksums). For the steps below use only the copies in `build/gate4`.

   ```sh
   $ sha256sum build/gate4/*.swu
   ```

   Four different values: `update.swu` (as noted in 3), `one-byte.swu`,
   `other-key.swu`, `broken-init.swu`.

   (2026-12-21, after 4.14: made again on the PC from the build of
   `912550a`, for 4.4 to 4.13; the files of 2026-12-19 are kept in
   `build/gate4/old-3ec1bbb`. `update.swu` is the same file as 4.14's
   `private-tmp.swu`; `cmp -l` printed `20000001 164 165`; the signature
   of `other-key.swu` verifies only with the other key, that of the other
   three only with the development key; the image in `broken-init.swu` has
   the broken init. Copied to the board as in 6, with `private-tmp.swu`:
   the board's `sha256sum` of the five files matched the PC's. Checksums
   not written here: that build holds the owner's Wi-Fi credentials.)

6. **Copy the update files to the board.** The board has no SFTP server
   (Dropbear only), and OpenSSH's `scp` uses SFTP unless told otherwise:
   use `scp -O` (the old SCP protocol). From the repository on the PC:

   ```sh
   $ scp -O -i devctl-<id>-id_ed25519 build/gate4/*.swu root@devices-controller-<id>.local:/data/
   ```

   If your `scp` does not know `-O` (OpenSSH older than 8.7), leave it out.
   If `scp` fails anyway, copy each file with `ssh`:
   `ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local 'cat > /data/update.swu' < build/gate4/update.swu`
   (and the same for the other three names). On the board:

   ```
   # sha256sum /data/*.swu
   # df -h /data
   ```

   **Must see.** The four values are the ones the PC printed. (Copying to
   `/data` keeps the files across reboots; the four files take about
   180 MB.)

**Where to type.** The steps run on the serial console (log in as in
"Logging in" of stage 2, part 2), except 4.3 and the updates of 4.4, which
run over SSH. The console shows U-Boot's lines at every start, and several
steps need U-Boot's prompt or run while SSH is off. `devctl-update` works
over SSH as well: 4.4 does its updates that way and shows what a dropped
session leaves (SWUpdate switches the environment only at the very end of
its run, in one write). Commands that start with `#` are typed on the board, `=>` at the
U-Boot prompt, `$` on the PC. `devctl-update` prints SWUpdate's own log lines
(`[INFO ]`, `[TRACE]`, `[ERROR]` ...) before its own last line.

**Slot names on the board.** Several steps look at or write a partition.
Never type a device name such as `/dev/sda1` from memory: the steps ask
`devctl-slot` (in `/usr/libexec/devctl`) which slot runs and where each
partition is, and every command that overwrites a partition runs only after
checks on the same line have passed. If such a line prints nothing, a check
failed: stop and look at the values the step printed before it.

**Every `devctl-update` refusal** prints one line that starts with
`devctl-update:`, writes nothing, and exits with status 2 (`echo $?` right
after it prints `2`).

**Slots through this stage.** The slot that runs at the start and at the
end of each step, what each slot holds at its end, and the environment
(`devctl_slot`, `upgrade_available`, `bootcount`) at its end. "The image" is
the image of `update.swu`, the one provisioned in "Before you start".

| Step | Runs at the start | Runs at the end | Slot A at the end | Slot B at the end | Environment at the end |
|---|---|---|---|---|---|
| (start) | | A | the image | the image | A, 0, 0 |
| 4.1 | A | A | the image | the image | A, 0, 0 |
| 4.2 | A | B | the image | the image, installed by 4.2 | B, 0, 0 |
| 4.3 | B | B | the image | the image | B, 0, 0 |
| 4.4 | B | A | the image, installed by 4.4 | the image, or partly written by the dropped session of 4.4 | A, 0, 0 |
| 4.5 | A | B | the image | the image, installed by 4.5 | B, 0, 0 |
| 4.6 | B | B | damaged: written by `one-byte.swu` | the image | B, 0, 0 |
| 4.7 | B | B | damaged, as after 4.6 | the image | B, 0, 0 |
| 4.8 | B | B | the image with its first MiB zeroed | the image | B, 0, 0 |
| 4.9 | B | B | the broken-init image | the image | B, 0, 0 |
| 4.10 | B | A | the image, installed after the power cut | the image | A, 0, 0 |
| 4.11 | A | B | the image | the image, installed by 4.11 | B, 0, 0 (saved again in full) |
| 4.12 | B | B | the image, installed by 4.12; its trial ran out | the image | B, 0, 0; `data` new and empty |
| 4.13 | B | B | the image | the image | B, 0, 0 |
| 4.14 | B | B | the new build, installed by the first update | the new build, installed by the second update | B, 0, 0 |

4.14 was run between 4.3 and 4.4 (2026-12-21). From 4.4 on, "the image" is
the build of `912550a`, which 4.14 put into both slots, and the update files
are the ones made again from it ("Before you start", step 5).

### 4.1 A normal boot writes nothing to the SPI flash

**Before and after:** slot A runs, no trial; both slots hold the image.

**Do.**

```
# fw_printenv devctl_slot upgrade_available bootcount
# md5sum /dev/mtd0
# reboot
```

Log in again (do not press a key at the countdown), run `md5sum /dev/mtd0`,
`reboot`, log in, and run it a third time. Then:

```
# journalctl -b -u devctl-confirm-boot.service --no-pager
```

**Must see.** `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. No save
at any of the starts. The three `md5sum` lines are identical (the whole
2 MiB flash: U-Boot and both environment copies). The journal shows
`confirm-boot: no update on trial (upgrade_available=0): nothing to do` and
`Finished devctl-confirm-boot.service`.

**Result:** PASS (2026-12-19, image of `3ec1bbb`). md5
`8aa09a2b5abfafbad65e126d41d6be2f` (three times the same: yes).
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. The journal has
`confirm-boot: no update on trial (upgrade_available=0): nothing to do` and
`Finished Confirm the trial boot of a newly installed slot.` U-Boot's lines
of the starts were not recorded; the unchanged md5 of the whole flash shows
that none of them saved the environment.

### 4.2 Install into slot B, and its trial

**Before:** slot A runs, no trial. **After:** slot B runs, confirmed; slot B
holds the image this step installed, slot A the image as before.

**Do.** Leave a mark in `/etc` and `/root` (4.3 looks for it), then update:

```
# date > /etc/gate4-mark; cp /etc/gate4-mark /root/gate4-mark; sync
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** SWUpdate's lines end with `SWUpdate was successful !`; the last
two lines are

```
Installed to slot B. Reboot to try it.
exit status 0
```

and `fw_printenv` prints `devctl_slot=B`, `upgrade_available=1`,
`bootcount=0`.

**Do.** `# reboot`, and this time **press a key at the countdown**. At the
U-Boot prompt:

```
=> printenv devctl_slot upgrade_available bootcount
=> boot
```

**Must see.** Before the countdown, a save (U-Boot counting the start).
`printenv` shows `devctl_slot=B`, `upgrade_available=1`, `bootcount=1`.
After `boot`, the board starts Linux. Log in:

```
# cat /proc/cmdline
# journalctl -b -u devctl-confirm-boot.service --no-pager
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** `/proc/cmdline` holds `devctl.slot=B`. The journal shows
`confirm-boot: slot B confirmed: upgrade_available=0, bootcount=0`.
`fw_printenv` prints `devctl_slot=B`, `upgrade_available=0`, `bootcount=0`.
Reboot once more without pressing a key: no save before the countdown, and
the board starts slot B again (`devctl.slot=B`).

**Result:** PASS on everything recorded (2026-12-19, image of `3ec1bbb`);
U-Boot's lines (the save at the start of the trial, none at the start after
it) were not recorded. `devctl-update`: `SWUpdate was successful !`,
`Installed to slot B. Reboot to try it.`, `exit status 0`; `fw_printenv`:
`B`, `1`, `0`. At the U-Boot prompt: `B`, `1`, `1`. In Linux:
`devctl.slot=B`; `confirm-boot: slot B confirmed: upgrade_available=0,
bootcount=0`; `fw_printenv`: `B`, `0`, `0`. After the next start, without a
key: `devctl.slot=B`. SWUpdate also printed
`[WARN ] ... [check_tmpdir] : Temporary directory /tmp/ is not private to SWUpdate: other users can tamper with the extracted files. Set TMPDIR to a directory writable only by SWUpdate, for example /run/swupdate.`

### 4.3 The update kept the claim, the name, Wi-Fi and /etc

**Before and after:** slot B runs, no trial.

**Do.** From the PC:

```sh
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local
```

then on the board (in that SSH session):

```
# cat /proc/sys/kernel/hostname /etc/hostname
# cat /etc/gate4-mark /root/gate4-mark
# iw dev wlan0 link
# ip addr show wlan0
```

**Must see.** The login needs no password, shows no claim message and **no**
host-key warning: the claimed key and the SSH host key were on `/data` and
survived. Both names are the `devices-controller-<id>` of before. Both mark
files print the date written in 4.2. `iw` shows `Connected to` your network,
and `wlan0` has an address.

**Result:** PASS on the board's side (2026-12-19, slot B, image of
`3ec1bbb`); the login itself was not recorded. Both names are the
`devices-controller-<id>` of before; both mark files print the date written
in 4.2; `iw` shows `Connected to` (signal -43 dBm), and `wlan0` has an IPv4
and global IPv6 addresses.

### 4.4 Update over SSH: back to slot A, and a dropped session

**Before:** slot B runs, no trial. **After:** slot A runs, confirmed; slot A
holds the image this step installed; slot B holds the image, or an image
partly written by part 2.

**Do, part 1: a good update over SSH.** In the SSH session of 4.3, or in a
new one from the PC:

```sh
$ ssh -i devctl-<id>-id_ed25519 root@devices-controller-<id>.local
```

type:

```
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# reboot
```

**Must see.** SWUpdate's lines, then `Installed to slot A. Reboot to try
it.`, `exit status 0`, and `devctl_slot=A`, `upgrade_available=1`,
`bootcount=0`. `reboot` ends the session: `ssh` prints a line such as
`Connection to devices-controller-<id>.local closed by remote host.` and the
PC's prompt comes back. (If the terminal stops responding instead, the
board's network went down first: press Enter, then `~` and `.`, which ends
`ssh`.) On the serial console the board restarts; do not press a key. When
the login prompt shows on the console, connect again with the same `ssh`
command and run:

```
# cat /proc/cmdline
# journalctl -b -u devctl-confirm-boot.service --no-pager
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** `devctl.slot=A`,
`confirm-boot: slot A confirmed: upgrade_available=0, bootcount=0`, and
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`.

**Do, part 2: a session that drops while SWUpdate writes.** In that SSH
session (slot A runs, no trial):

```
# devctl-update /data/update.swu
```

As soon as the `[TRACE]` line with `Installing STREAM` appears, end the
session from the PC: press Enter, then `~` and `.` (OpenSSH's escape: the
connection is closed at once). `devctl-update`'s own last line goes to the
closed session and is lost. On the serial console:

```
# pidof swupdate; echo "pidof exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# ls -d /run/devctl-update
```

**Must see** one of these, depending on how far SWUpdate got (nothing else
can follow from the code: SWUpdate switches the environment only at the
end, in one write, and `devctl-update` holds its lock until its swupdate has
ended):

- `pidof` prints a process number (`pidof exit status 0`): SWUpdate is still
  running. Run the three commands again every 30 seconds until `pidof`
  prints nothing. (A `devctl-update` started meanwhile refuses with
  `devctl-update: another process holds the lock /run/devctl-update.lock (a devctl-update holds it until it ends, and so does a swupdate it started): try again when it has finished`.)
- `pidof exit status 1`, `devctl_slot=A`, `upgrade_available=0`,
  `bootcount=0`, and `ls` says `/run/devctl-update` does not exist:
  SWUpdate was stopped before the switch. The environment still names the
  running slot; slot B may hold a partly written image and nothing starts
  it (as after the power cut of 4.10). Go on with 4.5, which writes slot B
  again.
- `pidof exit status 1`, `devctl_slot=B`, `upgrade_available=1`,
  `bootcount=0`, and no `/run/devctl-update`: SWUpdate had finished; slot B
  is on trial from the next start (as after the install of 4.2). `reboot`,
  check that slot B is confirmed as in 4.2, then do part 1 of this step
  again (back to slot A, confirmed) and go on with 4.5.

Anything else (for example `devctl_slot=B` with `upgrade_available=0`, or
`/run/devctl-update` still there once `pidof` prints nothing) is a fault:
copy the outputs.

**Result:** part 1 PASS (2026-12-21, build of `912550a`, from slot B over
SSH): SWUpdate's lines with `Verified OK` and `Installing STREAM`, no
`[check_tmpdir]` line (see 4.14), `Installed to slot A. Reboot to try it.`,
`exit status 0`, `devctl_slot=A`, `upgrade_available=1`, `bootcount=0`;
after the reboot `devctl.slot=A`,
`confirm-boot: slot A confirmed: upgrade_available=0, bootcount=0`, and `A`,
`0`, `0`. The line `ssh` printed at the reboot not recorded. part 2: case
2, SWUpdate stopped before the switch (reported on 2026-12-23, build of
`912550a`, from slot A): on the serial console `pidof exit status 1`,
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`,
`ls: /run/devctl-update: No such file or directory`. The SSH window's last
lines not recorded, so where the session was cut is not recorded.

### 4.5 Two updates without a reboot: the second refuses

**Before:** slot A runs, no trial (slot B holds the image, or a partly
written one after 4.4). **After:** slot B runs, confirmed; slot B holds the
image this step installed.

**Do.**

```
# devctl-update /data/update.swu; echo "exit status $?"
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** The first ends with `Installed to slot B. Reboot to try it.`
and `exit status 0`. The second prints no SWUpdate lines, only

```
devctl-update: the U-Boot environment names slot B on trial from the next boot (upgrade_available=1, devctl_slot=B): reboot to try it before installing again
exit status 2
```

and `fw_printenv` still prints `devctl_slot=B`, `upgrade_available=1`,
`bootcount=0`.

**Do.** `# reboot`, no key. Log in and check as in 4.2: `devctl.slot=B`,
`slot B confirmed`, `upgrade_available=0`.

**Result:** PASS (2026-12-23, build of `912550a`, from slot A; run by Claude
Code over SSH from the PC, the serial console not read; `sha256sum` of
`/data/update.swu` matched the PC's first): the first update `Verified OK`,
`Installing STREAM`, `Installed to slot B. Reboot to try it.`,
`exit status 0`; the second no SWUpdate lines, only
`devctl-update: the U-Boot environment names slot B on trial from the next boot (upgrade_available=1, devctl_slot=B): reboot to try it before installing again`
and `exit status 2`; `fw_printenv` `B`, `1`, `0`. After `reboot` (a new boot
id): `devctl.slot=B`,
`confirm-boot: slot B confirmed: upgrade_available=0, bootcount=0`, and `B`,
`0`, `0`.

### 4.6 A changed file and a foreign key are refused

**Before and after:** slot B runs, no trial; the environment does not change
(`B`, `0`, `0`). Slot A holds the image at the start; the file signed with
the other key leaves it as it is; the file with one byte changed overwrites
it, so that at the end slot A holds a damaged image. It stays damaged
through 4.7; 4.8 installs the image into it again.

**Do.** Note the start of slot A's partition (the image is 46 MB; the first
48 MiB cover it):

```
# a=$(/usr/libexec/devctl/devctl-slot partition rootfs_a); echo "$a"
# dd if="$a" bs=1M count=48 2>/dev/null | md5sum
```

Then the file signed with the other key:

```
# devctl-update /data/other-key.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# dd if="$a" bs=1M count=48 2>/dev/null | md5sum
```

**Must see.** SWUpdate refuses the signature: an `[ERROR]` line with
`EVP_DigestVerifyFinal failed`, a `[TRACE]` line `Error Verifying Data`,
more `[ERROR]` lines (among them `Compatible SW not found` and
`Error happened. Not installing ...`) and last `SWUpdate *failed* !` (the
lines the image's SWUpdate printed for this file in check mode on the PC).
The last lines are

```
devctl-update: swupdate failed (exit 1); the U-Boot environment still boots slot B (devctl_slot=B, upgrade_available=0); slot A may hold a partial image
exit status 1
```

(Here nothing was written: the signature is checked before the image.)
`fw_printenv`: `devctl_slot=B`, `upgrade_available=0`, `bootcount=0`. The
second `md5sum` equals the first: slot A was not touched.

**Do.** Then the file with one byte changed:

```
# devctl-update /data/one-byte.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# dd if="$a" bs=1M count=48 2>/dev/null | md5sum
```

**Must see.** SWUpdate writes the whole image while it reads it, and
compares the checksum at the end: an `[ERROR]` line
`HASH mismatch : <expected> <--> <actual>`, where `<expected>` is the
sha256 of `devices-controller-image-orange-pi-zero-plus.squashfs` printed in
step 3 of "Before you start" (other `[ERROR]` lines follow), then
`SWUpdate *failed* !`, and
the same two last lines as above (`swupdate failed (exit 1)`, `still boots
slot B`, `exit status 1`). `fw_printenv` is unchanged: `devctl_slot=B`,
`upgrade_available=0`, `bootcount=0`. The `md5sum` now differs: slot A holds
the damaged image, and nothing points at it.

**Do.** `# reboot`, no key.

**Must see.** No save before the countdown; the board starts slot B
(`devctl.slot=B` in `/proc/cmdline`).

**Result:** other key PASS (2026-12-23, build of `912550a`, from slot B; run
by Claude Code over SSH from the PC, the serial console not read; the
`sha256sum` of both files matched the PC's first): `Error Verifying Data`,
`EVP_DigestVerifyFinal failed, error 0x200008a 0`, `Compatible SW not found`,
`Error happened. Not installing ...`, one line more not listed above,
`swupdate_image_write failed: Broken pipe` (the side that sends the file,
after the installer had stopped reading it), `SWUpdate *failed* !`, then
`devctl-update: swupdate failed (exit 1); the U-Boot environment still boots slot B (devctl_slot=B, upgrade_available=0); slot A may hold a partial image`,
`exit status 1`; `B`, `0`, `0`; the two `md5sum` equal. one byte PASS:
`Verified OK`, `Installing STREAM`, `HASH mismatch` with `<expected>` equal
to the sha256 of the image (the PC's), `Installer for raw not successful !`,
`Error streaming devices-controller-image-orange-pi-zero-plus.squashfs`,
`Error happened. Not installing ...`, `SWUpdate *failed* !`, the same two
last lines, `exit status 1`; `B`, `0`, `0`; the `md5sum` now differs from
the first. After `reboot` (a new boot id): `devctl.slot=B`, `B`, `0`, `0`;
no save before the countdown: not read (U-Boot's output is on the serial
console only).

### 4.7 SWUpdate is not a service, and the only open port is SSH

**Before and after:** slot B runs, no trial; slot A still holds the damaged
image of 4.6.

**Do.**

```
# systemctl is-enabled swupdate.service swupdate.socket
# systemctl is-active swupdate.service swupdate.socket
# awk '$4 == "0A" { print FILENAME, $2 }' /proc/net/tcp /proc/net/tcp6
```

(The image has no `netstat`; the kernel's socket tables say the same: state
`0A` is "listening", and the address is hexadecimal `address:port`.)

**Must see.** `is-enabled` prints `disabled` twice and `is-active` prints
`inactive` twice. The listening sockets are

```
/proc/net/tcp 3500007F:0035
/proc/net/tcp 3600007F:0035
/proc/net/tcp6 00000000000000000000000000000000:0016
```

in any order: port 22 (`0016`, SSH) on every address (it shows as
`/proc/net/tcp 00000000:0016` instead if the kernel has no IPv6), and port 53
(`0035`) on `127.0.0.53` and `127.0.0.54` only (systemd-resolved's local DNS
stub, reachable from the board itself only; one or both lines may be
missing). Any other line is a fault: copy the output.

From the image that added 3.23 on, there is one more, once `ap0` is up:
`/proc/net/tcp 014DA8C0:0035`, port 53 on `192.168.77.1`. The board answers DNS for
the devices on its access point there. It is not reachable by that address from the
home network, unless a machine there has a route to `192.168.77.0/24` through the
board.

**Result:** PASS (2026-12-23, slot B, after 4.6; run by Claude Code over SSH
from the PC): `disabled` twice, `inactive` twice; the listening sockets
`/proc/net/tcp 3600007F:0035`, `/proc/net/tcp 3500007F:0035`,
`/proc/net/tcp6 00000000000000000000000000000000:0016`, nothing else.
Listening sockets again on 2026-12-29, image of `4e0c15a`, first start after the
update: those three and `/proc/net/tcp 014DA8C0:0035`, nothing else.

### 4.8 The new slot cannot be loaded: U-Boot returns at once

**Before:** slot B runs, no trial; slot A holds the damaged image of 4.6.
**After:** slot B runs, no trial; slot A holds the image (installed here)
with its first MiB zeroed.

**Do.** Install into slot A, then ask the board which slot runs and where
the other slot's partition is:

```
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# slot=/usr/libexec/devctl/devctl-slot
# run=$($slot running); oth=$($slot other); t=$($slot partition "rootfs_$(echo "$oth" | tr AB ab)"); root=$($slot rootdev)
# echo "running $run, other $oth, target $t, root $root"
```

**Must see.** `Installed to slot A. Reboot to try it.` and `exit status 0`;
`devctl_slot=A`, `upgrade_available=1`, `bootcount=0`;
`running B, other A`, a target ending in `1` and a root ending in `2` on the
same disk (for example `/dev/sda1` and `/dev/sda2`). If anything differs,
stop here.

**Do.** Zero the first MiB of slot A. The `dd` runs only if, on the same
line, slot B runs, slot A is the other slot, the target is not the running
root (by device numbers) and the environment names slot A on trial. Type the
two lines one at a time: if the first prints nothing, a check failed; do not
reboot, look at the values printed above.

```
# [ "$run" = B ] && [ "$oth" = A ] && [ "$(stat -L -c %t:%T "$t")" != "$(stat -L -c %t:%T "$root")" ] && [ "$(fw_printenv -n devctl_slot)" = A ] && [ "$(fw_printenv -n upgrade_available)" = 1 ] && dd if=/dev/zero of="$t" bs=1M count=1 && sync
# reboot
```

Do not press a key.

**Must see.** `dd` reports `1+0 records in`, `1+0 records out`. Then in
**one** start, without a second reset: a save before the
countdown (`bootcount` 1), the line `Can't set block device` after it
(`sqfsload` finds no SquashFS in slot A: `fs/fs.c`, `do_load`), a second save
(the return to slot B) and Linux starting. Log in:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
# journalctl -b -u devctl-confirm-boot.service --no-pager
```

**Must see.** `devctl.slot=B`; `devctl_slot=B`, `upgrade_available=0`,
`bootcount=0`; `confirm-boot: no update on trial (upgrade_available=0):
nothing to do`.

**Result:** PASS (2026-12-23, build of `912550a`, from slot B; run by Claude
Code over SSH from the PC, with the serial console read by Claude Code from
the PC's adapter, nothing sent): `Installed to slot A. Reboot to try it.`,
`exit status 0`, `A`, `1`, `0`; `running B, other A`, a target ending in `1`
and a root ending in `2` on the same disk; `dd` `1+0 records in`,
`1+0 records out`. After `reboot` one start (one `U-Boot SPL` line in the
capture): `Saving Environment to SPIFlash... Erasing SPI flash...Writing to
SPI flash...done`, `Valid environment: 1`, `OK` before
`Hit any key to stop autoboot`; after `starting USB...` and
`1 Storage Device(s) found`, `Can't set block device`, then a second save
(`Valid environment: 2`), the FIT image loaded (`sha256+ OK` twice) and
`Starting kernel ...`. Logged in (a new boot id): `devctl.slot=B`, `B`, `0`,
`0`, `confirm-boot: no update on trial (upgrade_available=0): nothing to do`.

### 4.9 A new slot that does not start: back after three attempts

**Before:** slot B runs, no trial; slot A holds the image with its first MiB
zeroed. **After:** slot B runs, no trial; slot A holds the broken-init image.

**Do.**

```
# devctl-update /data/broken-init.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# reboot
```

Do not press a key during the whole step; just watch. It takes a few
minutes.

**Must see.** `Installed to slot A. Reboot to try it.`, `exit status 0`, and
`devctl_slot=A`, `upgrade_available=1`, `bootcount=0`. Then three times: a
save before the countdown (U-Boot counting: `bootcount` 1, 2, 3),
`devctl.slot=A` in the kernel's command line, the kernel starting, the line
`GATE4: broken init, exiting`, then
`Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000100` and
`Rebooting in 10 seconds..`, and the board restarting about 10 seconds later.
The fourth start shows, in this order: a save (`bootcount` 4),
`Warning: Bootlimit (3) exceeded. Using altbootcmd.`, the countdown, a
second save (the return to slot B), and slot B starting. Log in:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** `devctl.slot=B`; `devctl_slot=B`, `upgrade_available=0`,
`bootcount=0`.

**Result:** PASS (2026-12-23, from slot B; `broken-init.swu` made from the
build of `912550a`; run by Claude Code over SSH from the PC, with the serial
console read by Claude Code from the PC's adapter, nothing sent; the
`sha256sum` of the file matched the PC's first): `Installed to slot A.
Reboot to try it.`, `exit status 0`, `A`, `1`, `0`. After `reboot`, four
starts (four `U-Boot SPL` lines in the capture). Each of the first three:
`Saving Environment to SPIFlash... done` before
`Hit any key to stop autoboot`, `Starting kernel ...`, `devctl.slot=A` in
`Kernel command line`, `GATE4: broken init, exiting`,
`Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000100`,
`Rebooting in 10 seconds..`, then the next start (the 10 seconds not timed:
the capture has no times; 131 s from `reboot` to the board answering on
slot B). The fourth: a save, `Warning: Bootlimit (3) exceeded. Using
altbootcmd.`, the countdown 2, 1, 0, a second save, `Starting kernel ...`,
`devctl.slot=B` and the login prompt. Logged in over SSH (a new boot id):
`devctl.slot=B`, `B`, `0`, `0`;
`confirm-boot: no update on trial (upgrade_available=0): nothing to do`
(starts of slot A seen: 3)

### 4.10 Power cut in the middle of an update

**Before:** slot B runs, no trial; slot A holds the broken-init image.
**After:** slot A runs, confirmed; slot A holds the image.

The step needs the power to go off while SWUpdate writes slot A. To see
afterwards that it did, slot A is first zeroed over the length of the image;
after the cut its checksum over that length is then neither the one of the
zeros (nothing written yet) nor the one of the image (all written).

**Do.** On the PC, the image's length and checksum:

```sh
$ s=$(stat -c %s build/gate4/devices-controller-image-orange-pi-zero-plus.squashfs); echo "size $s, blocks $((s / 4096)), rest $((s % 4096))"
$ sha256sum build/gate4/devices-controller-image-orange-pi-zero-plus.squashfs
```

**Must see.** `rest 0`. Write down:

Blocks: 11304 (`rest 0`) Image sha256: (2026-12-23: not written here, because
that build holds the owner's Wi-Fi credentials; called "the image's" below)

On the serial console, ask the board which slot runs and where the other
slot's partition is, then zero slot A over the image's length (put the
number of blocks in place of `<blocks>`). The `dd` runs only if, on the same
line, slot B runs, slot A is the other slot, the target is not the running
root, and no trial is set:

```
# slot=/usr/libexec/devctl/devctl-slot
# run=$($slot running); oth=$($slot other); t=$($slot partition "rootfs_$(echo "$oth" | tr AB ab)"); root=$($slot rootdev)
# echo "running $run, other $oth, target $t, root $root"; fw_printenv devctl_slot upgrade_available bootcount
# n=<blocks>
# [ "$run" = B ] && [ "$oth" = A ] && [ "$(stat -L -c %t:%T "$t")" != "$(stat -L -c %t:%T "$root")" ] && [ "$(fw_printenv -n devctl_slot)" = B ] && [ "$(fw_printenv -n upgrade_available)" = 0 ] && dd if=/dev/zero of="$t" bs=4096 count="$n" && sync
# dd if="$t" bs=4096 count="$n" 2>/dev/null | sha256sum
```

**Must see.** `running B, other A`, a target ending in `1`, a root ending in
`2`; `devctl_slot=B`, `upgrade_available=0`, `bootcount=0`; `dd` reports
`<blocks>+0 records in` and `<blocks>+0 records out` (nothing printed: a
check failed, stop); then a checksum. Write it down:

Zeros sha256: `c107ab55de9aa9bb84edb98d444eaef428fb6622e13ab639014f400dfc6fa8b5`
(2026-12-23; the same as `head -c 46301184 /dev/zero | sha256sum` on the PC)

**Do.** Start the update, and cut the power **as soon as** the `[TRACE]`
line with `Installing STREAM devices-controller-image-orange-pi-zero-plus.squashfs`
appears (it ends with the image's size in bytes): unplug both cables at once
(see "Power-cycling"). How long the write takes on this board is not known:
do not wait.

```
# devctl-update /data/update.swu
```

Wait 5 seconds, plug the power back in. Do not press a key.

**Must see**, if the cut was in time: no save before the countdown, and
slot B starts. (A save before the countdown and slot A starting mean the
update had completed: see the last case below.) Log in on the serial
console:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
# t=$(/usr/libexec/devctl/devctl-slot partition rootfs_a); n=<blocks>
# dd if="$t" bs=4096 count="$n" 2>/dev/null | sha256sum
```

**Must see.** `devctl.slot=B`; `devctl_slot=B`, `upgrade_available=0`,
`bootcount=0`; and a checksum that is **neither** the zeros' **nor** the
image's: the power went off while SWUpdate was writing slot A. Only then go
on below. Otherwise the cut was not in time, and the step is not done:

- The zeros' checksum: nothing of the image was written yet. Run
  `devctl-update /data/update.swu` again and cut sooner after the
  `Installing STREAM` line (slot A still holds zeros).
- The image's checksum, with `devctl_slot=B`, `upgrade_available=0`: the
  whole image was written, but the environment not yet switched. Repeat
  4.10 from the start (zero slot A again), and cut sooner.
- `Installed to slot A` was printed before the cut, or the board started
  slot A (`devctl.slot=A`, `devctl_slot=A`): the update had completed. Let
  slot A start and check that it is confirmed (`slot A confirmed`, as in
  4.4); then `devctl-update /data/update.swu` (it installs into slot B),
  `reboot`, check that slot B is confirmed (as in 4.2), and repeat 4.10
  from the start.

**Do.** With a cut in time:

```
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# dd if="$t" bs=4096 count="$n" 2>/dev/null | sha256sum
# reboot
```

**Must see.** The new `devctl-update` works (the cut run's lock and
directory were in `/run`, a file system in RAM that the power cut
emptied):
`Installed to slot A. Reboot to try it.`, `exit status 0`, then `devctl_slot=A`, `upgrade_available=1`,
`bootcount=0`, and now the image's checksum (SWUpdate wrote exactly the
image). After the reboot slot A runs and is confirmed (`devctl.slot=A`,
`slot A confirmed`).

**Result:** PASS (2026-12-23, build of `912550a`, from slot B; the cut made
by the owner, everything else run by Claude Code over SSH from the PC, with
the serial console read by Claude Code from the PC's adapter, nothing sent):
`running B, other A`, a target ending in `1`, a root ending in `2`; `B`, `0`,
`0`; `11304+0 records in`, `11304+0 records out`. The owner started
`devctl-update /data/update.swu` in an SSH session and pulled the cables at
the `Installing STREAM` line; `Installed to slot A` had not appeared (the
owner). The next start (the capture stayed open through the cut, the first
line `U-Boot SPL`): no save before the countdown, `devctl.slot=B` in
`Kernel command line`. Logged in over SSH: `devctl.slot=B`, `B`, `0`, `0`,
no `/run/devctl-update` and no `/run/devctl-update.lock`, slot A's checksum
over the 11304 blocks neither the zeros' nor the image's. Then
`devctl-update` `Verified OK`, `Installed to slot A. Reboot to try it.`,
`exit status 0`, `A`, `1`, `0`, and the image's checksum. After `reboot` (a
new boot id): a save before the countdown, `devctl.slot=A`,
`confirm-boot: slot A confirmed: upgrade_available=0, bootcount=0`, `A`,
`0`, `0` (checksum after the cut: neither zeros nor image: yes; attempts: 1)

### 4.11 An erased environment

**Before:** slot A runs, no trial. **After:** slot B runs, confirmed; slot B
holds the image this step installed; the environment is saved again in
full.

**Do.** `# reboot` and **press a key at the countdown**. At the prompt,
first check that 4.10 left the environment as it should, then erase both
copies (0x180000 and 0x190000, 64 KiB each; check the two numbers before
pressing Enter: anything else could erase U-Boot itself):

```
=> printenv devctl_slot upgrade_available bootcount
=> sf probe
=> sf erase 0x180000 0x20000
=> boot
```

**Must see.** `printenv` shows `devctl_slot=A`, `upgrade_available=0`,
`bootcount=1` (if not, do not erase: `boot` and look back at 4.10). The `1`
is U-Boot's own count, not a trial: at every start `bootcount_inc()`
(`include/bootcount.h`) sets `bootcount` in RAM to the stored count plus
one, and `bootcount_store()` (`drivers/bootcount/bootcount_env.c`) saves it
only while `upgrade_available` is set; with no trial the stored count reads
as 0, so the flash keeps `bootcount=0` and Linux reads `0`.
`sf probe` names the flash (`SF: Detected ...`). `sf erase` ends with `OK`.
`boot` uses the environment U-Boot already holds in RAM and starts slot A.
Log in:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** `devctl.slot=A`. `fw_printenv` first prints
`Cannot read environment, using default` and then the built-in defaults:
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`.

**Do.**

```
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# fw_printenv bootcmd
# reboot
```

Do not press a key.

**Must see.** SWUpdate may also print `Cannot read environment, using
default`; it ends with `Installed to slot B. Reboot to try it.` and
`exit status 0`. Now `fw_printenv` prints **no** warning:
`devctl_slot=B`, `upgrade_available=1`, `bootcount=0`, and
`bootcmd=if run devctl_find_disk; then setenv devctl_try_slot ${devctl_slot}; run devctl_try; run devctl_fallback; else true; fi`
(SWUpdate saved the whole default environment with the three values). After
the reboot slot B runs and is confirmed (`devctl.slot=B`,
`slot B confirmed`). Then `# reboot` once more, press a key, and at the
prompt:

```
=> printenv bootcmd
=> boot
```

**Must see.** No `bad CRC` warning in U-Boot's start-up lines, and
`printenv` prints the same `bootcmd=...` line.

**Result:** PASS (2026-12-23, build of `912550a`, from slot A; the U-Boot
prompt by the owner, the Linux part run by Claude Code over SSH from the
PC). At the prompt: `devctl_slot=A`, `upgrade_available=0`, **`bootcount=1`**,
not the `0` above; the owner erased anyway. That is U-Boot's own count, not
a fault: at every start `bootcount_inc()` (`include/bootcount.h`, called in
`common/autoboot.c`) sets `bootcount` in RAM to the stored count plus one,
and `bootcount_store()` (`drivers/bootcount/bootcount_env.c`) saves it only
while `upgrade_available` is set; with no trial the stored count reads as 0,
so the prompt shows `bootcount=1` (as in 2.4), and Linux had read `A`, `0`,
`0` from the flash at the end of 4.10. `sf probe`
`SF: Detected mx25l1606e with page size 256 Bytes, erase size 4 KiB, total 2 MiB`;
`SF: 131072 bytes @ 0x180000 Erased: OK`; `boot` started Linux (the owner).
Over SSH: `devctl.slot=A`; `fw_printenv` `Cannot read environment, using
default`, `A`, `0`, `0`. `devctl-update`: `Verified OK`, SWUpdate's
`[WARN ]` line `Cannot read environment, using default`,
`Installed to slot B. Reboot to try it.`, `exit status 0`; then
`fw_printenv` with no warning, `B`, `1`, `0`, and
`bootcmd=if run devctl_find_disk; then setenv devctl_try_slot ${devctl_slot}; run devctl_try; run devctl_fallback; else true; fi`.
After `reboot` (a new boot id; the serial console read by Claude Code from
the PC's adapter, nothing sent): no `bad CRC` line, one save before the
countdown, `devctl.slot=B`,
`confirm-boot: slot B confirmed: upgrade_available=0, bootcount=0`, `B`,
`0`, `0`. The next start, stopped at the prompt by the owner:
`Loading Environment from SPIFlash... SF: Detected mx25l1606e ...` then
`OK`, no `bad CRC` line; `printenv bootcmd` printed the same line; after
`boot`, over SSH: `devctl.slot=B`, `B`, `0`, `0`.

### 4.12 Damaged data after an install: degraded on the new slot, then back

This damages `data` as in 2.13: **the claim, the host key and the hostname
file are lost**, and the board is unclaimed afterwards.

**Before:** slot B runs, no trial. **After:** slot B runs, no trial, with a
new, empty `data`; slot A holds the image installed here, whose trial ran
out.

**Do.** On the serial console, install into slot A, then ask the board
which slot runs and where the partitions are:

```
# devctl-update /data/update.swu; echo "exit status $?"
# fw_printenv devctl_slot upgrade_available bootcount
# slot=/usr/libexec/devctl/devctl-slot; mm() { stat -L -c %t:%T "$1"; }
# run=$($slot running); dev=$($slot partition data); a=$($slot partition rootfs_a); b=$($slot partition rootfs_b)
# echo "running $run, data $dev, rootfs_a $a, rootfs_b $b, root $($slot rootdev)"
```

**Must see.** `Installed to slot A. Reboot to try it.`, `exit status 0`,
`devctl_slot=A`, `upgrade_available=1`, `bootcount=0`; `running B`, `data`
ending in `3`, `rootfs_a` in `1`, `rootfs_b` and the root in `2`. If
anything differs, stop here.

**Do.** Damage `data`. The `dd` runs only if, on the same line, slot B
runs, the target is neither slot's partition (by device numbers) and the
environment names slot A on trial. Type the two lines one at a time: if the
first prints nothing, a check failed; do not restart, look at the values
printed above.

```
# [ "$run" = B ] && [ "$(mm "$dev")" != "$(mm "$a")" ] && [ "$(mm "$dev")" != "$(mm "$b")" ] && [ "$(fw_printenv -n devctl_slot)" = A ] && [ "$(fw_printenv -n upgrade_available)" = 1 ] && dd if=/dev/urandom of="$dev" bs=1M count=4 && sync
# echo b > /proc/sysrq-trigger
```

**Must see.** `dd` reports `4+0 records in`, `4+0 records out`. After the
second line the board restarts at once. From here on, do not press a key
and do not type anything: the board restarts by itself, three times, and
returns to slot B. It takes a few minutes; just watch.

The first start of slot A shows a save before the countdown (`bootcount` 1),
`devctl.slot=A` in the kernel's command line, the degraded-boot line
`DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.`,
and, once the system is up (about when the `login:` prompt appears), this
line from `devctl-confirm-boot.service`:

```
confirm-boot: /data is not a mount point: trial of slot A left open; restarting the board: U-Boot counts every start while a slot is on trial and starts slot B once bootcount passes bootlimit (bootcount=1, bootlimit=3), unless a start before that confirms slot A
```

then systemd's shutdown lines, `reboot: Restarting system`, and the U-Boot
banner. The second and the third start look the same, with `bootcount=2`
and then `bootcount=3` in that line (a save before each countdown).

**Must see.** The fourth start shows, in this order: a save (`bootcount`
4), `Warning: Bootlimit (3) exceeded. Using altbootcmd.`, the countdown, a
second save (the return to slot B), and slot B starting (still degraded:
`data` is still damaged), with no `confirm-boot:` line on the console and no
further restart. Write down how many starts of slot A you saw.

If a start of slot A shows no `confirm-boot:` line and the board does not
restart within two minutes of the `login:` prompt, log in on the console and
run `# journalctl -b -u devctl-confirm-boot.service --no-pager`: a line
`the restart could not be requested (...)` or `not restarting the board:`
says why; copy it, then `# reboot` by hand for each start that is left. If a
`confirm-boot:` line says `restarting the board` with a `bootcount` that
does not go up from one start to the next, U-Boot's count is not being
saved: stop there, interrupt the countdown at the next start, and report
the lines.

When slot B is up, log in:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** `devctl.slot=B`; `devctl_slot=B`, `upgrade_available=0`,
`bootcount=0`.

**Recover.** Make `data` blank again so that the next start creates a new
file system. This is a new login: ask the board again. The `dd` runs only
if slot B runs and the target is neither slot's partition. Type the lines
one at a time: if the `dd` line prints nothing, a check failed; do not
reboot.

```
# slot=/usr/libexec/devctl/devctl-slot; mm() { stat -L -c %t:%T "$1"; }
# run=$($slot running); dev=$($slot partition data); a=$($slot partition rootfs_a); b=$($slot partition rootfs_b); echo "running $run, data $dev"
# [ "$run" = B ] && [ "$(mm "$dev")" != "$(mm "$a")" ] && [ "$(mm "$dev")" != "$(mm "$b")" ] && dd if=/dev/zero of="$dev" bs=1M count=16 && sync
# reboot
```

**Must see.** `running B`, `data` ending in `3`; `dd` reports
`16+0 records in`, `16+0 records out`. After the reboot, as after
"**Recover.**" in 2.13: the first-boot line
`data-prepare: /dev/sdX3 is blank: creating the filesystem` and no
`DEVCTL:` line. The board comes back on slot B with a new, empty `data` and
is unclaimed; claim it again as in 3.9 if you go on using it (the PC warns
about the changed host key: `ssh-keygen -R devices-controller-<id>.local`).
The update files on `/data` are gone with it.

**Result:** PASS (2026-12-23, build of `912550a`, from slot B, after 4.13;
run by Claude Code: the install and the damage over SSH from the PC, the
serial console read by Claude Code from the PC's adapter with each line
stamped with the PC's time, and the recovery typed by Claude Code on the
serial console from the PC, one line at a time; nothing typed while U-Boot
ran): `Installed to slot A. Reboot to try it.`, `exit status 0`, `A`, `1`,
`0`; `running B`, `data` ending in `3`, `rootfs_a` in `1`, `rootfs_b` and
the root in `2`; `dd` `4+0 records in`, `4+0 records out`; after
`echo b > /proc/sysrq-trigger` `sysrq: Resetting` at 19:42:57.399. Starts of
slot A at 19:42:58, 19:43:34 and 19:44:09, each with a save before the
countdown, `devctl.slot=A`, `data-prepare: e2fsck -p ... exited with 8`,
`EXT4-fs (sda3): VFS: Can't find ext4 filesystem`,
`data-prepare: cannot mount ... on /data`,
`DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.`
(twice), then the `confirm-boot:` line above word for word with
`bootcount=1`, `bootcount=2` and `bootcount=3`, and
`reboot: Restarting system`. The fourth start at 19:44:44: a save,
`Warning: Bootlimit (3) exceeded. Using altbootcmd.`, the countdown 2, 1, 0,
a second save, `devctl.slot=B`, the same `DEVCTL:` line, the `login:`
prompt at 19:45:15; no `confirm-boot:` line and no further restart in the
7 minutes after it. In degraded mode the Wi-Fi driver printed about 35
`RTW: ... nolinked power save ...` lines a minute on the console (quieted
with `dmesg -n 1` before typing). The console login as `root` asked for no
password; `devctl.slot=B`, `B`, `0`, `0`, `/data` not mounted. Recover:
`running B, data` ending in `3`; `16+0 records in`, `16+0 records out`;
after `reboot` no save before the countdown, `devctl.slot=B`,
`data-prepare: /dev/sda3 is blank: creating the filesystem`,
`EXT4-fs (sda3): mounted filesystem ... r/w`, no `DEVCTL:` line, the login
prompt. The board is unclaimed from here (starts of slot A seen: 3).
Afterwards the board did not join Wi-Fi (`wpa_state=SCANNING`, no address
on `wlan0`, so `devices-controller-<id>.local` did not resolve): the network
named in the image's `wpa_supplicant-wlan0.conf`, from `wifi-credentials.env`,
was in neither the board's scan nor the PC's; the network the board had
joined since 3.x (2462 MHz, -52 dBm) is the one the owner's PC is on, not
the one in the image, so the setting it had used must have been in `/etc`
on the old `data`, gone with it. The owner set that network on the serial
console with `wpa_cli`
`set_network` and `save_config` (`update_config=1`; `/etc` is an overlay with
its upper layer in `/data/overlay-etc/upper`): `wpa_state=COMPLETED`. The
file `save_config` wrote was `-rw-r--r--`, not `600`: wpa_supplicant runs
with `UMask=0022`, so the passphrase became readable by every user; set back
with `chmod 600` over SSH. Then claimed again as in 3.9 (dropbear `-s` set).
Fixed in the firmware afterwards: a drop-in sets `UMask=0077` for
`wpa_supplicant@.service`, and the build checks it
(`devctl_check_wpa_umask`). The owner installed an update with it into
slot A: `devctl.slot=A`, `upgrade_available=0`, `bootcount=0`, `running`,
no failed unit; `systemctl show -p UMask` and the running wpa_supplicant's
`Umask:` both `0077`. Then, run by Claude Code over SSH,
`wpa_cli -i wlan0 save_config` gave `OK` and wrote a new file (another
inode), mode `600`, no `.tmp` left; `wpa_state=COMPLETED`.

### 4.13 Kernel panic and a stopped systemd restart the board

**Before and after:** slot B runs, no trial. Each part restarts the board.

**Do.** On the serial console:

```
# sync
# echo c > /proc/sysrq-trigger
```

**Must see.** `sysrq: Trigger a crash`, then
`Kernel panic - not syncing: sysrq triggered crash`, then
`Rebooting in 10 seconds..`, and about 10 seconds later the U-Boot start-up
banner. The board starts slot B as before.

**Do.** Log in on the serial console again:

```
# sync
# kill -STOP 1
```

**Must see.** Nothing happens: the kernel does not deliver `SIGSTOP` (nor
`SIGKILL`) to PID 1 (`kernel/signal.c`: "SIGKILL and SIGSTOP may not be sent
to the global init"). The shell prompt comes back; after 60 seconds the board
still runs and `systemctl is-system-running` answers. So stopping systemd
needs another way, the one of 3.16:

```
# kill -SEGV 1
```

**Must see.** As in 3.16: systemd's line ending in `Freezing execution.`, no
further output, and within about 30 seconds (the watchdog's 16 seconds plus
the time systemd had last fed it) the U-Boot banner; the board starts
slot B. Nothing was run to confirm on this board that `kill -SEGV 1` freezes
systemd; if nothing happens within one minute, note the last console lines,
power-cycle, and report it.

**Result:** (2026-12-23, build of `912550a`, slot B, run before 4.12; run by
Claude Code over SSH from the PC, with the serial console read by Claude
Code from the PC's adapter, each line stamped with the PC's time, nothing
sent) panic: restart after 11.2 s (`Rebooting in 10 seconds..` at
19:29:35.604, `U-Boot SPL` at 19:29:46.782); `Kernel panic - not syncing:
sysrq triggered crash` and `Rebooting in 10 seconds..` seen, but **no**
`sysrq: Trigger a crash` line on the console; the board started slot B
(`B`, `0`, `0`). The same for a harmless `echo h > /proc/sysrq-trigger`
afterwards: its header line `sysrq: HELP : ...` was in `dmesg` (`<6>`) and
not on the console, while lines written to `/dev/kmsg` at levels 6, 4 and 3
reached the console (`kernel.printk` `7 4 1 7`); the kernel's
`__handle_sysrq()` prints the header under `printk_force_console_enter()`:
why it does not reach the console here is not established. `kill -STOP 1`:
PASS, `kill` exit status 0, PID 1 still `State: S (sleeping)`, after 60 s
`systemctl is-system-running` `running`. watchdog: restart after 16.7 s
(`kill -SEGV 1` at 19:34:10.798, `U-Boot SPL` at 19:34:27.516;
`RuntimeWatchdogUSec=16s`); the only console line in between was
`watchdog: watchdog0: watchdog did not stop!`: systemd's line ending in
`Freezing execution.` was not on the console (systemd logs to the journal,
which is in RAM and was lost with the restart); the board started slot B
(`B`, `0`, `0`, `running`).

### 4.14 SWUpdate works in a folder of its own

This step needs an update file built at or after the commit
`fix: SWUpdate works in a folder of its own, not in /tmp`. From that commit
on, `devctl-update` gives SWUpdate a working folder (`TMPDIR`) that only root
can write, `/run/devctl-update/tmp`, and removes it with the run directory.
SWUpdate unpacks `sw-description` there and reads it again after checking
its signature; in `/tmp` it warns that other users could change it (seen in
4.2). The `devctl-update` that runs is the running slot's, so the new build
is installed twice: the first update, run by the old `devctl-update`, puts
it into slot A; the second, run by the new one, is the one checked.

**Before:** slot B runs, no trial. **After:** slot B runs, confirmed; both
slots hold the new build. If 4.12 re-created `data`, the board is unclaimed:
claim it again as in 3.9 first (the update file is copied over SSH).

**Do, on the PC** (in the repository):

```sh
$ make build
$ cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-update-orange-pi-zero-plus.swu build/gate4/private-tmp.swu
$ sha256sum build/gate4/private-tmp.swu
$ scp -O -i devctl-<id>-id_ed25519 build/gate4/private-tmp.swu root@devices-controller-<id>.local:/data/
```

**Do, the first update.** On the serial console (slot B runs):

```
# sha256sum /data/private-tmp.swu
# devctl-update /data/private-tmp.swu; echo "exit status $?"
# reboot
```

Do not press a key. Log in when the board is up:

```
# cat /proc/cmdline
# fw_printenv devctl_slot upgrade_available bootcount
```

**Must see.** The sha256 the PC printed. This run still prints the
`[check_tmpdir]` warning of 4.2, then `Installed to slot A. Reboot to try
it.` and `exit status 0`. After the reboot `devctl.slot=A`, and
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`: the trial was
confirmed as in 4.2.

**Do, the second update.** Slot A runs the new build:

```
# devctl-update /data/private-tmp.swu; echo "exit status $?"
# ls -d /run/devctl-update
# fw_printenv devctl_slot upgrade_available bootcount
# reboot
```

Do not press a key. When the board is up: `# cat /proc/cmdline` and
`# fw_printenv devctl_slot upgrade_available bootcount`.

**Must see.** **No** `[check_tmpdir]` line. SWUpdate's lines name the new
folder: `creating socket at /run/devctl-update/tmp/swupdateprog`,
`creating socket at /run/devctl-update/tmp/sockinstctrl` and
`Parsing config file /run/devctl-update/tmp/sw-description`. Then
`Installed to slot B. Reboot to try it.` and `exit status 0`. `ls` says
`/run/devctl-update: No such file or directory`: the folder went with the
run directory. `fw_printenv`: `devctl_slot=B`, `upgrade_available=1`,
`bootcount=0`. After the reboot `devctl.slot=B`, and `B`, `0`, `0`.

**Result:** (2026-12-21, build of `912550a`, run between 4.3 and 4.4) first
update: its output not recorded; after the reboot `devctl.slot=A`,
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`: confirmed. Second
update: its output not recorded; run directory gone: yes,
`/run/devctl-update: No such file or directory`; confirmed on B: yes,
`devctl.slot=B`, `B`, `0`, `0` (`fw_printenv` before the reboot not
recorded). The warning and the paths were read from 4.4's first update
instead (2026-12-21, from slot B, run by the same `devctl-update`): no
`[check_tmpdir]` line; `creating socket at
/run/devctl-update/tmp/swupdateprog` and `.../tmp/sockinstctrl`, `Parsing
config file /run/devctl-update/tmp/sw-description`, the two sockets unlinked
there at the end.

**Afterwards.** Remove the update files from `/data` (`rm /data/*.swu`) and,
on the PC, `build/gate4` with the other key pair: `rm -rf build/gate4`.
(2026-12-21: left for the end of stage 4, since 4.4 to 4.13 came after.
2026-12-23: the files on `/data` went with the new `data` of 4.12;
`build/gate4` is still on the PC.)

### 4.15 The older slot still joins the home network

**Before.** The running slot has the image that added 3.23, the other one the image
before it. That is so only until the next update. The serial console is connected.

**Do.**

```
# fw_printenv devctl_slot upgrade_available
# fw_setenv devctl_slot <the other letter>
# reboot
```

After the start, on the serial console:

```
# cat /proc/cmdline
# iw dev wlan0 link | grep -c '^Connected'
# ip -br -4 addr
# systemctl --failed --no-legend; systemctl is-system-running
```

Then back the same way, with the first letter.

**Must see.** The other slot in `devctl.slot=`; `1`: the older image joins the home
network over the built-in adapter, as before, and has an address on `wlan0`; no failed
unit. SSH to `devices-controller-<id>.local` works. After the way back, 3.23's
`networkctl` and `ip` lines again.

**Result:** PASS, 2026-12-29, run by Claude Code over SSH and on the serial console from
the PC; slot B has the image of `4e0c15a`, slot A the one before it.

- Slot A: `devctl.slot=A`, `1`, an address on `wlan0` (-56 dBm), `running`, no failed
  unit; SSH by name, and the router answered 5 of 5 pings. The dongle stayed plugged in:
  this image has no driver for it.
- Back on slot B: `ap0` and `home0` `routable` and `configured`, `192.168.77.1` on
  `ap0`, an address on `home0`, `running`, no failed unit; SSH by name. The
  PC saw the access point on channel 1; no phone had joined it again by itself two
  minutes after this start.

---

## Gate 4 summary

| Step | Result |
|---|---|
| 4.1 Three boots: `md5sum /dev/mtd0` identical | PASS |
| 4.2 Install to B: `Installed to slot B`; trial `bootcount=1`; confirmed, `upgrade_available=0` | PASS; U-Boot's save lines not recorded; SWUpdate warns that `/tmp` is not private |
| 4.3 After the update: key, host key, name, Wi-Fi, `/etc` and `/root` marks kept | PASS on the board's side; the login not recorded |
| 4.4 Update over SSH: back on A, confirmed; dropped session: which case | Part 1 PASS: back on A, confirmed; part 2: case 2, stopped before the switch (no `swupdate`, A/0/0, folder removed); where the session was cut not recorded |
| 4.5 Second `devctl-update` before a reboot refused (status 2) | PASS: refused with status 2, environment B/1/0 unchanged; B confirmed after the reboot; run by Claude Code over SSH |
| 4.6 Other key refused, slot A untouched; one byte changed refused, environment unchanged | PASS: both refused (status 1), B/0/0 kept, slot A untouched by the other key and changed by the one byte; slot B started after the reboot; U-Boot's output not read; run by Claude Code over SSH |
| 4.7 `swupdate` units disabled and inactive; only port 22 open (and 53 on loopback) | PASS: disabled and inactive; listening on 22 (every address) and 53 (127.0.0.53, 127.0.0.54) only; run by Claude Code over SSH |
| 4.8 Zeroed new slot: back to the old slot in the same start | PASS: one start with a save, `Can't set block device`, a second save and Linux on B; B/0/0, nothing to confirm; run by Claude Code over SSH, serial console read from the PC |
| 4.9 Broken init: three panicking starts, back to B on the fourth | PASS: three starts of A, each `GATE4: broken init, exiting` and a panic; the fourth `Bootlimit (3) exceeded`, back to B, B/0/0; run by Claude Code over SSH, serial console read from the PC |
| 4.10 Power cut while slot A was written (checksum neither zeros nor the image): B starts, the next update works | PASS at the first attempt: checksum neither; no save, B started, B/0/0; the next update installed A, confirmed; cut by the owner, the rest by Claude Code over SSH with the serial console read from the PC |
| 4.11 Erased environment: update works, `bootcmd` saved, no bad-CRC warning | PASS: update worked with the environment erased, `bootcmd` saved, no bad-CRC warning at the next two starts; `bootcount=1` at the prompt is U-Boot's count in RAM (the step's `0` is wrong); U-Boot by the owner, Linux by Claude Code over SSH |
| 4.12 Damaged data: degraded trial not confirmed, the board restarts by itself, back to B on the fourth start (starts of A seen) | PASS: three degraded starts of A restarted by `confirm-boot` (bootcount 1, 2, 3), back to B on the fourth with no restart after it; recovered with a new `data`; run after 4.13 by Claude Code over SSH and on the serial console from the PC |
| 4.13 Panic: restart after ~10 s; `kill -STOP 1` ignored; `kill -SEGV 1`: watchdog restart | PASS on the restarts: panic restart after 11.2 s; `kill -STOP 1` ignored; `kill -SEGV 1`: watchdog restart after 16.7 s; not on the console: `sysrq: Trigger a crash` (cause not established) and systemd's `Freezing execution.`; run before 4.12 by Claude Code over SSH |
| 4.14 SWUpdate's own folder: no `check_tmpdir` warning, paths under `/run/devctl-update/tmp`, folder removed | PASS on what was recorded (`912550a`, run before 4.4): folder removed, confirmed on A and then on B; no warning and the paths under `/run/devctl-update/tmp` seen on 4.4's first update (same `devctl-update`); 4.14's own update output not recorded |
| 4.15 The older slot joins the home network over the built-in adapter | PASS, and both networks up again after the way back; run by Claude Code over SSH and on the serial console |

---

## Stage 5: the clock module

This stage connects a TinyRTC module (DS1307, with a CR2032 cell) to I2C0 on
the 26-pin header, and checks that the board has the right time without a
network. It needs a board that starts from the SSD and takes updates (4.2 and
4.4), and a build made at or after the commit
`devctl-clock: the boot log says whether the clock module set the time`.

You need a soldering iron, a multimeter, two 4.7 kΩ resistors, wires for the
26-pin header (it is sold without pins) and a CR2032.

**5 V on a signal pin can destroy the H5**, whose pins allow 3.6 V at most.
Do 5.1 before SDA or SCL of the module touches the board, and solder, connect
or disconnect only with the board's power off.

"The report" below is the one line that the board writes about the module at
every start:

```
# journalctl -b -u devctl-clock-check --no-pager
```

### 5.1 The header and the module, each checked alone

**Do, the module, with nothing connected.** Take the cell out. Remove R5
(marked `201`, next to D1), and R2 and R3 (both marked `332`, at the bottom
edge). R1 and R8 are marked `332` too and stay. Bridge R6 (marked `514`, left
of D1 when `Tiny RTC` is at the top): join its two ends with solder, or take it
off and join its two pads with a short wire. R4 (marked `155`, right below R6)
stays.

Then measure the resistance on the module: SDA to VCC, SCL to VCC, BAT to the
`+` contact of the cell holder, and BAT to GND.

**Must see.** SDA and SCL to VCC: 100 kΩ or more, or no reading. (About 3.3 kΩ:
R2 or R3 is still there. About 0: a solder bridge.) BAT to `+`: about 0. (About
510 kΩ: R6 is not bridged.) BAT to GND: 100 kΩ or more. (About 0: a solder
bridge, which would short the cell.)

**The cell for 5.2.** A CR2032, never a rechargeable LIR2032: that gives up to
4.2 V, and the clock chip takes 3.5 V at most from a cell. If the module was
ever powered with its present CR2032 in it, that cell has been charged: do not
use it again, take a new CR2032.

**Do, find pin 1 of the 26-pin header.** Board off, USB power unplugged. Use
the meter's continuity test; GND is the GND pin of the 3-pin UART header. The
header has two rows: pins 1, 3, 5 ... in one, 2, 4, 6 ... in the other, with 1
beside 2, 3 beside 4, 5 beside 6. At pin 1's end, the first two pads of the
even row (2 and 4) are connected to each other and the third (6) to GND. Mark
pin 1 on the board.

**5 V (pins 2 and 4) is right beside pin 1 (3.3 V) and pin 3 (SDA).** Solder
the pins or wires for 1, 3, 4, 5 and 6, and leave their other ends free.

**Must see**, board still off: no continuity between 1 and 2, 3 and 4, 5 and
6, 1 and 3, 3 and 5, or 4 and 6. Continuity between 6 and GND.

**Do, the header with power.** No wire touches anything. Switch the board on
and measure against GND, one pin at a time: a probe that slips across two pins
makes the short this step is there to find. Switch the board off.

**Must see.** Pin 1: about 3.3 V. Pin 4: about 5 V, and not below 4.5 V (the
clock chip's minimum). Pins 3 and 5: not above 3.3 V. **If one of them is
wrong, stop here.**

**Do, the module with 5 V.** Board off. Connect only two wires: module VCC to
pin 4 of the header, module GND to pin 6. The cell stays out; SDA and SCL stay
unconnected. Switch the board on and measure against GND: module SDA, module
SCL, and the `+` contact of the cell holder. Switch the board off.

**Must see.** SDA and SCL: near 0 V. (About 5 V: a pull-up to 5 V is still
there.) Cell holder: no voltage. **If one of them is wrong, stop here: do not
connect SDA or SCL, and do not fit the cell.**

**Result:** ______________
(SDA to VCC: ______ SCL to VCC: ______ BAT to `+`: ______ BAT to GND: ______;
header: no shorts: ______, pin 1: ______ V, pin 4: ______ V, pin 3: ______ V,
pin 5: ______ V; module SDA: ______ V, SCL: ______ V, cell holder: ______ V)

### 5.2 The first start with the module

**Do.** Board off, USB power unplugged. Connect all four wires, and the two
resistors:

| Module | Board, 26-pin header |
|---|---|
| VCC | pin 4 (5 V) |
| GND | pin 6 (GND) |
| SDA | pin 3, and 4.7 kΩ from pin 3 to pin 1 (3.3 V) |
| SCL | pin 5, and 4.7 kΩ from pin 5 to pin 1 (3.3 V) |
| SQ, DS, BAT | not connected (SQ and DS carry 5 V) |

Then fit the cell and measure, with the board still off.

**Must see.** No continuity between 1 and 2, 3 and 4, 5 and 6, 1 and 3, 3 and
5, or 4 and 6. Continuity from header pin 3 to the module's SDA and from pin 5
to its SCL, not to DS or SQ. Between the module's BAT and GND: 2.8 to 3.5 V,
the cell's own voltage. (About 2.2 V: R6 is not bridged, go back to 5.1. Any
other value below 2.8 V: the cell is nearly empty, fit a new one. Above 3.5 V:
not a CR2032, take it out.)

Switch the board on and measure pins 3 and 5 against GND at once.

**Must see.** Pins 3 and 5: about 3.3 V. **Above 3.5 V: switch off at once.**
(About 4.3 V: the wire is on DS or SQ.)

**Do.** Copy the new update file to `/data` (stage 4, "Before you start", step
6), install it and restart, as in 4.4 part 1. When the board is up again:

```
# cat /sys/class/rtc/rtc0/name /sys/class/rtc/rtc1/name
# journalctl -b -u devctl-clock-check --no-pager
# systemctl --failed
# fw_printenv devctl_slot upgrade_available
```

**Must see.** `rtc-ds1307 <bus>-0068` (the module; `<bus>` is a number), then
a name that starts with `sun6i-rtc` (the H5's own clock). One line from
`clock-check`: for a module that was never set, `the clock module has lost its
time ...` or `the clock module gives 2000-01-01...` is right; `no clock module
found` is not. No failed unit. `devctl_slot` is the new slot and
`upgrade_available=0`: the update was confirmed.

**Result:** the software part PASS, the meter readings not reported yet
(2026-12-26, the image of `a04085b`; wired, installed and restarted by the
owner; read by Claude Code over SSH from the PC). Slot A held exactly the
image built on the PC (the same checksum). `rtc-ds1307 0-0068`, then
`sun6i-rtc 1f00000.rtc`. The report, from the first start after the update:
`the clock module has lost its time (cell empty or removed, or never set): the
time is not known until NTP answers`, right for a module that was never set.
`0 loaded units listed`; `A`, `0`, and
`confirm-boot: slot A confirmed: upgrade_available=0, bootcount=0`. The kernel
log has one line about the module besides its registration,
`hctosys: unable to read the hardware clock` (the same lost time), and no I2C
error.
(BAT to GND, board off: ______ V; pin 3: ______ V, pin 5: ______ V)

### 5.3 NTP sets the module

**Do.** With a network, check that `# timedatectl` says `System clock
synchronized: yes`, then wait 15 minutes: the kernel writes the time to the
module about every 11 minutes. Then:

```
# date -u; cat /sys/class/rtc/rtc0/date /sys/class/rtc/rtc0/time
```

**Must see.** The same date and time from both, to a second or two. (The
module holds UTC.)

**Result:** PASS (2026-12-26, the image of `a04085b`; run by Claude Code over
SSH from the PC). `System clock synchronized: yes`; 15 minutes after NTP had
set the system time, `12:44:41` from the system and `12:44:42` from the module,
the same date. Compared by the moment each one's second starts, the module was
0.8 s ahead of the system time, which was within 10 ms of the PC's. At the
start of 5.2, where the module had lost its time, it had the right time
1 minute after NTP and was 0.9 s ahead.

### 5.4 The right time without a network

**Do.** After 5.3, `# poweroff`, then cut the power for at least 10 minutes.
Unplug the Ethernet cable and switch the Wi-Fi access point off. Switch the
board on and log in on the serial console (there is no network for SSH):

```
# date -u
# timedatectl
# journalctl -b -u devctl-clock-check --no-pager
```

**Must see.** The right date and time, compared with a phone or the PC
(`date -u` there). `System clock synchronized: no`. The report says `the clock
module set the system time: <date>`, with the time of this start.

**Result:** PASS (2026-12-26, the image of `a04085b`; power and network by the
owner, the serial console read and the commands typed by Claude Code from the
PC). Time off: about 114 minutes (the owner's note of the switch-off).
Ethernet and Wi-Fi without a carrier (`networkctl`), `System clock
synchronized: no`, no time server contacted. `date -u` right, 0.55 s ahead of
the PC, which had NTP. The report: `the clock module set the system time:
2026-12-26T15:07:55Z`, the time of this start; the kernel log:
`setting system clock to 2026-12-26T15:07:49 UTC`. The module itself was 0.77 s
ahead of the PC. The H5's own clock (`rtc1`) had lost its time, as it must
without a battery. No failed unit.

### 5.5 The drift

**Do.** After 5.3, switch the board off for a day or more. Start it without a
network, as in 5.4, and compare `# date -u` with the PC's clock at once.

**Must see.** Nothing is required: write down the numbers. (A typical 20 ppm
crystal gives up to about 2 seconds a day.)

**Result:** measured, with two differences from the step (2026-12-28, power by the
owner, the log read by Claude Code over SSH from the PC): 21 hours without power,
not a day, and a start with a network.
(hours without NTP: 20.9, difference: 0.44 s, the board is slow)
The difference is the correction at the first NTP synchronization, 10 seconds
after the start of the log, taken from the journal and not from a comparison with
the PC. It is not an exact rate: the kernel reads the module in whole seconds, and
the module's own offset at the switch-off was not read. If it was 0.8 s ahead, as
in 5.3, the module lost between 0.7 and 1.8 s in this time.

### 5.6 Without the module

**Do.** Board off. Disconnect all four wires of the module. Switch the board
on:

```
# ls /sys/class/rtc
# journalctl -b -u devctl-clock-check --no-pager
# systemctl --failed
```

**Must see.** The board starts as before. `ls` shows only `rtc1`. The report
says `no clock module found: the time is not known until NTP answers`. No
failed unit.

**Result:** ______________

### 5.7 The cell was removed

**Do.** Board off. Connect the module again as in 5.2, take the cell out for a
minute with the board still off, and leave it out. Switch the board on and
read the report. Then board off, fit the cell, start with a network, and
repeat 5.3.

**Must see.** The report says `the clock module has lost its time ...` or `the
clock module gives 2000-01-01...`. After the repeat of 5.3 the module has the
right time again.

**Result:** ______________
(the report: ______________, right again after NTP: ______)

---

## Gate 5 summary

| Step | Result |
|---|---|
| 5.1 R6 bridged; header alone: no shorts, pin 1 3.3 V, pin 4 5 V, pins 3 and 5 not above 3.3 V; module alone: no 5 V on SDA or SCL, no voltage at the cell holder | |
| 5.2 BAT 2.8 to 3.5 V; pins 3 and 5 about 3.3 V; first start: the module is `rtc0`, one line in the report, no failed unit, the update confirmed | First start PASS: `rtc0`, `has lost its time` (never set before), no failed unit, A confirmed; run by Claude Code over SSH; the meter readings not reported yet |
| 5.3 NTP sets the module | PASS: the same date and time 15 minutes after NTP, the module 0.8 s ahead; run by Claude Code over SSH |
| 5.4 The right time without a network; the report says the module set it | PASS: off for about 114 minutes, no network, 0.55 s ahead of the PC, set by the module; power by the owner, serial console read by Claude Code from the PC |
| 5.5 Drift (seconds per day) | Measured, no exact rate: 0.44 s slow after 20.9 hours, probably 1 to 2 s a day; off for less than a day and started with a network |
| 5.6 Without the module: the board starts, `no clock module found`, no failed unit | |
| 5.7 Cell removed: the report says the time was lost; right again after NTP | |
