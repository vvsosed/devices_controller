# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Base firmware (Yocto Wrynose) for an Orange Pi Zero Plus on the NAS expansion
board: U-Boot in SPI flash, A/B SquashFS slots and a data partition on a USB
SSD, SWUpdate. `README.md` is the owner's guide; this file is for whoever
changes the repository.

## Commands

```sh
make test     # shell tests, Python unit tests, layer lint (no board, no Docker)
make dump     # fetch and parse the layers, print the configuration
make keys     # development signing key pair, once; does nothing if it exists
make build    # keys + make test + full build (hours the first time)
make shell    # interactive build shell in the container, bitbake available
make clean    # rm -rf build; keeps downloads/ and sstate-cache/
```

One test, or one group:

```sh
sh meta-devices-controller/recipes-core/devctl-storage/tests/test-devctl-slot.sh
(cd meta-devices-controller/lib && python3 -B -m unittest -k render devctl.tests.test_wificreds)
sh scripts/lint-layer.sh
```

Run a shell test in the foreground: some send signals that a background job
ignores, and then fail. `make test` resets the signals itself
(`env --default-signal sh <test>`).

`KAS` form, to run any command in the build container (write it out in full;
zsh does not split a `$KAS` variable):

```
DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c '<command>'
```

Useful commands: `bitbake devices-controller-image devices-controller-update`
(the two targets of `make build`), and, after a change to a kernel
configuration line, `bitbake -c devctl_config_assert linux-mainline` (the same
task exists for `u-boot` and `swupdate`), which stops before the compile. It
checks only the lines listed in `DEVCTL_REQUIRED_CONFIG`. Kconfig silently drops
a setting whose dependencies are not met, so a line added to `devctl.cfg`,
`devctl-uboot.cfg` or SWUpdate's `defconfig` goes into that list too.

Without the two variables the downloads and the cache land inside `build/` and
`make clean` deletes them. Deployed files land in
`build/tmp/deploy/images/orange-pi-zero-plus/`.

## Architecture

The layer adds little code of its own: shell scripts that run on the board,
`.bbappend`s on upstream recipes, and checks that stop the build. What takes
several files to see is how a boot and an update pass from one to the next.

**Boot.** U-Boot (SPI flash; its logic is hush script in `devctl-uboot.env`)
finds the USB disk that has a partition `rootfs_a`, loads `/boot/fitImage` from
the SquashFS of the slot `devctl_slot` names, and passes the root by PARTUUID
and `devctl.slot=`. The kernel starts our pre-init (`files/devctl-preinit.sh.in`)
as `/sbin/init`: `devctl-slot` finds the partition `data` on the boot disk,
`data-prepare` formats it only if it is blank and mounts it on `/data`, then the
`/etc` overlay goes on top and the real init, systemd, starts.

**Degraded boot.** If any of that fails the boot goes on without `/data`.
Everything relies on one rule: `/data` is a mount point if and only if
persistent storage works. Units that need it have
`ConditionPathIsMountPoint=/data`; Dropbear is one of them, so SSH is off and
the serial console is the way in.

**Update.** `devctl-update` checks the state, links `/run/devctl-update/target`
to the partition of the slot that is not running, and runs `swupdate` with the
selection `stable,slot-a` or `stable,slot-b`. `sw-description` writes the image
to that link and sets `devctl_slot`, `upgrade_available=1`, `bootcount=0`. U-Boot
now counts every start. `confirm-boot` ends the trial once the system is up and
`/data` is mounted; otherwise U-Boot goes back to the other slot after
`bootlimit` starts. A degraded boot on trial restarts itself, so that U-Boot
gets there without anyone present.

**Values shared between files.** Few checks keep these in step, and a stale one
can stop the board from starting. Change every place, and `git grep` the value
first: README, runbook and tests repeat them too, and this list is not complete.

A consistent repository is still not enough, because the parts of a board change
at different times: U-Boot and its environment only when the owner reflashes and
resets it, the partition table only at provisioning, the slot image with an
update, and that update is installed by the *old* image's `devctl-update`. So a
change must work against the old counterpart on a board that gets it as an
update file, or README and runbook need a reflash or provisioning step.

- Every line of `devctl.cfg`, `devctl-uboot.cfg` and SWUpdate's `defconfig`:
  repeated in `DEVCTL_REQUIRED_CONFIG` of the matching `.bbappend`.
- `devctl_slot`, `upgrade_available`, `bootcount`: `devctl-uboot.env`,
  `sw-description`, `devctl-update`, `confirm-boot`,
  `devctl-image-checks.bbclass`. `bootlimit`: `devctl-uboot.env`, `confirm-boot`.
- `devctl.slot=` on the kernel command line: `devctl_try` in `devctl-uboot.env`,
  `devctl-slot`.
- The flash layout. Environment offsets and sizes: `devctl-uboot.cfg`,
  `DEVCTL_REQUIRED_CONFIG` in `u-boot_%.bbappend`, `fw_env.config`. The end of the
  U-Boot area, which is where the environment starts: `DEVCTL_UBOOT_MAX_SIZE` in
  `u-boot_%.bbappend` (decimal) and the limit in `devctl_flash_uboot` in
  `devctl-uboot.env` (hexadecimal). If only the offsets move, no check fails,
  and a large U-Boot overwrites its environment.
- The GPT names `rootfs_a`, `rootfs_b`, `data`: several commands in
  `devctl-uboot.env` (`devctl_gpt`, `devctl_find_disk`,
  `devctl_try_part_of_slot`, `devctl_prov_write`), `devctl-preinit.sh.in`, and
  `devctl-update`, which builds the name as `rootfs_$other_lower`.
- `/run/devctl-update/target` and the selections `stable,slot-a` and
  `stable,slot-b`: `sw-description`, and `devctl-update` (the path as
  `DEVCTL_RUN_DIR` plus `target`).
- The kernel size limit of `bootm`: `CONFIG_SYS_BOOTM_LEN` in
  `u-boot_%.bbappend`, `DEVCTL_KERNEL_BOOTM_LEN` in `linux-mainline_%.bbappend`.
- The journal's place and settings (`recipes-core/devctl-journal/files/`): the mount
  unit, whose file name is its mount point, the drop-in for
  `systemd-journal-flush.service`, `devctl_check_journal_on_data`, README, runbook
  3.22. The drop-in does two things: it brings the mount in (the unit is not enabled),
  and it keeps the journal out of the RAM disk when the mount fails.
- The RAM that keeps the kernel's messages, 512 KiB at `0x50000000`: kernel patch
  0005, `DEVCTL_KERNEL_DT_STRINGS` and `DEVCTL_KERNEL_DT_NUMBERS` in
  `linux-mainline_%.bbappend`, README, runbook 3.27. U-Boot must load nothing there:
  the FIT starts at `devctl_fit_addr` in `devctl-uboot.env`, 80 MiB below, and no check
  compares the two.
- How those messages get into the log: `systemd_%.bbappend`, the two files
  `10-devctl-pstore.conf` and `10-devctl-no-state-directory.conf` in
  `recipes-core/devctl-journal/files/`, `devctl_check_pstore`, README, runbook 3.27.
- The Wi-Fi interfaces. `home0` (the dongle): `10-home0.link`, `25-home0.network`,
  the `.device.wants` link and the configuration's name in `devctl-network.bb`,
  `devctl_check_network`, README, runbook. `ap0` (the built-in adapter): `if2name=` in
  `rtl8189fs_git.bb`, `30-ap0.network`, the same places of `devctl-network.bb`,
  `devctl_check_wifi_driver_options`, `devctl_check_network`, `wifi-load-test.sh`
  (both names), README, runbook.
- The access point's address, `192.168.77.1`: `30-ap0.network`, `resolved-ap0.conf`,
  `devctl_check_network`, README, runbook (4.7 has it in hexadecimal). Its channel, 1
  (2412 MHz): `wpa_supplicant-ap0.conf.in`, its unit test, `devctl_check_network`,
  README, runbook 3.23.
- The older slot joins the home network as `wlan0`, with files of its own: do not reuse
  the names `wpa_supplicant-wlan0.conf` and `25-wireless.network`, and keep the mask of
  `wpa_supplicant@wlan0.service` (the `/etc` overlay is shared by both slots).
- The CPU's speeds (408, 648, 816 MHz): kernel patch 0003,
  `DEVCTL_KERNEL_CPU_SPEEDS` in `linux-mainline_%.bbappend`, README, runbook
  3.21. Nothing sets the CPU's voltage, so no speed above 816 MHz before the
  device tree describes the supply (the throttling design, sections 3 and 4).
- The CPU's temperature limits (80 °C, over again below 78 °C; shutdown at
  100 °C) come from the kernel's own H5 file. `do_devctl_cpu_speed_assert` in
  `linux-mainline_%.bbappend`, README and the simulated temperatures of runbook
  3.21 repeat them: a kernel update that changes them stops the build.

**`/etc` and `/root` outlive an update.** Their overlays are on `/data`, shared by
both slots: a file changed on the board hides the same file of a newer image.
"The new default does not show up" is usually this. The journal is on `/data` too
(`/data/log/journal`): `journalctl` without `-b` also shows the starts of the
other slot and of older images.

**Checks that stop the build**, the main ones:

- `devctl-config-assert.bbclass`: exact `.config` lines, listed in
  `DEVCTL_REQUIRED_CONFIG` (kernel, U-Boot, SWUpdate). It cannot say that an
  option is off; for SWUpdate `DEVCTL_EXCLUDED_CONFIG` does;
- `devctl_dtb_assert`, `devctl_size_assert` in the kernel and U-Boot
  `.bbappend`s;
- `devctl_cpu_speed_assert` in the kernel's: the CPU's speeds, no CPU supply, and
  the link from the 80 °C limit to the CPU;
- `devctl-image-checks.bbclass`: the finished root file system. Add a function
  `devctl_check_<what>` and call it from `devctl_image_checks`, after reading the
  class's header: reach files only through `devctl_image_path` (the image has
  absolute links that would lead to the build host), report with
  `devctl_check_failed`, and mind that BitBake runs shell functions with `set -e`;
- `devctl_swu_check` in `devices-controller-update.bb`: members and signature of
  the update file.

**Traps in the code:**

- Shell functions in recipes and classes go through BitBake's parser, which
  does not handle `$((...))`: use `expr`.
- `devctl-preinit.sh.in` is a Python `str.format` template (a literal brace is
  doubled) and runs as PID 1: no `set -e`, no `set -u`, no `exit`, every path
  ends at the `exec`.
- Host tests run under the host's `sh`: bash on some machines, dash in CI. The
  board has BusyBox ash, whose tools have fewer options than GNU's.

## Standing rules

- `main` changes only through a pull request on GitHub, merged by squash; the
  branch is deleted after the merge, so start the next one from the updated
  `main`. The check `host tests` (`.github/workflows/ci.yml`, `make test`) must
  pass. It does not run the Yocto build: run `make build` on the build host
  when a change touches the layer.
- Builds run only through `scripts/kas-container` (Docker). Never run bitbake
  on the host. Never edit files inside the upstream layer directories
  (`bitbake/`, `openembedded-core/`, `meta-*` other than `meta-devices-controller/`).
- Yocto release Wrynose; every layer on branch `wrynose`, bitbake on `2.18`,
  each pinned to a commit in `kas/devices-controller.lock.yml`.
- Names: layer `meta-devices-controller`, distro `devctl`, machine
  `orange-pi-zero-plus`, recipe and script prefix `devctl-`, image
  `devices-controller-image`, update `devices-controller-update`.
- The three outputs keep exactly these names: `u-boot-sunxi-with-spl.bin`,
  `devices-controller-image-orange-pi-zero-plus.squashfs`,
  `devices-controller-update-orange-pi-zero-plus.swu`.
- SPI NOR (2 MB): U-Boot image at `0x000000`, at most 1.5 MiB (1572864 bytes);
  environment at `0x180000`, redundant copy at `0x190000`, size `0x4000`,
  sector `0x1000`. SSD GPT: `rootfs_a` 3 GiB, `rootfs_b` 3 GiB, `data` the rest;
  the first starts at 1 MiB, so every partition is on a 1 MiB boundary.
- U-Boot environment variables: `devctl_slot` (`A`/`B`), `upgrade_available`,
  `bootcount`, `bootlimit=3`. Kernel argument: `devctl.slot=A` or `devctl.slot=B`.
- Never a fixed disk node (`/dev/sdX`): find partitions by GPT name or
  partition UUID.
- No SPI flash write on a normal boot. Updates never touch U-Boot and never
  write the running slot.
- No initramfs. Everything needed to reach a USB disk is built into the
  kernel. `rootwait` stays on the command line.
- SquashFS is gzip-compressed. systemd is PID 1, userland is BusyBox. The
  posture is development: empty root password until the device is claimed.
- Kernel device-tree changes are patches made with `git format-patch` from the
  real source tree, never written by hand.
- Shell scripts are POSIX sh (BusyBox ash). Logic gets a host test under
  `tests/test-*.sh` (`set -eu`, temp dir, stubs on `PATH`, environment
  variables for every path the script touches). Configuration is checked by
  build-time assertions: add the assertion first, see the build fail, then
  make the change.
- Changing `devctl-uboot.env` means the owner must reflash U-Boot and run
  `env default -a`, `saveenv` (README, "Resetting the U-Boot environment").
- Secrets stay out of git: signing keys (`meta-devices-controller/files/keys/`)
  and `wifi-credentials.env` are git-ignored. Never open, print, copy or quote
  a `wifi-credentials.env` (use the `.example`) or the body of a private key,
  and never create a `wifi-credentials.env`.
- Build in the owner's checkout, not in a fresh clone or a git worktree. Those have
  no signing key and no Wi-Fi credentials: `make build` there makes a new key, and
  boards refuse its update files.
- Never publish a built image, an update file, `build/` or `sstate-cache/`
  (a GitHub release or a CI artifact, for example): they hold the Wi-Fi
  passphrase in clear.
- No personal data in files: no personal names, e-mail addresses, host names
  or home-directory paths.
- Never use `git clean`; never delete `downloads/` or `sstate-cache/`.

## Hardware claims need a runbook result

A successful build proves nothing about the board. Never write that something
works on the board unless a result is recorded in the runbook. Say what was
built and which checks passed. The runbook's result fields are for the owner.

## Where things are

- Specs (the reason behind a requirement): `docs/superpowers/specs/`, the base
  firmware in `2026-12-13-base-firmware-design.md`, the clock module (TinyRTC)
  in `2026-12-25-tinyrtc-clock-design.md`, the CPU slowing down when hot in
  `2026-12-26-cpu-thermal-throttling-design.md`, the log on the SSD in
  `2026-12-27-journal-on-ssd-design.md`, the access point and the Wi-Fi dongle in
  `2026-12-29-wifi-access-point-design.md`, whose section 7 is about keeping the
  kernel's last messages
- Plans: `docs/superpowers/plans/`, same names without `-design`
- Hardware acceptance runbook: `docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md`
  (the single source for the commands the owner types)

## The template is another board

`../vacuum_pump_controller` (an Orange Pi Zero H2+ with RAUC) is the template
this layer was modelled on. It is read-only reference: never modify it.
Porting a file from it means renaming `vpc`/`VPC_` to `devctl`/`DEVCTL_` and
`${WORKDIR}/<file>` to `${UNPACKDIR}/<file>`; nothing board-level in it is
proven on this board.
