# Devices Controller base firmware: hardware acceptance runbook

The owner runs this on the real Orange Pi Zero Plus at the bench. Run the
stages in order; each one needs the previous one to have passed. If a step does
not show what it must, stop there, write down what you saw (copy the console
output), and take it back to the builder.

Nothing in this runbook has been run on the board yet. "Must see" says what the
design expects; "Result" is for what you actually saw.

Related: spec `docs/superpowers/specs/2026-12-13-base-firmware-design.md`
(sections 8.2, 8.4, 8.5 and 9), plan `docs/superpowers/plans/2026-12-13-base-firmware.md`.

| Stage | Proves | Hardware gate |
|---|---|---|
| 0 | The SoC is an H5 | 1 |
| 1 | U-Boot boots from SPI flash and sees the SSD | 1 |
| 2 | U-Boot provisions the SSD (part 1) and the board boots from it (part 2) | 2 |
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

**Result:** ______________ (`/proc/cmdline`: ______________;
failed units: ______________)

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

**Result:** name ______________ size ______________ erasesize ______________
fw_printenv ______________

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
battery-backed clock, so the date itself may be wrong). Write them down:
2.10 looks for them.

**Result:** ______________ (times written: ______________)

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

**Result:** ______________ (e2fsck exit code: ______)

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
  the ID you recorded in 1.4. ______________ : ______________
- Whether it uses UAS: an entry such as `1-1:1.0` under `drivers/uas/`, and
  `scsi host0: uas` in the log, mean yes; an entry under
  `drivers/usb-storage/` and `scsi host0: usb-storage` mean no.
  UAS: yes / no
- Any `error`, `reset` or `I/O error` line about the disk: copy it.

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

**Result:** ______________ (quirk set: no / yes, value: ______________)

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

**Result:** ______________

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

**Result:** ______________ (e2fsck exit code: ______; recovered: yes / no)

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

**Result:** ______________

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

**Result:** temperatures at rest ______________ after 30 minutes
______________ ; `uptime` ______________ ; errors ______________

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
| 2.7 First boot: `data` created, login, `/data`, `/etc`, `/root` mounted (failed units) | |
| 2.8 mtd0 size and erasesize, `fw_printenv` | |
| 2.9 Root read-only; `/data`, `/etc`, `/root` writable | |
| 2.10 Second boot: nothing formatted, files kept | |
| 2.11 USB bridge ID, UAS yes/no, quirk needed | |
| 2.12 Re-provisioning empties `/data` | |
| 2.13 Damaged `data`: degraded boot, nothing formatted, login works; recovered | |
| 2.14 Second USB drive: same boot disk | |
| 2.15 30 minutes under load: no restart (temperatures) | |
