# Devices Controller: base firmware

Yocto firmware for an Orange Pi Zero Plus (Allwinner H5, 512 MB RAM, 2 MB SPI
NOR flash) fitted to the Orange Pi Zero NAS expansion board, with an mSATA SSD
that the SoC sees as a USB mass-storage device.

- U-Boot lives in the SPI flash. There is no SD card in normal use.
- The SSD holds two read-only SquashFS system slots (A and B) and one
  persistent `data` partition.
- Updates are SWUpdate files (`.swu`), signed, installed into the slot that is
  not running. U-Boot tries the new slot, and goes back to the old one if the
  new one does not come up.
- systemd is PID 1, userland is BusyBox, SSH is Dropbear, the `.local` name
  comes from Avahi. This is a development posture: the root password is empty
  until the device is claimed (see "First login").
- Yocto 6.0 "Wrynose", kernel linux-mainline 6.18, U-Boot 2026.01, built with
  kas in a container.

This repository is the base only: no application is in the image yet. A
sibling project (the template project, a vacuum-pump controller on another
board) supplied the design pattern; nothing it does is assumed to work here.

Design: `docs/superpowers/specs/2026-12-13-base-firmware-design.md`.
Plan: `docs/superpowers/plans/2026-12-13-base-firmware.md`.
Hardware acceptance runbook:
`docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md`.

## Build status

Every statement about the board here is one of three kinds: "the build checks
this", a result the runbook records (with its step), or "not yet verified on
hardware".

**Checked by `make test`, on the build host and on GitHub for every pull request
(no board needed):**

- shell tests for the slot helper (`devctl-slot`), the data-partition
  preparation (including the blank-versus-damaged decision), the pre-init, the
  SSH claim, the hostname script, the update command (`devctl-update`), the
  boot confirmation, the clock module's report (`clock-check`), and the U-Boot
  environment scripts (run under POSIX sh on a model of U-Boot, which is not
  U-Boot: a pass does not prove the board behaves the same);
- Python unit tests for the Wi-Fi credential parser;
- a layer lint (among other things: nothing under the signing-key directory is
  tracked by git).

**Checked by the build itself (the build fails if one is wrong):**

- U-Boot fits in 1.5 MiB; the U-Boot and kernel configuration symbols the
  design needs are present;
- in the kernel's device tree: the USB ports on the header, the SPI flash, the
  Wi-Fi controller and the clock module's bus are on, and the clock module is
  `rtc0`, the clock the kernel sets the time from; the CPU's speeds are 408, 648
  and 816 MHz, the kernel cannot change its voltage, and the 80 °C limit slows
  it down; 512 KiB of RAM are set aside for the kernel's messages;
- in the root file system: `/boot/fitImage` is a real file, not a link; the
  pre-init is the first program the kernel starts; `/data` exists as an empty
  mount point; the U-Boot environment tools have their flash layout and the
  default environment; both Wi-Fi drivers and the dongle's firmware are there, the
  built-in adapter's is set to load, to name the access point's interface `ap0` and
  to print nothing, level 0 (the options kmod will pass to it, with modprobe.d read
  as kmod reads it); the access point uses WPA2 on channel 1, and its address, DHCP
  server, DNS and NAT are configured; journald is the only log daemon, and its log goes to `/data`,
  500 MB at most; the kernel's kept messages are copied into it at every start;
  Dropbear is configured as an unclaimed device; the SquashFS
  is gzip-compressed; tmux, curl, rsync and nano are installed, nano is the
  editor of login shells and BusyBox has no vi, tmux has a UTF-8 locale, the
  terminal database has the serial console's, a PC terminal's and tmux's
  entries, a login shell on a terminal the database lacks gets
  `xterm-256color`, and curl has its CA bundle; the clock module's report is
  installed and enabled;
- the Wi-Fi credentials file (see below) is validated, and a placeholder
  network, which an image without it carries, is turned off;
- the update file is signed.

**Verified on the board: what the runbook records.** A successful build
proves nothing about the board. The owner runs the runbook (stages 0 to 5,
five gates); its results header and its gate summaries say what was run on
the board and what was seen. As of 2026-12-29: gate 1 is passed (stages 0
and 1). The runbook has entries for every step of stage 2 but 2.3
(provisioning over the network), for every step of stage 3 but 3.2 and 3.5
(Ethernet) and the optional 3.16, and for every step of stage 4 (updates); some of
them say what was not recorded.
Gates 2 and 3 are not passed yet. Of stage 5 (the clock module) 5.2 to 5.5 have
results, 5.2 without its meter readings.
A step without a result there is not verified, and a claim about the board in
any other document needs a runbook result.

## Prerequisites

On the PC that builds:

- Docker. Builds run only through `./scripts/kas-container` (vendored, kas
  5.5); do not run bitbake on the host.

On the PC at the bench (from the runbook, "Before you start"):

- `sunxi-tools` for `sunxi-fel`. Use a recent build: older packaged versions
  may not know the H5's SPI flash settings.
- `picocom`, the serial terminal.
- `lrzsz`, for Y-modem transfers. Its sender is `sb`; some distributions
  install it under another name, such as `lsb` or `lrzsz-sb` (Arch, Manjaro):
  use that name in the picocom command below, with `--ymodem` kept.
- Stage 2 over the network: a TFTP server (the runbook uses `dnsmasq`).
- Stage 3: an SSH client, and a way to resolve `.local` names (Avahi with
  `nss-mdns`, systemd-resolved with mDNS on, or macOS/Windows built in).
- A 3.3 V USB-serial adapter on the 3-pin UART header (115200 8N1), and a
  micro-USB cable to the board (power and FEL).

The first build takes one to several hours. Downloads and shared state go to
`downloads/` and `sstate-cache/`, which `make clean` keeps.

## Build

```sh
make test        # host tests and layer lint
make dump        # fetch and parse the layers, print the resolved configuration
make build       # generates the signing key if missing, runs make test, builds
make clean       # removes build/ only
```

Without the `make` wrapper, the same build, one command:

```sh
DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c 'bitbake devices-controller-image devices-controller-update'
```

(`make build` runs `kas-container build`, which builds the two targets listed
in `kas/devices-controller.yml`.) The two variables matter: without them the
downloads and the build cache land inside `build/`.

### Wi-Fi credentials

Before building, create
`meta-devices-controller/recipes-connectivity/devctl-network/files/wifi-credentials.env`
from the `.example` next to it, and fill in:

| Value | What it is |
|---|---|
| `WIFI_SSID`, `WIFI_PSK` | the home network the board joins |
| `AP_SSID`, `AP_PSK` | the network the board itself offers (see "The two Wi-Fi networks"): a new name and a new password, not the home network's |
| `WIFI_COUNTRY` | the two-letter country, for both |

The file is git-ignored, but its values do not stay on your machine: the names and
passphrases are written in clear into `wpa_supplicant-home0.conf` and
`wpa_supplicant-ap0.conf` in `/etc/wpa_supplicant`, so they are inside the image
(`.squashfs`) and the update file (`.swu`), and they remain in `build/` and
`sstate-cache/`. Treat those files and directories as secret: do not hand an
image or update file built with your credentials to anyone else.

One board per file: two boards built with the same `AP_SSID` offer the same network,
and a device could join either.

The build stops, naming the field, when the name is longer than 32 bytes, when
the password is shorter than 8 or longer than 63 bytes, or when either holds a
double quote or a control character. It also stops when a name is given without its
password or the other way round, and when both networks have the same name. Spaces
around a value are stripped; a line that starts with `export` is not read. For a
network that is not in the file, or without the file, the image gets a placeholder
(`CHANGE_ME`) that is turned off (`disabled=1`) and the build prints a warning: the
board then joins no Wi-Fi network, or offers no access point.

### Signing key

`make build` creates a development signing key once
(`scripts/gen-dev-keys.sh`) under `meta-devices-controller/files/keys/`. The
directory is git-ignored; the private key never leaves the build machine. The
image carries the public key. An image built with a new key rejects update
files signed with the old one.

## Outputs

In `build/tmp/deploy/images/orange-pi-zero-plus/`:

| File | What it is |
|---|---|
| `u-boot-sunxi-with-spl.bin` | SPL, Trusted Firmware and U-Boot, with U-Boot's built-in environment. Goes into the SPI flash. At most 1.5 MiB (1572864 bytes). |
| `devices-controller-image-orange-pi-zero-plus.squashfs` | The root file system, gzip SquashFS, including `/boot/fitImage` (kernel and device tree). Provisioning writes it into both slots. |
| `devices-controller-update-orange-pi-zero-plus.swu` | The signed SWUpdate file: the same SquashFS and a description for both slots. Installs into the slot that is not running. |

The deploy names are links: copy with `cp -L`.

## Storage map

SPI NOR flash (2 MB):

| Offset | Size | Contents |
|---|---|---|
| `0x000000` | 1.5 MiB | SPL + Trusted Firmware + U-Boot (`u-boot-sunxi-with-spl.bin`) |
| `0x180000` | 16 KiB | U-Boot environment |
| `0x190000` | 16 KiB | U-Boot environment, redundant copy |
| rest | | unused |

SSD (GPT):

| # | GPT name | Size | Contents |
|---|---|---|---|
| 1 | `rootfs_a` | 3 GiB | SquashFS, slot A, read-only |
| 2 | `rootfs_b` | 3 GiB | SquashFS, slot B, read-only |
| 3 | `data` | rest of the disk | ext4, persistent |

The first partition starts at 1 MiB, so each of the three starts on a 1 MiB
boundary.

Partitions are found by GPT name or partition UUID, never by device node. On
the SSD, `/data` holds the upper layers of the writable `/etc` and `/root`
overlays, the SSH host keys and the claimed key, the hostname, and the
update files you copy to the board. The log is there too (see "Reading the
log"); the rest of `/var/log` is in RAM. The environment variables U-Boot keeps
in flash are `devctl_slot` (`A` or `B`), `upgrade_available`, `bootcount` and
`bootlimit` (3). A normal boot writes nothing to the flash (runbook 4.1: PASS, the
flash's checksum the same after three boots).

## Flashing U-Boot

The flash starts empty or holds an earlier U-Boot. The runbook has the full
steps and what each must show; this is the outline.

1. Confirm the SoC first (runbook stage 0): put the board in FEL mode (with
   nothing in the SPI flash and no SD card it enters FEL by itself; otherwise
   boot an SD card carrying sunxi-tools' `fel-sdboot.sunxi`, runbook 0.1), then

   ```sh
   sunxi-fel version
   ```

   It must name the SoC as `H5`. If it says anything else, stop: the design is
   for another board.

2. Write U-Boot into the flash over FEL (runbook 1.1):

   ```sh
   sunxi-fel -p spiflash-write 0 u-boot-sunxi-with-spl.bin; echo "exit=$?"
   ```

3. If that fails, runbook 1.1a starts U-Boot in RAM with
   `sunxi-fel uboot u-boot-sunxi-with-spl.bin` and writes the flash from its
   prompt with `run devctl_flash_uboot` (Y-modem at 1.5 Mbaud). That command
   writes only if the file carries the Allwinner boot header and fits the
   1.5 MiB area, and never touches the environment area.

4. Remove the SD card, power-cycle, press a key at the countdown. U-Boot from
   the flash shows `Trying to boot from sunxi SPI`, and on this first boot a
   `bad CRC, using default environment` warning (runbook 1.2 to 1.6).

Keep the SD card out of the slot during normal use: with both environment
copies in the flash invalid, this U-Boot loads the environment from a card that
carries a `uboot.env` file and then saves there.

Once the SSD is provisioned, U-Boot itself can write a new U-Boot into the
flash (`run devctl_flash_uboot`, runbook 2.5), and refuses a file that is not a
U-Boot image (runbook 2.6).

### Resetting the U-Boot environment after a U-Boot update

U-Boot's built-in environment is
`meta-devices-controller/recipes-bsp/u-boot/files/orange-pi-zero-plus/devctl-uboot.env`.
After any change to it: reflash U-Boot to the SPI flash, then, at the U-Boot
prompt:

```
env default -a
saveenv
saveenv
```

(Two `saveenv`: the two copies take turns, runbook 1.6.) `env default -a`
also sets the slot back to `A` and ends an update on trial, so do this with
no update on trial. If slot B was running (`devctl.slot=B` in
`/proc/cmdline` before you reflashed, or `devctl_slot=B` from
`printenv devctl_slot` at the prompt before `env default -a`), type
`setenv devctl_slot B` after `env default -a` and before the first
`saveenv`; otherwise the board starts whatever slot A holds, possibly an
older image. The reset is needed for two reasons:

- an environment already saved in the flash shadows the new built-in scripts,
  so the new U-Boot would go on running the old ones;
- the image carries a copy of the defaults (`/etc/u-boot-initial-env`) that
  SWUpdate and `fw_setenv` write to a blank or erased environment. An image
  built from a changed environment file, on a board whose U-Boot was not
  reflashed, can save an environment that does not match the U-Boot in the
  flash.

## Provisioning the SSD

A blank SSD is provisioned once from the U-Boot prompt. U-Boot receives the
root file system image, writes the partition table, the image into both slots,
clears the start of `data`, and saves the environment. Linux formats `data` on
the first boot, and only if it holds no recognisable filesystem. The SSD must
be the only USB storage device attached, and U-Boot must be running from the
SPI flash, not started over FEL. Stop at the prompt at every power-cycle:
press a key at the 2-second countdown, or U-Boot boots from the SSD.

Both routes erase the whole disk and ask you to type `ERASE` first
(runbook 2.2 to 2.4).

**Over the serial line** (runbook 2.2). picocom at 115200, as in the runbook:

```sh
picocom -b 115200 --send-cmd 'sb --ymodem -k -vv' /dev/ttyUSB0
```

`--ymodem` matters whenever the sender is not called `sb`: it picks its
protocol from its name and otherwise starts as a Z-modem sender. The PC then
reports `Transfer complete`, but U-Boot prints `Timed out` and
`## Binary (ymodem) download aborted`. `-k` sends 1 KiB blocks instead of
128-byte ones.

At the U-Boot prompt:

```
run provision_ssd
```

and follow the prompts: switch picocom to 1500000 baud when asked, send
`devices-controller-image-orange-pi-zero-plus.squashfs` with `C-a C-s`, switch
back to 115200. If the transfer fails at 1500000, nothing was written; set
`setenv devctl_baud 115200` and run it again. On the board (runbook 2.2) the
image went over at 500000 baud in about 16 minutes (the sender's figure,
about 47 KB/s; not timed with a stopwatch). At 115200
baud the runbook estimates about 11 KB/s, roughly 1.5 minutes per MB of
image; at 1500000 it gives no estimate. Neither speed has been timed on the
board.

**Over the network** (runbook 2.3). The PC serves the image by TFTP (the
runbook's `dnsmasq` command line), the board gets an address by DHCP:

```
setenv serverip <pc-address>
run provision_ssd_net
```

Wrong input writes nothing: a wrong confirmation word, a cancelled transfer, a
file that is not a SquashFS image, or two USB drives (runbook 2.4: PASS for
all four). After a cancelled transfer U-Boot did not answer Esc until the
board was power-cycled.

## First login and the SSH claim

The board's name is `devices-controller-<id>.local`, where `<id>` is the last
six hex digits of the on-SoC Ethernet address in lower case (runbook 3.1).
Address and name come by DHCP and mDNS.

The root password is empty until the device is claimed. The first SSH login:

```sh
ssh root@devices-controller-<id>.local
```

generates a key pair on the device, prints the private key once (copy it into
a file right away and `chmod 600` it), installs the public key, and turns
password login off. The claim is complete only when the line
`Password login is now disabled for this device.` follows the key. If it does
not appear, runbook 3.9 says how to read what the device reports. Logging in
on the serial console does not claim.

A lost key is recovered from the serial console: remove
`/root/.ssh/authorized_keys` and the ` -s` in `DROPBEAR_EXTRA_ARGS` in
`/etc/default/dropbear`, then log in again over SSH, which claims again with a
new key (runbook 3.17).

On a degraded boot (`/data` not mounted) SSH is refused and the serial console
works (runbook 3.18, below).

On the board (runbook stage 3): the name (3.1, 3.13), the serial console not
claiming (3.8), password login refused after the claim (3.10) and the
degraded boot (3.18) are PASS. The device was claimed (3.9), but the claim's
own output, the confirming line included, was not recorded, nor were the
logins of 3.11 and 3.12. Lost-key recovery (3.17): the old key is refused, the
new one works. Ethernet (3.2, 3.5) has not been run.

### Tools on the board

Besides BusyBox's commands the image has `tmux` (a session that outlives a
dropped SSH connection: `tmux new -s work`, leave it with `Ctrl-b d`, come
back with `tmux attach -t work`), `nano`, the only editor (BusyBox is built
without `vi`; `EDITOR` and `VISUAL` name `nano` in login shells), `curl` and
`rsync`. nano and tmux need the terminal's entry in the terminal database.
The image has the common ones: `vt220` (the serial console's), `xterm-256color`
and `screen` (inside tmux). On a terminal whose own name it lacks, such as
kitty's `xterm-kitty` or Ghostty's `xterm-ghostty`, a login shell gets
`TERM=xterm-256color`, which those terminals emulate. Copying files to the
board with rsync over SSH, from the PC:

```sh
rsync -av -e "ssh -i devctl-<id>-id_ed25519" <files> root@devices-controller-<id>.local:/data/
```

The root file system is read-only and there is no package manager: a tool
comes with the image, and another one needs a new image and an update. On
the board: runbook 3.20.

## Updating, and how rollback works

Build the update file, then copy it to the board's `/data` first. The board
has no SFTP server (Dropbear only), and OpenSSH's `scp` uses SFTP unless told
otherwise, so `scp` needs the `-O` option (the old SCP protocol); runbook
stage 4, "Before you start" step 6, has the exact command and a fallback
through `ssh`. Then on the board, over SSH or the serial console, as root:

```
devctl-update /data/update.swu
```

The command checks the signature and the board name, installs into the slot
that is not running (never the running one), and refuses while a previous
update is still on trial. When the environment names the new slot it prints
`Installed to slot X. Reboot to try it.` Every refusal prints one line that
starts with `devctl-update:`, writes nothing, and exits with status 2. Reboot
to try the new slot.

On the trial boot, `devctl-confirm-boot.service` confirms the slot once the
system is up (`multi-user.target` reached) and `/data` is mounted. Until then
U-Boot counts every start. When the count passes `bootlimit` (3), or when the
new slot cannot be loaded at all, U-Boot switches back to the old slot,
clears the trial, and boots it. A degraded boot never confirms a trial: when
the slot on trial starts without `/data`, the confirmation says so on the
console and restarts the board, so that U-Boot counts the starts without
anyone there (SSH is off in a degraded boot); after three such starts U-Boot
returns to the old slot. So an update that breaks `/data` rolls back by
itself. U-Boot is never updated by an update file.

Updates are runbook stage 4 (4.1 to 4.14), run on the board from 2026-12-19 to
2026-12-23. PASS there:

- a normal boot writes nothing to the flash (4.1); an update installs into the
  other slot and is confirmed after its trial (4.2);
- refused: a second update before the reboot (4.5), a file signed with another
  key and a file with one byte changed (4.6);
- back to the old slot by itself: from a slot that cannot be loaded (4.8), from
  a system that panics at every start (4.9) and from a trial without `/data`
  (4.12);
- after a power cut during the write the old slot starts, and the next update
  works (4.10); an update works with the U-Boot environment erased (4.11).

The runbook's gate 4 summary has the other steps (4.3, 4.4, 4.7, 4.13 and 4.14)
and says what was not recorded.

## The two Wi-Fi networks

On the board: runbook 3.23 to 3.26, and 4.15 for the way back to the older slot
(2026-12-29, the results are there). The reasons for this arrangement, and what was
tried before, are in the design,
`docs/superpowers/specs/2026-12-29-wifi-access-point-design.md`.

| | `home0` | `ap0` |
|---|---|---|
| Adapter | a USB dongle with the chip MT7601 | the built-in one |
| What it does | joins the home network | is the board's own access point |
| Network and password | `WIFI_SSID`, `WIFI_PSK` | `AP_SSID`, `AP_PSK` |
| The board's address | from the home router | `192.168.77.1` |
| Channel | the router's | 1 |

Both are 2.4 GHz only. Set the router to a fixed channel far from 1, such as 11: on
"automatic" it can move next to the board's, and on the bench it did when it was
switched off and on.

**A device on the access point** (a sensor, a phone) gets an address from
`192.168.77.100` to `.199`; `.2` to `.99` are free for devices with a fixed one. It
reaches the board by `192.168.77.1` or `devices-controller-<id>.local`, and through
the board the home network and the internet (NAT, IPv4 only). Devices on the home
network do not reach it. The home network must not use `192.168.77.0/24` itself.
Everyone who knows the access point's password reaches the board's SSH; before the
claim that needs no password, and the first login claims the board.

**The board** is reached over both networks by its `.local` name. The access point
does not need the home network: it is the way in when the router is off or the dongle
is missing.

**The dongle.** Plug it straight into the board, any USB port; one of this kind only.
It can be pulled out and put back while the board runs. Without it the board has no
home connection, unless an Ethernet cable is in: no NTP, no internet for the devices.
The built-in adapter does not take over. The board starts and offers its access point
all the same.

**Coming from an image before this one.** Plug the dongle in before the restart into
the new image. The router gives the board a new address, because the dongle has another
hardware address; the name stays. A home network or password changed on the board with
`wpa_cli` was saved in the file of `wlan0` and is not taken over: set it in the
credentials file, or again with `wpa_cli -i home0`. The older image in the other slot
goes on using the built-in adapter for the home network.

## Clock module (TinyRTC)

The board's own clock has no battery. A TinyRTC module (DS1307 clock chip with
a CR2032 cell) on the 26-pin header keeps the time while the power is off, so
that the board has the right time without a network. The kernel sets the system
time from the module at startup, before any service runs; with a network, NTP
corrects the system time and the kernel writes it back to the module about
every 11 minutes. Design:
`docs/superpowers/specs/2026-12-25-tinyrtc-clock-design.md`.

The module works at 5 V and the H5's pins allow 3.6 V at most, so **change the
module before it touches the board**:

- remove **R5** (marked `201`, next to D1): it charges the cell, and a CR2032
  must not be charged. Fit a new CR2032 if the module was ever powered with
  the present one in it, and never a rechargeable LIR2032: its voltage is too
  high for the clock chip;
- remove **R2 and R3** (both marked `332`, at the bottom edge): they pull SDA
  and SCL up to 5 V. R1 and R8 are marked `332` too and stay;
- bridge **R6** (marked `514`, left of D1 when `Tiny RTC` is at the top): with
  R4 it lowers the cell's voltage at the clock chip almost to the chip's
  minimum. R4 (marked `155`, right below R6) stays.

| Module | Board, 26-pin header |
|---|---|
| VCC | pin 4 (5 V) |
| GND | pin 6 (GND) |
| SDA | pin 3, and a 4.7 kΩ resistor from pin 3 to pin 1 (3.3 V) |
| SCL | pin 5, and a 4.7 kΩ resistor from pin 5 to pin 1 (3.3 V) |
| SQ, DS, BAT | not connected |

SQ and DS carry 5 V on the module: they must never touch the header, and 5 V
(pins 2 and 4) is right beside pins 1 and 3. Solder, connect and disconnect
only with the power off, and do it by runbook steps 5.1 and 5.2: they find
pin 1, and check the header and the module each alone before the two meet.

One line per boot says what the module did:

```
journalctl -b -u devctl-clock-check
```

| The line says | Meaning |
|---|---|
| `the clock module set the system time: <date>` | the kernel took the time from the module; `<date>` is UTC. The line cannot tell whether the module's clock stood still for a while (see "Known limits") |
| `no clock module found` | nothing answers at the module's address: the module, a wire or its power |
| `has lost its time` | the clock had stopped: the cell is empty or was removed, or the module was never set. NTP sets it; if it comes back after a power-off, change the cell |
| `gives <date>, before this firmware existed` | the same, with the clock running from its reset date |
| `but the kernel did not set the system time from it` | the module has a good date, but reading it at startup failed: look at the wires, and at `dmesg` |

Every line but the first is a warning. The board also runs without the module:
nothing fails, and the time is right once NTP has answered. An update is
confirmed with or without it.

The module's EEPROM is not used: at 5 V it needs a higher signal level than
the board's 3.3 V.

The build checks the driver, the device tree and the report. On the board, the
first start found the module, NTP set it, and after about two hours without
power the board had the right time with no network (runbook 5.2 to 5.4,
2026-12-26). After 21 hours without power it was 0.44 s slow (5.5, not an exact
rate). Starts without the module or its cell have no result yet (5.6 and 5.7).

## Recovery

- **Degraded boot.** If `/data` cannot be mounted (after an automatic `e2fsck -p`
  repair), the boot goes on without it: nothing persists, SSH is off, a trial
  update is not confirmed (the board then restarts by itself until U-Boot
  returns to the old slot), and the console says
  `DEVCTL: /data is not available - DEGRADED BOOT ...`. A damaged filesystem is
  never reformatted automatically. Repair it by hand from the serial console,
  or re-provision.
- **Serial console.** 115200 8N1 on the 3-pin UART header. The development
  image has no root password: type `root` at the login prompt.
- **Re-provision.** Provision the SSD again as above. Re-provisioning gives a
  fresh, empty `data`, so the device is unclaimed afterwards (the PC will warn
  about a changed host key: `ssh-keygen -R devices-controller-<id>.local`).
- **U-Boot prompt.** Press a key at the countdown. If the slot that U-Boot
  selected cannot be loaded, it tries the other one; if neither can, it stops
  at the prompt.

### Reading the log

The log is systemd's journal, in binary files under `/data/log/journal`, shared by
both slots. It survives a normal and a sudden restart (runbook 3.22), of a sudden one
without about the last minute. It is meant to survive an update too (not yet
verified on hardware). `journalctl` reads it:

```sh
journalctl --list-boots             # the starts the log still has
journalctl -b                       # this start
journalctl -b -1 -e                 # the end of the start before
journalctl -b -1 -u wpa_supplicant@home0
journalctl -b -1 > /tmp/log.txt     # as text
```

Without `-b` it shows every start it has. It keeps at most 500 MB and leaves 5% of
`/data` free (4 GB at most); the oldest files are deleted first. In a degraded boot
the log is in RAM, as `/data` is not there. The settings are in
`recipes-core/devctl-journal/files/`.

### After a crash, a freeze or a restart you cannot explain

When the kernel crashes or stops, the program that writes the log stops with it. So
the kernel also writes its messages to 512 KiB of RAM that keep their content over a
restart, and the next start copies them into the log (runbook 3.27: a normal restart, a
crash and a freeze):

```sh
journalctl -t systemd-pstore        # the starts that found kept messages
journalctl -b -t systemd-pstore -o cat --output-fields=FILE | less
                                    # the messages this start found
```

- The messages are in the log of the start *after* the crash, with that start's time.
- Every restart leaves them, a normal one too: those end with
  `reboot: Restarting system`.
- A `dmesg-ramoops-0` beside `console-ramoops-0` means that the kernel noticed the
  crash itself. If it froze, there is only the second.
- The last line, `ECC: No errors detected`, is not the kernel's: it says that the RAM kept
  the messages without a wrong byte.
- If the start they come from had copied messages itself, they begin a few seconds into
  it. The copying empties the RAM, and with it what the running start has written so
  far; those lines are in that start's own log (`journalctl -k -b -1`). So a second
  crash in about the first minute of a start can cost the messages of both.
- If a start found none, the RAM had lost them. That points to the power, unless the
  board was switched off. After the other slot's older image ran, which does not know
  this RAM, they can also be missing, damaged or from an earlier start.

## Known limits

- U-Boot assumes one provisioned disk. A second USB drive is meant not to
  change which disk boots (runbook 2.14), but a second disk that was
  provisioned too is not a supported setup.
- There is no watchdog between U-Boot and systemd: a hang before systemd
  starts is not reset by a watchdog. From systemd on, the SoC's watchdog is fed
  by systemd; the longest period on this SoC is 16 s. The kernel restarts 10 s
  after a panic.
- The CPU runs at 816 MHz at most, although the H5 can go faster: that needs a
  higher CPU voltage, and how this board switches it is not confirmed. At 80 °C
  the kernel slows the CPU down, to 408 MHz if needed (runbook 3.21, with a
  simulated temperature). At 100 °C it shuts the system down; that is from the
  kernel's source, no runbook step tests it.
- Development keys and an empty root password until the device is claimed. The
  signing key is generated on the build machine (`make keys`).
- The access point takes 15 devices at most, sensors and phones together. Two
  at a time have been tried (runbook 3.26), not more.
- A request *to* a device that dozes to save power can take about 3 seconds; what
  the device sends by itself should hardly be held up.
- While the access point is busy the home connection is slow: typically 4 Mbit/s in
  the trial, and 3.8 to 10.1 Mbit/s for each of two downloads in runbook 3.26.
- A new image is confirmed without a look at the Wi-Fi: with a wrong password in it,
  the board stays on it. The access point, or the serial console, is the way in.
- The built-in Wi-Fi driver prints nothing, not even its errors: every level that keeps
  its errors also prints the whole connection, which came out on the serial
  console. While looking for a Wi-Fi fault, as root:
  `echo 4 > /sys/module/8189fs/parameters/rtw_drv_log_level`, then `dmesg`;
  the level holds until the next start.
- What the kernel says when it crashes comes into the log at the next start only
  (see "After a crash, a freeze or a restart you cannot explain"), and not after a
  power cut, which can also cost the log its last minute. What programs wrote to the
  log in the last minute before a crash is lost, and so is all they wrote if it comes
  in about the first 15 seconds of a start.
- `/etc` changes live in one overlay on `/data`, shared by both slots. A file
  changed on the device shadows the same file of a newer image.
- SWUpdate does not ask the disk to flush its cache before it switches the
  slot. A power cut right after an install can leave a damaged new slot, which
  U-Boot's roll-back covers (runbook 4.10 checks the power cut during the
  write).
- With no network the clock module drifts: about 50 s a month with a typical
  20 ppm crystal (a calculation, not a measurement), more when the temperature
  varies. If the module fails, the H5's own clock is not used in its place,
  even after a restart without a power cut.
- A clock module whose cell is nearly empty can give a time that is behind,
  and the boot log then still says that the module set the time: the DS1307
  marks a clock that was reset, not one that stood still and went on. With a
  network NTP corrects it; without one, compare the date after a long
  power-off, and change the cell when it is behind.
- Everything about the board's behaviour rests on the runbook, which has been
  run only in part (see "Build status").

## Licence

MIT, see `LICENSE`. Two parts come from other projects:

- `scripts/kas-container` is from kas (Siemens AG), under the MIT notice at its
  top;
- the patches in `meta-devices-controller/recipes-kernel/linux/files/` change a
  file of the Linux kernel and are under that file's licence (GPL-2.0+ or MIT).

The licence covers this repository, not a built image: U-Boot, the kernel, the
Wi-Fi driver and the packages in an image keep their own licences.
