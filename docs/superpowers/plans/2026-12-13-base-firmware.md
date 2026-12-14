# Devices Controller Base Firmware Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Yocto Wrynose firmware for the Orange Pi Zero Plus (H5) on the NAS expansion board that boots U-Boot from SPI NOR, runs a read-only A/B SquashFS root from the mSATA SSD, and updates itself with SWUpdate with automatic rollback.

**Architecture:** One own layer (`meta-devices-controller`) on top of pinned upstream layers, built with kas inside a container. U-Boot in SPI flash owns slot selection, rollback and SSD provisioning through a built-in environment; Linux owns `/data` preparation, overlays, networking and the SWUpdate wrapper. Every piece of logic that can run without the board is a small shell or Python file with host-run tests; everything else is checked by build-time assertions and then by an owner-run hardware runbook.

**Tech Stack:** Yocto 6.0 Wrynose, kas 5.5 (`kas-container`, Docker), U-Boot 2026.01 + Trusted Firmware-A, linux-mainline 6.18.x (meta-sunxi), systemd, BusyBox, Dropbear, Avahi, SWUpdate, libubootenv, POSIX sh, Python 3 `unittest`.

**Spec:** `docs/superpowers/specs/2026-12-13-base-firmware-design.md` — read it first; section numbers below (§) refer to it.

## Global Constraints

- Yocto release: **Wrynose**. Every layer on branch `wrynose`, bitbake on branch `2.18`, each pinned to a commit in `kas/devices-controller.lock.yml`.
- Names: layer `meta-devices-controller`, distro `devctl`, machine `orange-pi-zero-plus`, recipe/script prefix `devctl-`, image `devices-controller-image`, update `devices-controller-update`.
- Build outputs, exact names: `u-boot-sunxi-with-spl.bin`, `devices-controller-image-orange-pi-zero-plus.squashfs`, `devices-controller-update-orange-pi-zero-plus.swu`.
- SPI NOR (2 MB): U-Boot image at `0x000000`, at most **1.5 MiB (1572864 bytes)**; environment at `0x180000`, redundant copy at `0x190000`, size `0x4000`, sector `0x1000`.
- SSD GPT: `rootfs_a` 3 GiB, `rootfs_b` 3 GiB, `data` rest of disk.
- U-Boot environment variables: `devctl_slot` (`A`/`B`), `upgrade_available`, `bootcount`, `bootlimit=3`. Kernel argument: `devctl.slot=A` or `devctl.slot=B`.
- Never a fixed disk node (`/dev/sdX`). Partitions are found by GPT name or partition UUID.
- No SPI flash write on a normal boot. Updates never touch U-Boot and never write the running slot.
- No initramfs. Everything needed to reach a USB disk is built into the kernel. `rootwait` on the command line.
- SquashFS compressed with gzip.
- No edits inside upstream layers. No secrets in git (signing keys, Wi-Fi credentials).
- Builds run only through `scripts/kas-container`. Never run bitbake on the host.
- Kernel device-tree changes are patches generated with `git format-patch` from the real source tree, never hand-written.
- systemd is PID 1; userland is BusyBox. Development posture (empty root password until claimed).
- A successful build proves nothing about the board. Never report hardware behaviour as verified; the owner runs the runbook.

## Review Focus

1. **A Wi-Fi password or network name containing a double quote, or a password shorter than 8 or longer than 63 characters**, in `wifi-credentials.env`: the build must stop with a clear message, not ship a file that silently never associates. Pinned by Task 8 tests.
2. **Running the update command while a previous update is still on trial**: it must refuse. Otherwise it overwrites the only known-good slot. Pinned by Task 12 tests.
3. **The SPI environment is blank or unreadable when an update is installed** (never saved, or erased): the result must never be a saved environment without `bootcmd`, which would leave U-Boot at a prompt. Either the complete default environment is written along with the change, or the updater refuses. Pinned by Task 11's image check (the defaults file `/etc/u-boot-initial-env` is in the image) and Task 12's test (refuses when `bootcmd` cannot be read).
4. **A wrong or broken file sent during provisioning or a U-Boot update** (aborted Y-modem, the `.swu` instead of the `.squashfs`, an oversized file): nothing may be written, the disk must not be marked ready, and the environment area must stay untouched. Pinned by Task 3's static test (guards come before any write) and by a runbook step.
5. **A second disk that carries partitions named `rootfs_a`, `rootfs_b` or `data`**: Linux must use the partitions on the disk it booted from, never the other disk's. Pinned by Task 5 tests.

---

## Working rules for every task

**Commands.** `KAS` below stands for this command, written out in full each time (zsh does not split a `$KAS` variable into words):

```
DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c '<command>'
```

Example: `$KAS 'bitbake u-boot'` is that line with `bitbake u-boot` as the command. The two variables are required: without them downloads and the shared build cache land inside `build/`, `make build` rebuilds everything, and `make clean` deletes them. Deployed files land in `build/tmp/deploy/images/orange-pi-zero-plus/` (called `$DEPLOY`). The first build compiles a toolchain and takes one to several hours.

**Host tests.** `make test` runs every `meta-devices-controller/**/tests/test-*.sh`, the Python unit tests under `meta-devices-controller/lib`, and `scripts/lint-layer.sh`. Shell tests follow the template's pattern: `set -eu`, a temp dir, a `check <description> <expected> <actual>` helper, stub executables on `PATH` that log each call, and environment-variable seams for every path the script touches. Model: `../vacuum_pump_controller/meta-vacuum-pump/recipes-core/vpc-data-resize/tests/test-grow-data-partition.sh`. Scripts target BusyBox `ash`: POSIX sh only.

**Porting from the template** (`../vacuum_pump_controller/meta-vacuum-pump`, called `$TPL`). "Port" means: copy the file, rename `vpc`→`devctl`, `VPC_`→`DEVCTL_`, "Vacuum Pump Controller"→"Devices Controller", replace `${WORKDIR}/<file>` with `${UNPACKDIR}/<file>`, and change nothing else unless the task says so. The template targets another board on an older Yocto; nothing board-level in it is proven here.

**Build-time assertions are the tests for configuration.** Where a task says "assert", the check is added first, the build is run to see it fail, then the change that satisfies it is added.

**Commits.** One commit per task at minimum, message `<type>: <what>`.

## File map

```
.gitignore  Makefile  README.md  CLAUDE.md
kas/devices-controller.yml            layers, machine, distro, targets
kas/devices-controller.lock.yml       generated commit pins
scripts/kas-container                 vendored, version 5.5
scripts/gen-dev-keys.sh               development signing key
scripts/run-tests.sh  scripts/lint-layer.sh
docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md
meta-devices-controller/
  conf/layer.conf  conf/distro/devctl.conf  conf/machine/orange-pi-zero-plus.conf
  classes/devctl-config-assert.bbclass      fail the build on a missing config symbol
  classes/devctl-image-checks.bbclass       fail the build on a bad root filesystem
  files/devctl-preinit.sh.in                runs before systemd: /data, /etc overlay
  files/keys/                               gitignored
  lib/devctl/wificreds.py                   Wi-Fi credential parsing and validation
  recipes-bsp/u-boot/                       config, device-tree addition, environment
  recipes-kernel/linux/                     config fragment, USB-port patch
  recipes-kernel/rtl8189fs/                 Wi-Fi driver
  recipes-core/devctl-storage/              devctl-slot, data-prepare, degraded notice
  recipes-core/devctl-overlayfs-root/       /root overlay on /data
  recipes-core/images/                      image and update recipes, sw-description
  recipes-core/{dropbear,base-files,systemd-conf}/   bbappends
  recipes-connectivity/{devctl-network,devctl-ssh-bootstrap,devctl-mdns}/
  recipes-extended/zram/                    bbappend
  recipes-support/swupdate/                 own defconfig, daemon disabled
  recipes-support/devctl-update/            update wrapper, boot confirmation, public key
```

## Hardware gates

The owner runs these; the implementer prepares the files and the runbook stage, reports "gate N ready", and continues with the next task. A gate that fails stops work on what depends on it and goes back to the owner.

| Gate | After | Runbook stage | Proves |
|---|---|---|---|
| 1 | Task 2 | 0–1 | The SoC is an H5; U-Boot boots from SPI and sees the SSD. Run this as early as possible: the whole design rests on it. |
| 2 | Task 6 | 2 | Provisioning works; the board boots to a serial login from the SSD |
| 3 | Task 10 | 3 | Ethernet, Wi-Fi, SSH claim, `.local` name, zram |
| 4 | Task 12 | 4 | Update, rollback, no flash write on a normal boot |

---

### Task 1: Build skeleton that parses

**Files:**
- Create: `.gitignore`, `Makefile`, `scripts/kas-container`, `scripts/run-tests.sh`, `scripts/lint-layer.sh`
- Create: `kas/devices-controller.yml`, `kas/devices-controller.lock.yml` (generated)
- Create: `meta-devices-controller/conf/layer.conf`, `conf/distro/devctl.conf`, `conf/machine/orange-pi-zero-plus.conf`
- Create: `meta-devices-controller/classes/devctl-config-assert.bbclass`

**Interfaces:**
- Produces: `make test`, `make dump`, `make build`, `make shell`, `make keys`, `make clean`; the `KAS` command form above.
- Produces: BitBake variables `DEVCTL_LAYERDIR` (layer path), `DEVCTL_KEYS_DIR` (`${DEVCTL_LAYERDIR}/files/keys`), `DEVCTL_HW_NAME = "orange-pi-zero-plus"`, `DEVCTL_HW_REVISION = "1.0"`.
- Produces: class `devctl-config-assert`. Input `DEVCTL_REQUIRED_CONFIG`, a space-separated list of entries such as `CONFIG_FOO=y` or `CONFIG_BAR=0x4000`. Task `do_devctl_config_assert` runs after `do_configure` and before `do_compile`, reads `${B}/.config`, and calls `bbfatal` naming every entry whose exact line is absent.

- [ ] **Step 1: Write `scripts/lint-layer.sh` and `scripts/run-tests.sh`**

The lint exits non-zero, naming file and line, when it finds any of:
1. `/dev/sd[a-z]` or `/dev/mmcblk` under `meta-devices-controller/` or `scripts/`, outside directories named `tests`;
2. `${WORKDIR}/` in any `.bb` or `.bbappend` of the layer (Wrynose unpacks to `UNPACKDIR`);
3. a file tracked by git under `meta-devices-controller/files/keys/`, or any tracked file named `wifi-credentials.env`.

`run-tests.sh` runs the three test groups described under "Host tests" and exits non-zero if any fails. A group with no tests yet passes.

- [ ] **Step 2: Prove the lint catches a violation**

Run: `mkdir -p meta-devices-controller/conf && echo 'X = "/dev/sda1"' > meta-devices-controller/conf/zz.conf && ./scripts/run-tests.sh; rm meta-devices-controller/conf/zz.conf`
Expected: FAIL naming `zz.conf`. Then `./scripts/run-tests.sh` alone: PASS.

- [ ] **Step 3: Vendor `kas-container` 5.5**

Run: `curl -fL -o scripts/kas-container https://raw.githubusercontent.com/siemens/kas/5.5/kas-container && chmod +x scripts/kas-container && ./scripts/kas-container --version`
Expected: prints `5.5`. (The template pinned 4.8.2 only for scarthgap's sake; 5.5's container is Debian trixie and kas's own example pairs it with Yocto 6.0.)

- [ ] **Step 4: Write `kas/devices-controller.yml`**

```yaml
header:
  version: 19
distro: devctl
machine: orange-pi-zero-plus
target:
  - devices-controller-image
  - devices-controller-update
repos:
  meta-devices-controller:
    layers:
      meta-devices-controller:
  bitbake:                      # key must be exactly "bitbake": oe-core looks for ../bitbake
    url: https://git.openembedded.org/bitbake
    branch: "2.18"
    layers: {}
  openembedded-core:
    url: https://git.openembedded.org/openembedded-core
    branch: wrynose
    layers:
      meta:
  meta-yocto:
    url: https://git.yoctoproject.org/meta-yocto
    branch: wrynose
    layers:
      meta-poky:
  meta-openembedded:
    url: https://github.com/openembedded/meta-openembedded
    branch: wrynose
    layers:
      meta-oe:
      meta-python:
  meta-arm:
    url: https://git.yoctoproject.org/meta-arm
    branch: wrynose
    layers:
      meta-arm:
      meta-arm-toolchain:
  meta-sunxi:
    url: https://github.com/linux-sunxi/meta-sunxi
    branch: wrynose
  meta-swupdate:
    url: https://github.com/sbabic/meta-swupdate
    branch: wrynose
local_conf_header:
  devctl-build: |
    INHERIT += "rm_work"
```

- [ ] **Step 5: Write the three `conf` files**

`conf/layer.conf`: collection `devices-controller`, priority `10`, `LAYERSERIES_COMPAT_devices-controller = "wrynose"`, `LAYERDEPENDS_devices-controller = "core sunxi swupdate openembedded-layer"`, `DEVCTL_LAYERDIR := "${LAYERDIR}"`, `addpylib ${LAYERDIR}/lib devctl`. Create an empty `lib/devctl/__init__.py` so the `addpylib` line resolves.

`conf/distro/devctl.conf`:

```
require conf/distro/poky.conf
DISTRO = "devctl"
DISTRO_NAME = "Devices Controller OS"
DISTRO_VERSION = "0.1.0"
INIT_MANAGER = "systemd"
DISTRO_FEATURES:append = " zeroconf overlayfs wifi"
DISTRO_FEATURES:remove = "x11 wayland opengl vulkan 3g nfc bluetooth alsa pulseaudio"
IMAGE_FSTYPES = "squashfs"
IMAGE_NAME_SUFFIX = ""
OVERLAYFS_MOUNT_POINT[data] = "/data"
OVERLAYFS_QA_SKIP[data] = "mount-configured"
DEVCTL_KEYS_DIR ?= "${DEVCTL_LAYERDIR}/files/keys"
DEVCTL_HW_NAME = "orange-pi-zero-plus"
DEVCTL_HW_REVISION = "1.0"
```

`IMAGE_FSTYPES =` (not `+=`) removes the SD-card image types meta-sunxi adds; oe-core's plain `squashfs` type is the gzip one. `IMAGE_NAME_SUFFIX = ""` removes the default `.rootfs` so the output names match the spec.

`conf/machine/orange-pi-zero-plus.conf`:

```
#@TYPE: Machine
#@NAME: Orange Pi Zero Plus
#@DESCRIPTION: Xunlong Orange Pi Zero Plus (Allwinner H5)
require conf/machine/include/sun50i.inc
KERNEL_DEVICETREE = "allwinner/sun50i-h5-orangepi-zero-plus.dtb"
UBOOT_MACHINE = "orangepi_zero_plus_defconfig"
# FIT kernel load and entry address. arm64 needs a 2 MiB aligned address;
# meta-sunxi's default 0x40008000 is not.
UBOOT_LOADADDRESS = "0x40200000"
UBOOT_ENTRYPOINT = "0x40200000"
KERNEL_CLASSES += "kernel-fit-extra-artifacts"
```

- [ ] **Step 6: Write `.gitignore`, `Makefile` and `devctl-config-assert.bbclass`**

`.gitignore`: `/build/`, `/downloads/`, `/sstate-cache/`, `.kas*`, the seven checked-out repo directories (`/bitbake/`, `/openembedded-core/`, `/meta-yocto/`, `/meta-openembedded/`, `/meta-arm/`, `/meta-sunxi/`, `/meta-swupdate/`), `meta-devices-controller/files/keys/`, `meta-devices-controller/recipes-connectivity/devctl-network/files/wifi-credentials.env`, `.superpowers/`.

`Makefile`: port the template's (`../vacuum_pump_controller/Makefile`) with `KAS_FILE ?= kas/devices-controller.yml`; add `test` (runs `scripts/run-tests.sh`); `build` depends on `keys` and `test`; export `DL_DIR ?= $(CURDIR)/downloads` and `SSTATE_DIR ?= $(CURDIR)/sstate-cache` so `clean` keeps them. The `keys` target calls `scripts/gen-dev-keys.sh`, which arrives in Task 11; until then make it a no-op when the script is absent.

- [ ] **Step 7: Resolve, pin and parse**

Run: `make dump`
Expected: prints the resolved configuration with all seven upstream repos, no error.
Run: `./scripts/kas-container lock kas/devices-controller.yml`
Expected: `kas/devices-controller.lock.yml` exists with a `commit:` for each of the seven repos.
Run: `$KAS 'bitbake-layers show-layers && bitbake -e u-boot | grep -E "^(MACHINE|DISTRO|UBOOT_MACHINE|UBOOT_LOADADDRESS)="'`
Expected: `devices-controller` listed; `MACHINE="orange-pi-zero-plus"`, `DISTRO="devctl"`, `UBOOT_MACHINE="orangepi_zero_plus_defconfig"`, `UBOOT_LOADADDRESS="0x40200000"`.

- [ ] **Step 8: Commit**

```bash
git add .gitignore Makefile scripts kas meta-devices-controller
git commit -m "build: kas skeleton, machine and distro for Orange Pi Zero Plus"
```

---

### Task 2: U-Boot that boots from SPI and can read the SSD

**Files:**
- Create: `meta-devices-controller/recipes-bsp/u-boot/u-boot_%.bbappend`
- Create: `recipes-bsp/u-boot/files/orange-pi-zero-plus/devctl-uboot.cfg`
- Create: `recipes-bsp/u-boot/files/orange-pi-zero-plus/sun50i-h5-orangepi-zero-plus-u-boot.dtsi`
- Create: `recipes-bsp/u-boot/files/orange-pi-zero-plus/devctl-uboot.env`
- Create: `recipes-bsp/u-boot/files/orange-pi-zero-plus/fw_env.config`
- Test: `recipes-bsp/u-boot/tests/test-uboot-env.sh`
- Create: `docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md` (stages 0 and 1)

**Interfaces:**
- Consumes: `devctl-config-assert` (Task 1).
- Produces: `$DEPLOY/u-boot-sunxi-with-spl.bin`; package `u-boot-env` carrying `/etc/fw_env.config` and `/etc/u-boot-initial-env`.
- Produces: the U-Boot environment contract below. Task 3 extends the same file; Tasks 6 and 12 rely on the variable names and on the kernel command line.

| Name | Kind | Contract |
|---|---|---|
| `devctl_slot` | variable | default `A` |
| `upgrade_available`, `bootcount`, `bootlimit` | variables | defaults `0`, `0`, `3` |
| `devctl_fit_addr` | variable | `0x4B000000`. Above the `bootm_size` window, so the relocated device tree cannot land on the FIT. |
| `devctl_img_addr` | variable | `0x42000000`, download buffer |
| `devctl_baud` | variable | `1500000` |
| `devctl_extra_args` | variable | empty; appended to the kernel command line (lets the owner add a USB quirk without a rebuild) |
| `bootm_size`, `baudrate`, `bootdelay`, `stdin`, `stdout`, `stderr` | variables | `0xa000000`, `115200`, `2`, `serial` ×3. The text file replaces U-Boot's whole default environment, so these must be present. |
| `devctl_find_disk` | command | starts USB; sets `devctl_disk` to the first USB storage index 0–3 that has a partition named `rootfs_a`; fails if none |
| `devctl_try` | command | input `devctl_try_slot`. Finds `rootfs_a`/`rootfs_b` by name on `devctl_disk`, reads its partition UUID, loads `/boot/fitImage` from it with `sqfsload` to `devctl_fit_addr`, sets `bootargs` to `console=ttyS0,115200 root=PARTUUID=<uuid> rootfstype=squashfs ro rootwait devctl.slot=<slot> ${devctl_extra_args}`, runs `bootm`. Returns only on failure. Never saves the environment. |
| `devctl_rollback` | command | flips `devctl_slot`, sets `upgrade_available=0` and `bootcount=0`, `saveenv`, then tries that slot |
| `bootcmd` | command | find disk; try `devctl_slot`. If that returns: when `upgrade_available` is `1` run `devctl_rollback`; otherwise try the other slot **without saving** |
| `altbootcmd` | command | `run devctl_rollback` (U-Boot runs this when `bootcount` exceeds `bootlimit`) |

Trusted Firmware's `bl31` is already wired in by meta-sunxi's U-Boot bbappend for this SoC family; nothing to add.

Useful U-Boot facts, checked against v2026.01: `part number usb <dev> <name> <var>` and `part uuid usb <dev>:<part> <var>` resolve partitions by name; `usb dev <n>` fails when device `n` does not exist; the environment text file takes one `name=value` per line.

- [ ] **Step 1: Write the failing test `test-uboot-env.sh`**

Static checks on `devctl-uboot.env`:
- every line is blank, a `#` comment, or `name=value`; each name in the table above appears exactly once;
- `bootlimit=3`, `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`, `devctl_fit_addr=0x4B000000`;
- the file contains no `/dev/` and no `mmc ` command;
- the value of `devctl_try` contains `root=PARTUUID=`, `rootfstype=squashfs`, ` ro `, `rootwait`, `devctl.slot=` and `/boot/fitImage`;
- `saveenv` appears in the value of `devctl_rollback` and in no other variable (Task 3 widens this list);
- `altbootcmd` runs `devctl_rollback`.

- [ ] **Step 2: Run it to see it fail**

Run: `make test`
Expected: FAIL, `devctl-uboot.env` not found.

- [ ] **Step 3: Write `devctl-uboot.env` to the contract, and `fw_env.config`**

`fw_env.config` is two lines: `/dev/mtd0 0x180000 0x4000 0x1000` and `/dev/mtd0 0x190000 0x4000 0x1000`.

- [ ] **Step 4: Run the test**

Run: `make test`
Expected: PASS.

- [ ] **Step 5: Write the bbappend with its assertions, before the config and device-tree files**

The bbappend, for machine `orange-pi-zero-plus`:
- adds the four files to `SRC_URI`; before `do_configure`, copies `devctl-uboot.env` to `${S}/` and the `.dtsi` to `${S}/arch/arm/dts/`. A `.cfg` in `SRC_URI` is merged by the recipe itself; a file named `fw_env.config` in `UNPACKDIR` is installed by oe-core's `u-boot.inc` into package `u-boot-env` (confirm in `u-boot.inc`; if it is not, port `$TPL/recipes-bsp/libubootenv/libubootenv_%.bbappend`);
- inherits `devctl-config-assert` with `DEVCTL_REQUIRED_CONFIG` = every line of the fragment in Step 7 that sets a value;
- asserts after compile, with `fdtget -t s ${B}/u-boot.dtb <node> status`, that nodes `/soc/usb@1c1c000`, `/soc/usb@1c1c400`, `/soc/usb@1c1d000`, `/soc/usb@1c1d400` (EHCI2, OHCI2, EHCI3, OHCI3; confirm the paths with `fdtget -l ${B}/u-boot.dtb /soc`) are `okay`;
- asserts before deploy that `u-boot-sunxi-with-spl.bin` is at most `1572864` bytes, printing the actual size either way.

- [ ] **Step 6: Run the build to see the assertions fail**

Run: `$KAS 'bitbake u-boot'`
Expected: FAIL in `do_devctl_config_assert`, listing the missing symbols.

- [ ] **Step 7: Write `devctl-uboot.cfg` and the `.dtsi`**

Option names are U-Boot 2026.01's; several were renamed since the template's 2024.01.

```
CONFIG_SPL_SPI_SUNXI=y
CONFIG_SPI=y
CONFIG_MTD=y
CONFIG_SPI_FLASH_MACRONIX=y
CONFIG_SPI_FLASH_WINBOND=y
CONFIG_CMD_SF=y
CONFIG_ENV_IS_IN_SPI_FLASH=y
# CONFIG_ENV_IS_IN_FAT is not set
CONFIG_ENV_OFFSET=0x180000
CONFIG_ENV_OFFSET_REDUND=0x190000
CONFIG_ENV_SIZE=0x4000
CONFIG_ENV_SECT_SIZE=0x1000
CONFIG_ENV_REDUNDANT=y
CONFIG_ENV_USE_DEFAULT_ENV_TEXT_FILE=y
CONFIG_ENV_DEFAULT_ENV_TEXT_FILE="devctl-uboot.env"
CONFIG_BOOTCOUNT_LIMIT=y
CONFIG_BOOTCOUNT_ENV=y
CONFIG_FS_SQUASHFS=y
CONFIG_CMD_SQUASHFS=y
CONFIG_USB_STORAGE=y
CONFIG_CMD_USB=y
CONFIG_CMD_PART=y
CONFIG_CMD_GPT=y
CONFIG_RANDOM_UUID=y
CONFIG_CMD_LOADB=y
CONFIG_CMD_ASKENV=y
CONFIG_CMD_SETEXPR=y
CONFIG_CMD_DHCP=y
CONFIG_CMD_TFTPBOOT=y
```

```
#include "sunxi-u-boot.dtsi"

&ehci2 { status = "okay"; };
&ohci2 { status = "okay"; };
&ehci3 { status = "okay"; };
&ohci3 { status = "okay"; };

&spi0 {
	flash@0 {
		compatible = "jedec,spi-nor";
	};
};
```

The `#include` is required: U-Boot includes only the first `-u-boot.dtsi` it finds, and `sunxi-u-boot.dtsi` is what describes how `u-boot-sunxi-with-spl.bin` is assembled. The `compatible` override is there because U-Boot's SPI NOR driver binds only to `jedec,spi-nor`, which this board's device tree does not list. Check the flash node's name in `${S}/arch/arm/dts/sun50i-h5-orangepi-zero-plus.dts` and match it.

- [ ] **Step 8: Build and record the size**

Run: `$KAS 'bitbake u-boot'`
Expected: PASS; the log prints the image size, at most 1572864. `$DEPLOY/u-boot-sunxi-with-spl.bin` exists.
If the size assertion fails, switch features off in this order, rebuilding after each, and stop as soon as it fits: `CONFIG_EFI_LOADER`, `CONFIG_VIDEO`, `CONFIG_BOOTSTD`, `CONFIG_USB_KEYBOARD`.

- [ ] **Step 9: Write runbook stages 0 and 1**

Each runbook step has: what to do, the exact command, what must be seen, and a blank for the result. Host tools the owner needs: `sunxi-tools`, `picocom`, `lrzsz`.

| Stage | Step | Pass when |
|---|---|---|
| 0 | Board in FEL mode on micro-USB, `sunxi-fel version` | Output names the SoC as `H5`. Anything else: stop, the design is for the wrong board. A blank board enters FEL by itself with no SD card; one with something in SPI needs an SD card carrying sunxi-tools' `fel-sdboot.sunxi`. |
| 1 | `sunxi-fel -p spiflash-write 0 u-boot-sunxi-with-spl.bin` | Completes. If it fails: `sunxi-fel uboot u-boot-sunxi-with-spl.bin`, then at the prompt `loady 0x42000000 1500000`, `sf probe`, `sf update 0x42000000 0 ${filesize}`. Flash only; do not save the environment in a FEL-started U-Boot. |
| 1 | Remove SD card, power-cycle, watch the console at 115200 | SPL reports booting from SPI; U-Boot 2026.01 banner; stops at the prompt when a key is pressed |
| 1 | `sf probe` | Reports a 2 MiB flash |
| 1 | `usb start`, `usb storage`, `usb tree` | The SSD is listed. Record the bridge's vendor:product ID and which port it is on. If it appears only after a second `usb start`, record that and set `usb_pgood_delay`. |
| 1 | `printenv devctl_slot bootlimit` | `A` and `3` |
| 1 | `saveenv` twice, power-cycle, `printenv devctl_slot` | No "bad CRC" warning after the power-cycle |

- [ ] **Step 10: Commit, then report "gate 1 ready"**

```bash
git add meta-devices-controller/recipes-bsp docs/superpowers/runbooks
git commit -m "feat: U-Boot for SPI boot with A/B boot logic and header USB ports"
```

---

### Task 3: Provisioning commands in U-Boot

**Files:**
- Modify: `recipes-bsp/u-boot/files/orange-pi-zero-plus/devctl-uboot.env`
- Modify: `recipes-bsp/u-boot/tests/test-uboot-env.sh`
- Modify: the runbook (stage 2, part 1)

**Interfaces:**
- Consumes: Task 2's environment file, `devctl_img_addr`, `devctl_baud`.
- Produces: commands `provision_ssd`, `provision_ssd_net`, `devctl_flash_uboot`.

| Name | Kind | Contract |
|---|---|---|
| `devctl_gpt` | variable | `name=rootfs_a,start=1MiB,size=3GiB;name=rootfs_b,size=3GiB;name=data,size=-` (the `start` puts every partition on a 1 MiB boundary) |
| `devctl_image` | variable | `devices-controller-image-orange-pi-zero-plus.squashfs` (file name for the network route) |
| `devctl_prov_check` | command | starts USB; succeeds only if `usb dev 0` succeeds and `usb dev 1` fails (exactly one USB storage device) |
| `devctl_prov_confirm` | command | `askenv` for the word `ERASE`; fails on anything else |
| `devctl_prov_write` | command | needs `filesize`. First verifies the SquashFS magic at `devctl_img_addr` (32-bit little-endian `0x73717368`) and that the size is at most 3 GiB. Only then: `gpt write usb 0 ${devctl_gpt}`; write the image at the start of `rootfs_a` and of `rootfs_b`; zero-fill the first 16 MiB of `data`; set `devctl_slot=A`, `upgrade_available=0`, `bootcount=0`; `saveenv`. Stops at the first failing step. |
| `provision_ssd` | command | check, confirm, `loady ${devctl_img_addr} ${devctl_baud}`, write |
| `provision_ssd_net` | command | check, confirm, `dhcp`, `tftpboot ${devctl_img_addr} ${devctl_image}` (needs `serverip`), write |
| `devctl_flash_uboot` | command | `loady`; requires the Allwinner boot signature at offset 4 (32-bit little-endian `0x4E4F4765`, "eGON") and `filesize` at most `0x180000`; then `sf probe` and `sf update ${devctl_img_addr} 0 ${filesize}` |

One deliberate change from §8.5's step order: the image is received and verified **before** the partition table is written, so a failed transfer leaves the disk as it was.

- [ ] **Step 1: Add the failing checks to `test-uboot-env.sh`**

- `devctl_gpt` equals the exact string above;
- in `devctl_prov_write`, `73717368` comes before `gpt write`, and `gpt write` before the first `usb write`;
- in `provision_ssd`, the order is `devctl_prov_check`, `devctl_prov_confirm`, `loady`, `devctl_prov_write`; same for `provision_ssd_net` with `tftpboot` in place of `loady`;
- in `devctl_flash_uboot`, `4E4F4765` and `180000` both come before `sf update`;
- `sf update`, `sf write` and `sf erase` appear in no other variable;
- `saveenv` appears only in `devctl_rollback` and `devctl_prov_write`.

- [ ] **Step 2: Run to see it fail**

Run: `make test` — Expected: FAIL on the first missing variable.

- [ ] **Step 3: Add the commands to `devctl-uboot.env`**

- [ ] **Step 4: Run the test and rebuild**

Run: `make test && $KAS 'bitbake u-boot'`
Expected: tests PASS; build PASS with the size still within 1572864.

- [ ] **Step 5: Add runbook stage 2, part 1 (provisioning)**

Steps: boot from SPI (not FEL) so the environment is saved to SPI; `run provision_ssd`; type `ERASE`; switch picocom to the transfer speed when asked, send the `.squashfs` with Y-modem, switch back when asked; **record the transfer time**. Then repeat with `run provision_ssd_net` from a TFTP server. Negative checks: typing anything but `ERASE` writes nothing; cancelling the transfer writes nothing (`gpt read usb 0` unchanged); sending the `.swu` instead of the `.squashfs` is refused; a second USB drive plugged in makes `provision_ssd` refuse; `run devctl_flash_uboot` with the `.squashfs` is refused and `printenv` still works after a power-cycle. If 1.5 Mbaud fails, `setenv devctl_baud 115200` and record it.

- [ ] **Step 6: Commit**

```bash
git add meta-devices-controller/recipes-bsp docs/superpowers/runbooks
git commit -m "feat: provision the SSD and update U-Boot from the U-Boot prompt"
```

---

### Task 4: Kernel configuration, header USB ports, FIT image

**Files:**
- Create: `meta-devices-controller/recipes-kernel/linux/linux-mainline_%.bbappend`
- Create: `recipes-kernel/linux/files/devctl.cfg`
- Create: `recipes-kernel/linux/files/0001-arm64-dts-orangepi-zero-plus-enable-header-USB-ports.patch` (generated)

**Interfaces:**
- Consumes: `devctl-config-assert`; machine settings from Task 1.
- Produces: package `linux-yocto-fitimage`, which installs a real file `/boot/fitImage` (kernel plus this board's device tree). Package `kernel-modules` without the plain kernel image.

- [ ] **Step 1: Write the bbappend with assertions only**

- inherit `devctl-config-assert`; `DEVCTL_REQUIRED_CONFIG` =

```
CONFIG_USB_STORAGE=y CONFIG_USB_UAS=y CONFIG_BLK_DEV_SD=y
CONFIG_USB_EHCI_HCD=y CONFIG_USB_EHCI_HCD_PLATFORM=y CONFIG_USB_OHCI_HCD=y CONFIG_USB_OHCI_HCD_PLATFORM=y
CONFIG_PHY_SUN4I_USB=y CONFIG_EFI_PARTITION=y
CONFIG_SQUASHFS=y CONFIG_SQUASHFS_ZLIB=y CONFIG_EXT4_FS=y CONFIG_OVERLAY_FS=y CONFIG_DEVTMPFS_MOUNT=y
CONFIG_ZRAM=y CONFIG_ZRAM_BACKEND_LZ4=y
CONFIG_CFG80211=y
CONFIG_STMMAC_ETH=y CONFIG_DWMAC_SUN8I=y CONFIG_REALTEK_PHY=y
CONFIG_SPI_SUN6I=y CONFIG_MTD_SPI_NOR=y
CONFIG_SUNXI_WATCHDOG=y CONFIG_SUN8I_THERMAL=y CONFIG_NVMEM_SUNXI_SID=y
CONFIG_PANIC_TIMEOUT=10
```

- assert after compile that the built `sun50i-h5-orangepi-zero-plus.dtb` has `status = "okay"` on the same four USB nodes as in Task 2 (add `dtc-native` to `DEPENDS` for `fdtget`);
- `RDEPENDS:${KERNEL_PACKAGE_NAME}-base = ""`, so installing modules does not also put an uncompressed kernel in `/boot`.

- [ ] **Step 2: Run to see the config assertion fail**

Run: `$KAS 'bitbake virtual/kernel -c devctl_config_assert'`
Expected: FAIL listing, among others, `CONFIG_USB_UAS=y`, `CONFIG_OVERLAY_FS=y`, `CONFIG_ZRAM=y`, `CONFIG_SUNXI_WATCHDOG=y`.

- [ ] **Step 3: Write `devctl.cfg` with exactly the required entries, add it to `SRC_URI`, re-run**

meta-sunxi's kernel recipe merges `.cfg` files itself; no manual merge step (the template's is not needed).
Run: `$KAS 'bitbake virtual/kernel -c devctl_config_assert'` — Expected: PASS. If a symbol does not take, it has an unmet dependency: add the dependency to both the fragment and the list.

- [ ] **Step 4: Generate the device-tree patch**

Run `$KAS 'bitbake virtual/kernel -c patch'`, find the source tree with `bitbake -e virtual/kernel | grep ^S=`, and in it: commit the pristine `arch/arm64/boot/dts/allwinner/sun50i-h5-orangepi-zero-plus.dts` if the tree is not already a git repository, add `status = "okay";` blocks for `&ehci2`, `&ehci3`, `&ohci2`, `&ohci3`, commit with subject `arm64: dts: orangepi-zero-plus: enable header USB ports`, and `git format-patch -1` into `recipes-kernel/linux/files/`. Add the patch to `SRC_URI`.

- [ ] **Step 5: Build the kernel and the FIT**

Run: `$KAS 'bitbake virtual/kernel linux-yocto-fitimage'`
Expected: PASS, including the device-tree assertion. `$DEPLOY/fitImage` and `$DEPLOY/fit-image.its` exist.
Run: `grep -E 'load|entry|arch|orangepi' $DEPLOY/fit-image.its`
Expected: `load = <0x40200000>`, `entry = <0x40200000>`, `arch = "arm64"`, one device-tree node for `sun50i-h5-orangepi-zero-plus`.

- [ ] **Step 6: Commit**

```bash
git add meta-devices-controller/recipes-kernel/linux
git commit -m "feat: kernel config, header USB ports and FIT image"
```

---

### Task 5: Slot lookup and `/data` preparation scripts

**Files:**
- Create: `meta-devices-controller/recipes-core/devctl-storage/devctl-storage.bb`
- Create: `recipes-core/devctl-storage/files/devctl-slot`, `files/data-prepare`
- Test: `recipes-core/devctl-storage/tests/test-devctl-slot.sh`, `tests/test-data-prepare.sh`

**Interfaces:**
- Produces: `/usr/libexec/devctl/devctl-slot`, with seams `DEVCTL_CMDLINE` (default `/proc/cmdline`), `DEVCTL_MOUNTINFO` (`/proc/self/mountinfo`), `DEVCTL_SYS` (`/sys`), `DEVCTL_DEV` (`/dev`):
  - `devctl-slot running` prints `A` or `B` from the `devctl.slot=` token; exit 1 with a message on stderr if the token is absent or has another value.
  - `devctl-slot other` prints the other letter; same failure rule.
  - `devctl-slot rootdev` prints the device node of the mounted `/` (its `major:minor` from mountinfo, resolved through `$DEVCTL_SYS/dev/block/`).
  - `devctl-slot partition <gpt-name>` prints the node of the partition with that GPT name **on the same disk as `rootdev`** (sibling directories in sysfs, `PARTNAME=` in each `uevent`); exit 1 and no output if there is none.
- Produces: `/usr/libexec/devctl/data-prepare <device> <mountpoint>`, seam `DEVCTL_BLANK_BYTES` (default `1048576`). Exit 0 only when the filesystem is mounted.
  - If the first `DEVCTL_BLANK_BYTES` of the device are all zero: `mkfs.ext4 -q -F -L data <device>`, then mount.
  - Otherwise: `e2fsck -p <device>` (its result is logged, never decides), then mount.
  - `mkfs.ext4` is never run on a device with any non-zero byte in that window.
- The recipe depends at runtime on `e2fsprogs-mke2fs` and `e2fsprogs-e2fsck`. It works before udev runs: it uses sysfs only.

"All zero" is the definition of "holds no recognisable filesystem" (§8.4): it is exactly the state provisioning leaves, and it can never match a damaged filesystem.

- [ ] **Step 1: Write the failing tests**

`test-devctl-slot.sh`, on a fake tree with disk `sda` (`sda1` `rootfs_a`, `sda2` `rootfs_b`, `sda3` `data`) and disk `sdb` with the same three names:

| Test | Setup | Expect |
|---|---|---|
| running A / B | cmdline has `devctl.slot=A` / `=B` | `A` / `B`, exit 0 |
| running absent | no token | exit 1, empty stdout |
| running invalid | `devctl.slot=C` | exit 1 |
| running exact token | `xdevctl.slot=B` only | exit 1 |
| other | `devctl.slot=A` | `B` |
| rootdev | root is `8:17` (`sdb1`) | `$DEVCTL_DEV/sdb1` |
| partition, first disk | root on `sda1`, ask `data` | `$DEVCTL_DEV/sda3` |
| partition, second disk | root on `sdb2`, ask `rootfs_a` | `$DEVCTL_DEV/sdb1`, never `sda1` |
| partition missing | ask `nosuch` | exit 1, empty stdout |
| root not in sysfs | mountinfo names `9:9` | `rootdev` and `partition data` exit 1 |

`test-data-prepare.sh`, with stub `mkfs.ext4`, `e2fsck`, `mount` that log their arguments and return `STUB_*_RC`; devices are regular files:

| Test | Setup | Expect |
|---|---|---|
| blank is formatted then mounted | 2 MiB of zeros | calls in order: `mkfs.ext4 … -L data <dev>`, `mount`; no `e2fsck`; exit 0 |
| existing filesystem is checked, not formatted | non-zero byte at offset 1080 | `e2fsck -p <dev>` then `mount`; no `mkfs.ext4`; exit 0 |
| unmountable is never formatted | non-zero, mount returns 32 | no `mkfs.ext4`; exit 1 |
| check errors do not decide | non-zero, `e2fsck` returns 4, mount 0 | exit 0 |
| late non-zero byte blocks format | only byte 1048575 non-zero | no `mkfs.ext4` |
| format failure | zeros, `mkfs.ext4` returns 1 | `mount` not called; exit 1 |
| missing device | path does not exist; also empty argument | no `mkfs.ext4`; exit 1 |

- [ ] **Step 2: Run to see them fail**

Run: `make test` — Expected: FAIL, scripts not found.

- [ ] **Step 3: Write `devctl-slot` and `data-prepare`**

- [ ] **Step 4: Run the tests**

Run: `make test` — Expected: PASS.

- [ ] **Step 5: Write `devctl-storage.bb` and build it**

Installs both scripts mode 0755 under `${libexecdir}/devctl`. `LICENSE = "MIT"`.
Run: `$KAS 'bitbake devctl-storage'` — Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add meta-devices-controller/recipes-core/devctl-storage
git commit -m "feat: slot lookup and data partition preparation scripts"
```

---

### Task 6: Bootable read-only image

**Files:**
- Create: `meta-devices-controller/files/devctl-preinit.sh.in`
- Create: `meta-devices-controller/classes/devctl-image-checks.bbclass`
- Create: `recipes-core/images/devices-controller-image.bb`
- Create: `recipes-core/devctl-overlayfs-root/devctl-overlayfs-root.bb`
- Create: `recipes-core/devctl-storage/files/devctl-data-degraded.service`; Modify: `devctl-storage.bb`
- Modify: the runbook (stage 2, part 2)

**Interfaces:**
- Consumes: `linux-yocto-fitimage` (Task 4), `devctl-slot` and `data-prepare` (Task 5), `u-boot-env` (Task 2).
- Produces: `$DEPLOY/devices-controller-image-orange-pi-zero-plus.squashfs`.
- Produces: the rule later tasks rely on: **`/data` is a mount point if and only if persistent storage is working.** Units that must not run in a degraded boot use `ConditionPathIsMountPoint=/data`.
- Produces: class `devctl-image-checks`, a list of root-filesystem checks run at image build; later tasks add checks to it.

- [ ] **Step 1: Write `devctl-image-checks.bbclass` and a minimal image recipe that fails it**

Checks, each a `bbfatal` with a plain message:
- `/boot/fitImage` exists, is a regular file, is not a symlink, and is larger than 1 MiB;
- `/sbin/init.orig` exists and `/sbin/init` contains the marker line `# devctl-preinit`;
- `/data` exists and is an empty directory;
- `/var/log` is a symlink into `/var/volatile` (logs are not persistent, §8.4).

Image recipe: `inherit core-image devctl-image-checks`; `IMAGE_FEATURES += "read-only-rootfs allow-empty-password allow-root-login empty-root-password"` (Wrynose split the old `debug-tweaks` into the last three); `IMAGE_LINGUAS = ""`; `IMAGE_INSTALL = "packagegroup-core-boot busybox os-release"` for now.

Run: `$KAS 'bitbake devices-controller-image'` — Expected: FAIL with the check's message that `/boot/fitImage` is missing.

- [ ] **Step 2: Write `devctl-preinit.sh.in`**

oe-core fills this template with Python `str.format`, so every literal `{` and `}` of the shell script must be doubled. Use only the placeholders `{SBIN_INIT_NAME}` and `{OVERLAYFS_ETC_MOUNT_POINT}`. Start from oe-core's `meta/files/overlayfs-etc-preinit.sh.in` and keep its overlay mount options. Behaviour:
1. second line is `# devctl-preinit`; mount `/proc` and `/sys`;
2. `dev=$(/usr/libexec/devctl/devctl-slot partition data)`;
3. `/usr/libexec/devctl/data-prepare "$dev" /data`; on success create `/data/overlay-etc/upper` and `/data/overlay-etc/work` and mount the overlay on `/etc`;
4. on any failure print to `/dev/console`: `DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console.`
5. unmount `/sys` and `/proc`, then `exec {SBIN_INIT_NAME}`. Every path, including every failure, must reach this `exec`.

- [ ] **Step 3: Complete the image recipe and the supporting recipes**

Image recipe additions:

```
IMAGE_FEATURES += "overlayfs-etc"
OVERLAYFS_ETC_MOUNT_POINT = "/data"
OVERLAYFS_ETC_FSTYPE = "ext4"
OVERLAYFS_ETC_DEVICE = "PARTLABEL=data"
OVERLAYFS_ETC_CREATE_MOUNT_DIRS = "0"
OVERLAYFS_ETC_INIT_TEMPLATE = "${DEVCTL_LAYERDIR}/files/devctl-preinit.sh.in"
IMAGE_INSTALL += "linux-yocto-fitimage kernel-modules u-boot-env libubootenv-bin devctl-storage devctl-overlayfs-root"
```

`OVERLAYFS_ETC_DEVICE` only has to be non-empty for the class; the template finds the real node itself. A rootfs post-process step creates `/data`.

`devctl-overlayfs-root.bb`: port `$TPL/recipes-core/vpc-overlayfs-root/vpc-overlayfs-root.bb`.

`devctl-data-degraded.service` (installed and enabled by `devctl-storage`): `ConditionPathIsMountPoint=!/data`, `Type=oneshot`, `WantedBy=multi-user.target`, prints the same message as the preinit to journal and console.

- [ ] **Step 4: Build and inspect**

Run: `$KAS 'bitbake devices-controller-image'`
Expected: PASS, all image checks included. `ls -l $DEPLOY/devices-controller-image-orange-pi-zero-plus.squashfs` shows the file; record its size (it decides the provisioning time).

- [ ] **Step 5: Add runbook stage 2, part 2 (first boot)**

| Step | Pass when |
|---|---|
| Boot after provisioning | Serial login prompt; `cat /proc/cmdline` has `root=PARTUUID=` and `devctl.slot=A` |
| First boot | Console shows `data` being formatted; `mountpoint /data` succeeds |
| Second boot | No formatting; a file written to `/data` on the first boot is still there |
| `touch /x` | Fails, root is read-only. A file created in `/etc` and one in `/root` survive a reboot. |
| `lsusb`; `dmesg` for the disk | Record the bridge ID and whether UAS is used. If the disk misbehaves, set `devctl_extra_args` to `usb-storage.quirks=<vid>:<pid>:u` in U-Boot and record it. |
| Re-provision the SSD | Previous `/data` contents are gone; first-boot formatting happens again |
| From the console: overwrite the first 4 MiB of the `data` partition with random bytes, reboot | Degraded message on the console; serial login works; `mountpoint /data` fails; nothing was formatted |
| Plug in a second USB drive, reboot | Boots the same disk |
| Leave it running under load for 30 minutes | No reset, no under-voltage symptoms; record the CPU temperature |

- [ ] **Step 6: Commit, then report "gate 2 ready"**

```bash
git add meta-devices-controller docs/superpowers/runbooks
git commit -m "feat: read-only image with /data, /etc and /root overlays"
```

---

### Task 7: Wi-Fi driver

**Files:**
- Create: `meta-devices-controller/recipes-kernel/rtl8189fs/rtl8189fs_git.bb`
- Modify: `recipes-core/images/devices-controller-image.bb`

**Interfaces:**
- Produces: package `kernel-module-8189fs` (`8189fs.ko`), loaded at boot. No firmware package: the firmware is compiled into the driver.

- [ ] **Step 1: Write the recipe**

| Setting | Value |
|---|---|
| Source | `git://github.com/jwrdegoede/rtl8189ES_linux.git;protocol=https;branch=rtl8189fs` |
| `SRCREV` | `13bbdbc750bfaa37ff47dff063edcc857fad0584` |
| Licence | `GPL-2.0-only`; checksum over the header of `os_dep/linux/sdio_intf.c`, lines 1–14 (the repository has no licence file) |
| Class | `module` |
| Make arguments | `KSRC=${STAGING_KERNEL_DIR} CONFIG_RTL8189FS=m` |
| Install | The driver's Makefile has no `modules_install` target. Install `8189fs.ko` into `${nonarch_base_libdir}/modules/${KERNEL_VERSION}/kernel/drivers/net/wireless/` in the recipe. |
| Autoload | `KERNEL_MODULE_AUTOLOAD += "8189fs"` |
| Machine | `COMPATIBLE_MACHINE = "orange-pi-zero-plus"` |

- [ ] **Step 2: Build it**

Run: `$KAS 'bitbake rtl8189fs && oe-pkgdata-util list-pkg-files kernel-module-8189fs'`
Expected: PASS; the list contains `8189fs.ko`.
If it does not compile against 6.18: a small interface fix goes in as a patch in this recipe. Anything larger: stop and report; Ethernet is the fallback and the owner decides.

- [ ] **Step 3: Add `kernel-module-8189fs` to the image, rebuild the image, commit**

```bash
git add meta-devices-controller
git commit -m "feat: out-of-tree rtl8189fs Wi-Fi driver"
```

MAC address note for the runbook (Task 10): the driver uses the address in the chip if it is valid, otherwise the `local-mac-address` U-Boot writes into the device tree, otherwise a random one. Only the last case is a problem.

---

### Task 8: Network configuration

**Files:**
- Create: `meta-devices-controller/lib/devctl/wificreds.py`
- Modify: `meta-devices-controller/lib/devctl/__init__.py` — one line, `BBIMPORTS = ["wificreds"]`, which is what makes `devctl.wificreds` usable from recipes
- Test: `meta-devices-controller/lib/devctl/tests/test_wificreds.py` (imports `from devctl.wificreds import parse, render`)
- Create: `recipes-connectivity/devctl-network/devctl-network.bb`
- Create: `recipes-connectivity/devctl-network/files/`: `10-ethernet.network`, `25-wireless.network`, `wpa_supplicant-wlan0.conf.in`, `devctl-resolv.conf`, `timesyncd-ntp.conf`, `wait-online-any.conf`, `wifi-credentials.env.example`

**Interfaces:**
- Produces: `devctl.wificreds.parse(text: str) -> dict[str, str]` — keys among `WIFI_SSID`, `WIFI_PSK`, `WIFI_COUNTRY`; ignores blank lines, `#` comment lines and unknown keys; splits on the first `=`; strips one pair of matching quotes.
- Produces: `devctl.wificreds.render(template: str, creds: dict[str, str]) -> str` — replaces `@WIFI_SSID@`, `@WIFI_PSK@`, `@WIFI_COUNTRY@`; a missing `WIFI_COUNTRY` becomes `00`; raises `ValueError` with a message naming the field when: the SSID is empty, longer than 32 bytes, or contains `"` or a newline; the PSK is shorter than 8 or longer than 63 bytes of UTF-8 (the limit `wpa_supplicant` applies), or contains `"`, a newline or another control character; the country is neither `00` nor two upper-case letters.
- Produces: package `devctl-network`.

- [ ] **Step 1: Write the failing tests**

```python
def test_parse_reads_three_keys_and_ignores_noise(self):
    text = '# c\n\nWIFI_SSID="my net"\nWIFI_PSK=pass=word1\nWIFI_COUNTRY=DE\nOTHER=x\n'
    self.assertEqual(parse(text), {"WIFI_SSID": "my net", "WIFI_PSK": "pass=word1", "WIFI_COUNTRY": "DE"})

def test_render_substitutes_all_fields(self):
    out = render('country=@WIFI_COUNTRY@ ssid="@WIFI_SSID@" psk="@WIFI_PSK@"',
                 {"WIFI_SSID": "n", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"})
    self.assertEqual(out, 'country=DE ssid="n" psk="12345678"')

def test_country_defaults_to_world(self):
    self.assertIn("country=00", render("country=@WIFI_COUNTRY@", {"WIFI_SSID": "n", "WIFI_PSK": "12345678"}))

def test_rejects_bad_values(self):
    ok = {"WIFI_SSID": "n", "WIFI_PSK": "12345678", "WIFI_COUNTRY": "DE"}
    for field, bad in [("WIFI_PSK", "1234567"), ("WIFI_PSK", "x" * 64), ("WIFI_PSK", 'ab"cdefgh'),
                       ("WIFI_SSID", ""), ("WIFI_SSID", 'a"b'), ("WIFI_SSID", "x" * 33),
                       ("WIFI_COUNTRY", "de"), ("WIFI_COUNTRY", "DEU")]:
        with self.assertRaisesRegex(ValueError, field):
            render("@WIFI_SSID@@WIFI_PSK@@WIFI_COUNTRY@", {**ok, field: bad})
```

- [ ] **Step 2: Run to see them fail**

Run: `make test` — Expected: FAIL, `wificreds` has no `parse`.

- [ ] **Step 3: Write `wificreds.py`**

- [ ] **Step 4: Run the tests**

Run: `make test` — Expected: PASS.

- [ ] **Step 5: Write the recipe and files**

Port `$TPL/recipes-connectivity/vpc-network/` (recipe and the five static files). Changes:
- the template's inline credential parsing is replaced by `devctl.wificreds`; a `ValueError` becomes `bb.fatal` with its message;
- `wpa_supplicant-wlan0.conf.in` uses `country=@WIFI_COUNTRY@` instead of a fixed country;
- `wifi-credentials.env.example` gains `WIFI_COUNTRY=`;
- with no credentials file: placeholders `CHANGE_ME`, country `00`, and a `bb.warn`, as the template does.

- [ ] **Step 6: Build both ways**

Run: `$KAS 'bitbake devctl-network'` with no credentials file — Expected: PASS with the warning.
Run again with `files/wifi-credentials.env` holding a 7-character password — Expected: FAIL naming `WIFI_PSK`. Fix the file, rebuild: PASS.
Run: `git status --short` — Expected: `wifi-credentials.env` is not listed (ignored).

- [ ] **Step 7: Commit**

```bash
git add meta-devices-controller/lib meta-devices-controller/recipes-connectivity/devctl-network
git commit -m "feat: network configuration with validated Wi-Fi credentials"
```

---

### Task 9: SSH with claim-on-first-login

**Files:**
- Create: `recipes-core/dropbear/dropbear_%.bbappend`, `recipes-core/dropbear/files/dropbear.default`, `files/10-devctl-require-data.conf`
- Create: `recipes-connectivity/devctl-ssh-bootstrap/devctl-ssh-bootstrap.bb`, `files/claim`, `files/devctl-ssh-claim.sh`
- Test: `recipes-connectivity/devctl-ssh-bootstrap/tests/test-claim.sh`, `tests/test-devctl-ssh-claim.sh`
- Modify: `classes/devctl-image-checks.bbclass`

**Interfaces:**
- Consumes: the `/data` mount-point rule (Task 6); `devctl-overlayfs-root` (Task 6).
- Produces: packages `dropbear` (configured) and `devctl-ssh-bootstrap`.

- [ ] **Step 1: Port the scripts and their tests**

Port `$TPL/recipes-connectivity/vpc-ssh-bootstrap/` (`claim`, `vpc-ssh-claim.sh`, the recipe, both test files).

- [ ] **Step 2: Add one failing test to `test-claim.sh`**

Wrynose's `allow-empty-password` feature puts `-B` into Dropbear's arguments, and this project adds a second line to the file. Use the ported file's own helpers and variable names; the ones below show the assertions:

```sh
# claim_appends_s_once_and_keeps_other_lines
printf 'DROPBEAR_EXTRA_ARGS=" -B"\nDROPBEAR_RSAKEY_DIR=/etc/dropbear\n' > "$DEFAULT_FILE"
run_claim
check "args gain -s" 'DROPBEAR_EXTRA_ARGS=" -B -s"' "$(sed -n 1p "$DEFAULT_FILE")"
check "key dir line untouched" 'DROPBEAR_RSAKEY_DIR=/etc/dropbear' "$(sed -n 2p "$DEFAULT_FILE")"
```

Run: `make test` — Expected: the ported tests PASS; fix `claim` only if this new one fails.

- [ ] **Step 3: Write the Dropbear bbappend**

- `dropbear.default` is two lines: `DROPBEAR_EXTRA_ARGS=""` and `DROPBEAR_RSAKEY_DIR=/etc/dropbear`. The second line stops oe-core's read-only-rootfs hook from moving the host key to `/var/lib/dropbear`, which is volatile here; `/etc` is the persistent overlay.
- `10-devctl-require-data.conf` is a drop-in for `dropbear.socket`: `[Unit]` / `ConditionPathIsMountPoint=/data`. Dropbear stays off in a degraded boot (§8.4).

- [ ] **Step 4: Add image checks, add the packages to the image, build**

Checks: `/etc/default/dropbear` contains `-B`, does not contain `-w`, and contains `DROPBEAR_RSAKEY_DIR=/etc/dropbear`; the drop-in is present.
Add `dropbear devctl-ssh-bootstrap` to `IMAGE_INSTALL`.
Run: `make test && $KAS 'bitbake devices-controller-image'` — Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add meta-devices-controller
git commit -m "feat: Dropbear SSH with claim-on-first-login"
```

---

### Task 10: Hostname and mDNS, zram, watchdog

**Files:**
- Create: `recipes-connectivity/devctl-mdns/devctl-mdns.bb`, `files/set-hostname`, `files/devctl-mdns-hostname.service`, `files/ssh.avahi-service.xml`
- Test: `recipes-connectivity/devctl-mdns/tests/test-set-hostname.sh`
- Create: `recipes-core/base-files/base-files_%.bbappend`
- Create: `recipes-extended/zram/zram_%.bbappend`, `recipes-extended/zram/files/zram`
- Create: `recipes-core/systemd-conf/systemd-conf_%.bbappend`, `files/10-devctl-watchdog.conf`
- Modify: the image recipe, `devctl-image-checks.bbclass`, the runbook (stage 3)

**Interfaces:**
- Produces: hostname `devices-controller-<last six hex digits of the eth0 MAC>`, written once to `/etc/hostname`; fallback `devices-controller`. Packages `devctl-mdns`, `zram`.

- [ ] **Step 1: Port the hostname script and test; change the expected names**

Port `$TPL/recipes-connectivity/vpc-mdns/` keeping only the SSH service file (drop the four application services). In the script the prefix becomes `devices-controller-` and the fallback `devices-controller`. In the test, add (with the ported file's own helpers):

```sh
# name_uses_last_six_hex_of_eth0
fresh_env; fake_nic eth0 02:42:AC:A1:B2:C3; run_script
check "hostname" "devices-controller-a1b2c3" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"
```

Run: `make test` — Expected: FAIL until the prefix is changed, then PASS.

- [ ] **Step 2: Write the three small bbappends**

- `base-files`: `hostname = ""` (so the image ships no `/etc/hostname`).
- `zram`: port `$TPL/recipes-extended/zram/`; values `ZRAM_SIZE_PERCENT=50`, `ZRAM_ALGORITHM=lz4`; `RRECOMMENDS:${PN} = ""` (zram is built into the kernel).
- `systemd-conf`: port `$TPL/recipes-core/systemd-conf/`; `RuntimeWatchdogSec=16`.

- [ ] **Step 3: Complete the image and its checks**

`IMAGE_INSTALL += "devctl-network devctl-mdns zram wpa-supplicant iw"`.
Checks: the Avahi service file validates against `avahi-service.dtd` with `xmllint` (as the template's image does; needs `libxml2-native` in the image's `DEPENDS`); `/etc/hostname` is absent.
Run: `make test && $KAS 'bitbake devices-controller-image'` — Expected: PASS.

- [ ] **Step 4: Add runbook stage 3**

| Step | Pass when |
|---|---|
| `ethtool eth0`, `ip addr` | Link at 1000 Mb/s; DHCP address |
| `ip addr show wlan0`, `iw dev wlan0 link` | Associated; DHCP address |
| `cat /sys/class/net/wlan0/address` across three reboots | Same address each time, and not starting `00:e0:4c` followed by changing bytes. If it changes: stop and report; a fix task is needed (§11). |
| Both links up, `ip route` | Default route prefers `eth0` |
| `timedatectl` | Clock synchronised |
| From a PC: `ssh root@devices-controller-<id>.local` | First login prints a private key once; a second password login is refused; login with the key works |
| Reboot, then `ssh` again | Key still accepted; **no host-key-changed warning** |
| `swapon` | `zram0` active, about half of RAM |
| `cat /proc/sys/kernel/hostname` after reboot | Unchanged |
| Degraded boot (repeat the stage 2 damage step) | SSH connection is refused; serial login works |

- [ ] **Step 5: Commit, then report "gate 3 ready"**

```bash
git add meta-devices-controller docs/superpowers/runbooks
git commit -m "feat: mDNS hostname, zram swap and hardware watchdog"
```

---

### Task 11: SWUpdate, signing key and the update file

**Files:**
- Create: `scripts/gen-dev-keys.sh`
- Create: `recipes-support/swupdate/swupdate_%.bbappend`, `recipes-support/swupdate/swupdate/defconfig`
- Create: `recipes-support/devctl-update/devctl-update.bb`, `files/hwrevision.in`
- Create: `recipes-core/images/devices-controller-update.bb`, `recipes-core/images/devices-controller-update/sw-description`
- Modify: `classes/devctl-image-checks.bbclass`, the image recipe

**Interfaces:**
- Consumes: `DEVCTL_KEYS_DIR`, `DEVCTL_HW_NAME`, `DEVCTL_HW_REVISION` (Task 1); the image (Task 6).
- Produces: key files `${DEVCTL_KEYS_DIR}/swupdate-dev.key.pem` (private) and `swupdate-dev.pub.pem`.
- Produces: on the target, `/usr/share/devctl/swupdate-public.pem` and `/usr/share/devctl/hwrevision` (one line: `orange-pi-zero-plus 1.0`), both from package `devctl-update`.
- Produces: `$DEPLOY/devices-controller-update-orange-pi-zero-plus.swu`, whose description offers the selections `stable,slot-a` and `stable,slot-b` and always writes to the path `/run/devctl-update/target`. Task 12's wrapper creates that link.

- [ ] **Step 1: Write `scripts/gen-dev-keys.sh`**

Creates the keys directory, an RSA 4096 private key without passphrase, and its public key; does nothing if both exist; prints a "development keys only" warning. Run `make keys`; expected: both files exist and `git status --short` does not list them.

- [ ] **Step 2: Write the update recipe with its "must be signed" checks first**

`devices-controller-update.bb`: `inherit swupdate`; `SRC_URI = "file://sw-description"`; `IMAGE_DEPENDS = "devices-controller-image"`; `SWUPDATE_IMAGES = "devices-controller-image"`; `SWUPDATE_IMAGES_FSTYPES[devices-controller-image] = ".squashfs"`. Leave `SWUPDATE_SIGNING` unset for now. Two checks:
- before `do_swuimage` runs (a task-time check, not parse time, so other recipes still build on a machine without keys), `bb.fatal` unless `SWUPDATE_SIGNING` is `RSA` and `SWUPDATE_PRIVATE_KEY` names an existing file (message: run `make keys`);
- after `do_swuimage`, `bbfatal` unless the archive's second member is `sw-description.sig`.

Run: `$KAS 'bitbake devices-controller-update'` — Expected: FAIL, signing not configured.

- [ ] **Step 3: Write `sw-description` and switch signing on**

```
software =
{
    version = "@@DISTRO_VERSION@@";
    description = "Devices Controller firmware";

    @@DEVCTL_HW_NAME@@ = {
        hardware-compatibility: [ "@@DEVCTL_HW_REVISION@@" ];
        stable = {
            slot-a = {
                images: ( {
                    filename = "devices-controller-image-@@MACHINE@@.squashfs";
                    device = "/run/devctl-update/target";
                    type = "raw";
                    installed-directly = true;
                    sha256 = "$swupdate_get_sha256(devices-controller-image-@@MACHINE@@.squashfs)";
                } );
                bootenv: (
                    { name = "devctl_slot"; value = "A"; },
                    { name = "upgrade_available"; value = "1"; },
                    { name = "bootcount"; value = "0"; }
                );
            };
            slot-b = {
                /* identical, with devctl_slot value "B" */
            };
        };
    };
}
```

Write `slot-b` out in full. In the recipe: `SWUPDATE_SIGNING = "RSA"`, `SWUPDATE_PRIVATE_KEY = "${DEVCTL_KEYS_DIR}/swupdate-dev.key.pem"`.

- [ ] **Step 4: Write the SWUpdate bbappend and its `defconfig`**

The `defconfig` replaces meta-swupdate's (prepend this directory to `FILESEXTRAPATHS`); the recipe derives its dependencies from it:

```
CONFIG_HAVE_DOT_CONFIG=y
CONFIG_HW_COMPATIBILITY=y
CONFIG_HW_COMPATIBILITY_FILE="/usr/share/devctl/hwrevision"
CONFIG_SW_VERSIONS_FILE="/etc/sw-versions"
CONFIG_UBOOT=y
CONFIG_UBOOT_FWENV="/etc/fw_env.config"
CONFIG_UBOOT_DEFAULTENV="/etc/u-boot-initial-env"
CONFIG_SSL_IMPL_OPENSSL=y
CONFIG_HASH_VERIFY=y
CONFIG_SIGNED_IMAGES=y
CONFIG_SIGALG_RAWRSA=y
CONFIG_GUNZIP=y
CONFIG_LIBCONFIG=y
CONFIG_RAW=y
```

No web server, Lua, download, suricatta or flash handlers. In the bbappend: `SYSTEMD_AUTO_ENABLE:${PN} = "disable"` — meta-swupdate enables a daemon by default, and §8.3 says command only.

- [ ] **Step 5: Write `devctl-update.bb` (data files only, for now)**

Installs the public key (taken from `${DEVCTL_KEYS_DIR}`) and `hwrevision` (rendered from `DEVCTL_HW_NAME` and `DEVCTL_HW_REVISION`) into `${datadir}/devctl`. Runtime-depends on `swupdate`, `libubootenv-bin`, `u-boot-env`, `devctl-storage`.

- [ ] **Step 6: Add image checks, add the package, run the full build**

Checks: `/usr/share/devctl/swupdate-public.pem` and `/usr/share/devctl/hwrevision` exist; no symlink for `swupdate.service` or `swupdate.socket` under `/etc/systemd/system/`; `/etc/fw_env.config` and `/etc/u-boot-initial-env` exist.
Add `devctl-update` to `IMAGE_INSTALL`.
Run: `make build`
Expected: PASS. In `$DEPLOY`: `u-boot-sunxi-with-spl.bin`, `devices-controller-image-orange-pi-zero-plus.squashfs`, `devices-controller-update-orange-pi-zero-plus.swu`.
Run: `cpio -it < $DEPLOY/devices-controller-update-orange-pi-zero-plus.swu`
Expected, in this order: `sw-description`, `sw-description.sig`, `devices-controller-image-orange-pi-zero-plus.squashfs`.

- [ ] **Step 7: Commit**

```bash
git add scripts meta-devices-controller
git commit -m "feat: SWUpdate, development signing key and signed update file"
```

---

### Task 12: Update command and boot confirmation

**Files:**
- Create: `recipes-support/devctl-update/files/devctl-update`, `files/confirm-boot`, `files/devctl-confirm-boot.service`
- Test: `recipes-support/devctl-update/tests/test-devctl-update.sh`, `tests/test-confirm-boot.sh`
- Modify: `recipes-support/devctl-update/devctl-update.bb`, the runbook (stage 4)

**Interfaces:**
- Consumes: `devctl-slot running|other|rootdev|partition` (Task 5); `fw_printenv -n <name>` and `fw_setenv` (libubootenv); the `.swu` selections and `/run/devctl-update/target` (Task 11); the `/data` mount-point rule (Task 6).
- Produces: `/usr/sbin/devctl-update <file.swu>`. Seams: `DEVCTL_SLOT_BIN`, `DEVCTL_RUN_DIR` (default `/run/devctl-update`), `DEVCTL_PUBKEY` (default `/usr/share/devctl/swupdate-public.pem`). It refuses, with exit 2, a one-line reason on stderr and **without running `swupdate`**, when: the argument is missing or not a readable file; the running slot is unknown; `upgrade_available` is `1`; `bootcmd` cannot be read from the environment or is empty; the other slot's partition is not found on the boot disk; that partition is the mounted root. Otherwise it links `$DEVCTL_RUN_DIR/target` to the partition, runs `swupdate -v -k "$DEVCTL_PUBKEY" -e stable,slot-<a|b> -i <file>`, removes the link, and exits with `swupdate`'s status. On success it prints `Installed to slot <X>. Reboot to try it.`
- Produces: `/usr/libexec/devctl/confirm-boot`, run by `devctl-confirm-boot.service` (`Type=oneshot`, `After=multi-user.target`, `WantedBy=multi-user.target`). Seams: `DEVCTL_SLOT_BIN`, `DEVCTL_DATA_MOUNT` (default `/data`). It writes the environment only when all hold: `upgrade_available` is `1`; the running slot equals `devctl_slot`; `DEVCTL_DATA_MOUNT` is a mount point. Then it sets `upgrade_available=0` and `bootcount=0` in **one** `fw_setenv -s -` call. In every other case it calls `fw_setenv` zero times and exits 0.

Confirm the script-file syntax `fw_setenv -s` expects in libubootenv 0.3.7 (`libuboot_load_file` in `src/uboot_env.c`) before writing the call.

- [ ] **Step 1: Write the failing tests**

Stubs on `PATH`: `fw_printenv` answers from `STUB_ENV_<name>` variables and fails for an unset name; `fw_setenv` and `swupdate` log their arguments and standard input; `devctl-slot` is a stub answering from `STUB_SLOT_*`.

`test-devctl-update.sh`:

| Test | Setup | Expect |
|---|---|---|
| installs to B from A | running A, env readable, `upgrade_available=0` | `swupdate` called once with `-e stable,slot-b`, `-k <pubkey>`, `-i <file>`; link pointed at the `rootfs_b` node while it ran; link gone afterwards; exit 0 |
| installs to A from B | running B | `-e stable,slot-a` |
| refuses during a trial | `upgrade_available=1` | exit 2; `swupdate` not called; message mentions the trial |
| refuses without a saved environment | `fw_printenv -n bootcmd` fails | exit 2; `swupdate` not called |
| refuses unknown slot | `devctl-slot running` exits 1 | exit 2; `swupdate` not called |
| refuses missing partition | `devctl-slot partition rootfs_b` exits 1 | exit 2; `swupdate` not called |
| refuses the running root | partition equals `rootdev` | exit 2; `swupdate` not called |
| refuses a missing file | no argument; nonexistent path | exit 2; `swupdate` not called |
| passes failure through | `swupdate` exits 1 | exit 1; link removed; no "Installed" line |

`test-confirm-boot.sh`:

| Test | Setup | Expect |
|---|---|---|
| no trial, no write | `upgrade_available=0` | `fw_setenv` not called; exit 0 |
| confirms a good trial | `upgrade_available=1`, running B, `devctl_slot=B`, data mounted | `fw_setenv` called exactly once with `-s`, input sets `upgrade_available` to `0` and `bootcount` to `0` |
| wrong slot stays open | running A, `devctl_slot=B` | `fw_setenv` not called; exit 0 |
| degraded stays open | data not a mount point | `fw_setenv` not called; exit 0 |
| unreadable environment | `fw_printenv` fails | `fw_setenv` not called; exit 0 |

- [ ] **Step 2: Run to see them fail**

Run: `make test` — Expected: FAIL, scripts not found.

- [ ] **Step 3: Write the two scripts and the service unit**

- [ ] **Step 4: Run the tests**

Run: `make test` — Expected: PASS.

- [ ] **Step 5: Install them from `devctl-update.bb`, enable the service, rebuild**

Add to the image checks: `devctl-confirm-boot.service` is enabled.
Run: `make build` — Expected: PASS, three outputs present.

- [ ] **Step 6: Add runbook stage 4**

| Step | Pass when |
|---|---|
| `md5sum /dev/mtd0`, reboot twice, again | Identical: no flash write on a normal boot |
| Copy the `.swu` to `/data`, `devctl-update /data/<file>`, reboot | Runs slot B; after boot `fw_printenv upgrade_available` is `0` |
| Update again | Back on slot A |
| `devctl-update` twice without a reboot in between | The second run refuses |
| An `.swu` with one byte changed; an `.swu` built with another key | Both refused; slot and environment unchanged |
| Install, then before rebooting overwrite the start of the new slot with zeros | U-Boot cannot load it and returns to the old slot at once |
| Install an image whose `init` is broken (owner builds one for this test) | After three failed attempts U-Boot returns to the old slot; `devctl_slot` is back, `upgrade_available` is `0` |
| Cut power in the middle of `devctl-update` | The board boots the slot it was running |
| Install, then damage `data` as in stage 2 before rebooting | Boots degraded on the new slot; `upgrade_available` stays `1`; after three attempts U-Boot returns to the old slot |
| From U-Boot erase the environment (`sf erase 0x180000 0x20000`), boot, run an update, reboot | Runs the new slot; in U-Boot `printenv bootcmd` is present |
| Update with `/data` holding a claimed SSH key | Key, hostname and Wi-Fi settings survive |
| `systemctl is-enabled swupdate` | Not enabled; no listening port (`netstat -ltn` shows only SSH) |
| `echo c > /proc/sysrq-trigger`; then stop systemd with `kill -STOP 1` | Reboot about 10 s after the panic; watchdog reset within about 16 s of the stop |

- [ ] **Step 7: Commit, then report "gate 4 ready"**

```bash
git add meta-devices-controller docs/superpowers/runbooks
git commit -m "feat: update command and boot confirmation service"
```

---

### Task 13: README, CLAUDE.md and final acceptance of the build

**Files:**
- Create: `README.md`, `CLAUDE.md`
- Modify: the runbook (cross-check)

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Write `README.md`**

Follow the shape of `../vacuum_pump_controller/README.md`. Sections: what this is and the hardware; build status (what is build-verified, what is hardware-verified, taken from the runbook's recorded results and nothing else); prerequisites (Docker; `sunxi-tools`, `picocom`, `lrzsz` on the PC); build commands; outputs table; storage map (SPI and SSD, from §8.1); flashing U-Boot (FEL, fallback, from the prompt); provisioning the SSD (UART and network, with the recorded timings); first login and the SSH claim; Wi-Fi credentials file; updating and how rollback works; resetting the U-Boot environment after a U-Boot update (`env default -a`, `saveenv`, and that this sets the slot back to `A`); recovery (degraded boot, serial console, re-provision); known limits (one provisioned disk assumed by U-Boot; no watchdog between U-Boot and systemd; development keys and empty root password until claimed).

- [ ] **Step 2: Write `CLAUDE.md`**

Short: the commands (`make test`, `make dump`, `make build`, the `KAS` form); builds only in the container; the Global Constraints of this plan as standing rules; "hardware claims need a runbook result"; where the spec, plan and runbook live; the template is another board.

- [ ] **Step 3: Cross-check the runbook against §9**

Every bullet of §9's hardware list maps to at least one runbook step; add any that is missing. Add a results header (date, board, U-Boot size, image size, transfer times).

- [ ] **Step 4: Final verification from a clean tree**

Run: `git status --short` — Expected: clean apart from this task's files.
Run: `make test && make clean && make build`
Expected: tests PASS; build PASS; the three outputs exist with the exact names in Global Constraints.
Run: `git ls-files | grep -E 'keys/|wifi-credentials\.env$'` — Expected: only `wifi-credentials.env.example`.

- [ ] **Step 5: Commit**

```bash
git add README.md CLAUDE.md docs
git commit -m "docs: README, CLAUDE.md and acceptance runbook"
```
