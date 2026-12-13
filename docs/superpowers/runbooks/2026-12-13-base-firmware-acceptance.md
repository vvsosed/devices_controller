# Devices Controller base firmware: hardware acceptance runbook

The owner runs this on the real Orange Pi Zero Plus at the bench. Run the
stages in order; each one needs the previous one to have passed. If a step does
not show what it must, stop there, write down what you saw (copy the console
output), and take it back to the builder.

Nothing in this runbook has been run on the board yet. "Must see" says what the
design expects; "Result" is for what you actually saw.

Related: spec `docs/superpowers/specs/2026-12-13-base-firmware-design.md`
(sections 8.2, 8.5 and 9), plan `docs/superpowers/plans/2026-12-13-base-firmware.md`.

| Stage | Proves | Hardware gate |
|---|---|---|
| 0 | The SoC is an H5 | 1 |
| 1 | U-Boot boots from SPI flash and sees the SSD | 1 |
| 2 | U-Boot provisions the SSD (part 1) and the board boots from it (part 2, added by a later task) | 2 |
| 3 to 4 | (added by later tasks) | 3 to 4 |

---

## Before you start

**Host tools**

- `sunxi-tools`, for `sunxi-fel`. Use a recent build: older packaged versions
  may not know the H5's SPI flash settings.
- `picocom`, the serial terminal.
- `lrzsz`, for Y-modem transfers (`sb`; some distributions install it under
  another name, such as `lsb` or `lrzsz-sb`. Use the name yours has in the
  commands below).
- For stage 2 only: a TFTP server. The commands in 2.3 use `dnsmasq`.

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

Build commit: ______________ Size (bytes): ______________ sha256: ______________

**Wiring**

- USB-serial adapter (3.3 V) on the board's 3-pin UART header: adapter GND to
  GND, adapter RX to board TX, adapter TX to board RX.
- Micro-USB cable from the host to the board's micro-USB port. It powers the
  board and carries FEL.
- NAS expansion board on the 13-pin header, mSATA SSD fitted. It is first
  needed in step 1.4.

**Serial console**

```sh
picocom -b 115200 --send-cmd 'sb -vv' /dev/ttyUSB0
```

The adapter may appear under another name (`ls /dev/ttyUSB* /dev/ttyACM*`).
picocom keys: `C-a C-b` sets the baud rate, `C-a C-s` sends a file, `C-a C-x`
quits.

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

**Result:** ______________ (paste the output line)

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

**Result:** ______________

If it fails, use 1.1a instead; otherwise go on to 1.2.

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
4. At the prompt, receive the file at 1.5 Mbaud and write it into SPI flash:

   ```
   run devctl_flash_uboot
   ```

   When U-Boot says to switch to 1500000 bps and press ENTER: `C-a C-b`,
   enter `1500000`, then press Enter. Then `C-a C-s` and give the file name
   `u-boot-sunxi-with-spl.bin`. When the transfer ends and U-Boot says to
   switch back to 115200 bps and press ESC: `C-a C-b`, enter `115200`, then
   press Esc. The command then writes the U-Boot area of the flash, but only
   if the file carries the Allwinner boot header and fits the 1.5 MiB area;
   it never touches the environment area.

**Must see.** `## Total Size      = 0x... = <n> Bytes`, with `<n>` equal to the
file size you noted under "File". Then `SF: Detected ...` and a line
`... bytes written, ... bytes skipped ...` with no error.

**Do not** run `saveenv` in a U-Boot started over FEL. Write the flash only.

If the transfer fails at 1500000, type `setenv devctl_baud 115200` and repeat
step 4 (no speed switching then; it takes longer).

**Result:** ______________ (also note the speed used)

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

**Result:** ______________

### 1.3 SPI flash detected

**Command**

```
sf probe
```

**Must see.** `SF: Detected <chip> ... total 2 MiB`. The board is expected to
carry an `mx25l1606e`.

**Result:** ______________ (chip name: ______________)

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
  ______________ : ______________
- Which port it is on: in `dm tree`, the `usb@...` controller above the
  `usb_mass_storage` entry. `usb@1c1c000` or `usb@1c1c400` is header port 2,
  `usb@1c1d000` or `usb@1c1d400` is header port 3; any other `usb@...` is one
  of the board's own sockets.
  ______________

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

Appears only after `usb reset`: yes / no. Delay that works: ______________

If the SSD never appears, record the `usb tree` and `dm tree` output and stop:
everything after this stage depends on it.

**Result:** ______________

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

**Result:** ______________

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

**Result:** ______________

---

## Gate 1 summary

| Step | Result |
|---|---|
| 0.1 SoC is H5 | |
| 1.1 / 1.1a U-Boot written (which one, which speed) | |
| 1.2 Boots from SPI flash | |
| 1.3 2 MiB flash detected (chip) | |
| 1.4 SSD seen (vendor:product, port, delay needed) | |
| 1.5 Built-in environment | |
| 1.6 Environment survives a power-cycle | |

---

## Stage 2: provisioning the SSD, and booting from it

Part 1 (this part) partitions and fills the SSD from the U-Boot prompt, over
the serial line and over the network, checks that wrong input writes nothing,
and updates U-Boot from the prompt. Part 2, the first boot from the SSD, is
added by a later task.

**Files.** Besides `u-boot-sunxi-with-spl.bin` (see "File" under "Before you
start"), this stage needs the root filesystem image, which
`bitbake devices-controller-image` builds; a build without it cannot run
this stage yet. Copy it out of the build and note its size:

```sh
cp -L build/tmp/deploy/images/orange-pi-zero-plus/devices-controller-image-orange-pi-zero-plus.squashfs .
stat -c %s devices-controller-image-orange-pi-zero-plus.squashfs
```

Image size (bytes): ______________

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

**Result:** ______________

### 2.2 Provision the SSD over the serial line

**Do.** The SSD must be the only USB storage device: no USB stick in any port.
picocom runs at 115200 as in "Serial console". At the prompt:

```
run provision_ssd
```

Then:

1. At `This erases the whole USB disk. Type ERASE to go on:`, type `ERASE`
   and press Enter.
2. At `## Switch baudrate to 1500000 bps and press ENTER ...`: `C-a C-b`,
   enter `1500000`, press Enter.
3. At `## Ready for binary (ymodem) download to 0x42000000 at 1500000 bps...`:
   `C-a C-s`, give the file name
   `devices-controller-image-orange-pi-zero-plus.squashfs`, and start a
   stopwatch as you press Enter.
4. When `sb` has finished and U-Boot says
   `## Switch baudrate to 115200 bps and press ESC ...`: stop the stopwatch,
   then `C-a C-b`, enter `115200`, press Esc.

U-Boot then checks the image, writes the partition table, the image into
both slots and zeros over the start of `data`, and saves the environment.

**Must see**

- `## Total Size      = 0x... = <n> Bytes`, with `<n>` equal to the image
  size you noted.
- `Writing GPT: success!`
- Three `usb write: device 0 block # ...` lines, each ending in
  `blocks written: OK`; the third has `count 32768` (16 MiB).
- `Saving Environment to SPIFlash... ` and, a few lines later, `OK`.

Then check the result:

```
part list usb 0
sqfsls usb 0:1 /boot
sqfsls usb 0:2 /boot
printenv devctl_slot upgrade_available bootcount
```

**Must see.** `part list` shows three partitions, `"rootfs_a"`,
`"rootfs_b"` and `"data"`; for the first two, End LBA minus Start LBA is
`0x5fffff` (3 GiB). Both `sqfsls` list `fitImage`. `printenv` shows
`devctl_slot=A`, `upgrade_available=0`, `bootcount=0`. Copy the three `guid:`
lines of `part list` into the result: a new partition table gets new ones.

If the transfer fails at 1500000 (`sb` reports errors, or U-Boot prints
`## Binary (ymodem) download aborted`), nothing was written. Type
`setenv devctl_baud 115200` and run `provision_ssd` again: U-Boot then does
not ask to switch speed, and the transfer runs at about 11 KB/s, roughly
1.5 minutes per MB of image (the network route in 2.3 is much faster).
provision_ssd saves the environment at its end, so this speed stays set
afterwards.

Transfer time (mm:ss): ______________ Speed used: ______________

**Result:** ______________ (partition GUIDs: ______________)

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
`part list usb 0` must still show the `guid:` lines you copied in 2.3, and
`printenv devctl_slot upgrade_available bootcount` must still show `A`, `0`,
`0`.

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
   and press Esc as U-Boot asks.

c. **Wrong file.** `run provision_ssd`, type `ERASE`, and send a file that is
   not a SquashFS image: the `.swu` update file if the build has one yet,
   otherwise `u-boot-sunxi-with-spl.bin`. Must see
   `Not a SquashFS image. Nothing was written.`

d. **Two USB drives.** Plug a USB stick into a free USB port, then
   `run provision_ssd`. Must see
   `More than one USB storage device: unplug all but the SSD. Nothing was written.`,
   and no `ERASE` question. Unplug the stick afterwards.

**Result:** a (`erase`) ______ a (`don't`) ______ b ______ c ______ d ______
GUIDs unchanged: ______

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

**Result:** ______________

### 2.6 The U-Boot update refuses a wrong file

**Do.** `run devctl_flash_uboot`, and send the `.squashfs` instead (the
transfer takes as long as in 2.2; the check comes after it).

**Must see.** `No Allwinner boot header: not a U-Boot image. Flash not changed.`
and no `SF:` or `bytes written` line. Then power-cycle and stop at the prompt:
U-Boot starts as before, with no `bad CRC` warning, and
`printenv devctl_slot` shows `devctl_slot=A`.

**Result:** ______________

---

## Gate 2 summary

| Step | Result |
|---|---|
| 2.1 This build's U-Boot, default environment saved | |
| 2.2 Provisioned over the serial line (transfer time, speed) | |
| 2.3 Provisioned over the network (TFTP speed) | |
| 2.4 Wrong word, cancelled transfer, wrong file, two drives: nothing written | |
| 2.5 U-Boot updated from the prompt, environment kept | |
| 2.6 U-Boot update refuses the `.squashfs` | |
