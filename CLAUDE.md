# CLAUDE.md

Base firmware (Yocto Wrynose) for an Orange Pi Zero Plus on the NAS expansion
board: U-Boot in SPI flash, A/B SquashFS slots and a data partition on a USB
SSD, SWUpdate. `README.md` is the owner's guide; this file is for whoever
changes the repository.

## Commands

```sh
make test     # shell tests, Python unit tests, layer lint (no board, no Docker)
make dump     # fetch and parse the layers, print the configuration
make build    # keys + make test + full build (hours the first time)
make clean    # rm -rf build; keeps downloads/ and sstate-cache/
```

`KAS` form, to run any command in the build container (write it out in full;
zsh does not split a `$KAS` variable):

```
DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c '<command>'
```

Without the two variables the downloads and the cache land inside `build/` and
`make clean` deletes them. Deployed files land in
`build/tmp/deploy/images/orange-pi-zero-plus/`.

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
- No personal data in files: no personal names, e-mail addresses, host names
  or home-directory paths.
- Never use `git clean`; never delete `downloads/` or `sstate-cache/`.

## Hardware claims need a runbook result

A successful build proves nothing about the board. Never write that something
works on the board unless a result is recorded in the runbook. Say what was
built and which checks passed. The runbook's result fields are for the owner.

## Where things are

- Spec (the reason behind a requirement): `docs/superpowers/specs/2026-12-13-base-firmware-design.md`
- Plan: `docs/superpowers/plans/2026-12-13-base-firmware.md`
- Hardware acceptance runbook: `docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md`
  (the single source for the commands the owner types)

## The template is another board

`../vacuum_pump_controller` (an Orange Pi Zero H2+ with RAUC) is the template
this layer was modelled on. It is read-only reference: never modify it.
Porting a file from it means renaming `vpc`/`VPC_` to `devctl`/`DEVCTL_` and
`${WORKDIR}/<file>` to `${UNPACKDIR}/<file>`; nothing board-level in it is
proven on this board.
