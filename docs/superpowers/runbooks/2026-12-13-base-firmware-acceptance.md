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
| 2 to 4 | (added by later tasks) | 2 to 4 |

---

## Before you start

**Host tools**

- `sunxi-tools`, for `sunxi-fel`. Use a recent build: older packaged versions
  may not know the H5's SPI flash settings.
- `picocom`, the serial terminal.
- `lrzsz`, for Y-modem transfers (`sb`; some distributions install it under
  another name, such as `lsb` or `lrzsz-sb`. Use the name yours has in the
  commands below).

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
4. At the prompt, receive the file at 1.5 Mbaud:

   ```
   loady 0x42000000 1500000
   ```

   When U-Boot says to switch to 1500000 bps and press ENTER: `C-a C-b`,
   enter `1500000`, then press Enter. Then `C-a C-s` and give the file name
   `u-boot-sunxi-with-spl.bin`. When the transfer ends and U-Boot says to
   switch back to 115200 bps and press ESC: `C-a C-b`, enter `115200`, then
   press Esc.
5. Write it into SPI flash:

   ```
   sf probe
   sf update 0x42000000 0 ${filesize}
   ```

**Must see.** `loady` reports a total size equal to the file size you noted
under "File". `sf update` reports the bytes written and no error.

**Do not** run `saveenv` in a U-Boot started over FEL. Write the flash only.

If the transfer fails at 1500000, repeat step 4 with
`loady 0x42000000 115200` (no speed switching; it takes longer).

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
