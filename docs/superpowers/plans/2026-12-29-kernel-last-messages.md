# The kernel's last messages: implementation plan

**Goal:** after a crash or a freeze, the next start puts the kernel's messages from
before it into the log on the SSD.

**Spec:** `docs/superpowers/specs/2026-12-29-wifi-access-point-design.md`, section 7
(part 2), with the result of the test that decided it.

**How it works:** the kernel writes every console message to 512 KiB of reserved RAM
as well (`ramoops`). At the next start they appear as files in `/sys/fs/pstore`, and
`systemd-pstore.service` copies them into the journal and deletes them there.

**Constraints:** the standing rules of `CLAUDE.md`. In particular: the check first and a
build that fails on it; the device-tree change is a patch from `git format-patch`; no
claim about the board without a runbook result. Executed inline, in the owner's
checkout, on the branch `kernel-last-messages`; one review of the whole branch by a
fresh reviewer (Fable) at the end.

**No reflash.** U-Boot, its environment and the partitions stay as they are. The older
slot does not know the reserved memory and uses it like any other: after a start of
that slot there are no old messages, or the kernel finds them invalid and drops them.

## Values

| What | Value | Why |
|---|---|---|
| Address | `0x50000000` | exact in both restarts of the test; the FIT is loaded at `0x4B000000`, which leaves it 80 MiB |
| Size | `0x80000` (512 KiB) | the two below |
| `console-size` | `0x40000` (256 KiB) | all messages of a start, several times over |
| `record-size` | `0x10000` (64 KiB) | four records for crashes the kernel notices |
| `ecc-size` | `16` | corrects single wrong bytes on a hot board |

## Review focus

- A start with nothing kept (power was off, or the older slot ran before): no failed
  unit, no error.
- The service runs before `/var/lib` can be written: without the drop-in it fails at
  every restart.
- A degraded start, without `/data`: the messages go to the log in RAM, and no unit fails.
- The kernel's own memory use while starting: the reserved area must not overlap the
  kernel, the device tree or the FIT.
- Nothing secret goes to the log that was not there before: these are the messages the
  serial console shows.

## Task 1: the kernel

**Files** (under `meta-devices-controller/recipes-kernel/linux/`): modify
`linux-mainline_%.bbappend` and `files/devctl.cfg`; create
`files/0005-….patch` (named by `git format-patch`).

- [ ] The checks first. Add `CONFIG_PSTORE=y`, `CONFIG_PSTORE_RAM=y` and
  `CONFIG_PSTORE_CONSOLE=y` to `DEVCTL_REQUIRED_CONFIG`. Add
  `/reserved-memory/ramoops@50000000:compatible=ramoops` to `DEVCTL_KERNEL_DT_STRINGS`,
  and a list for numbers beside it, `DEVCTL_KERNEL_DT_NUMBERS`
  (`<node>:<property>=<hex>[,<hex>]`, read with `fdtget -t x`), with `reg=50000000,80000`,
  `console-size=40000`, `record-size=10000` and `ecc-size=10`.
- [ ] Run `bitbake -c devctl_config_assert linux-mainline`. Expected: FAIL, naming
  `CONFIG_PSTORE_RAM` and `CONFIG_PSTORE_CONSOLE` (`CONFIG_PSTORE` is on already).
- [ ] Add the three lines to `devctl.cfg` with a comment. Run
  `bitbake -c devctl_dtb_assert linux-mainline`. Expected: the configuration passes, the
  device tree FAILS for the five new entries and no other.
- [ ] Make the patch in the kernel's source tree: the node `reserved-memory` in
  `sun50i-h5-orangepi-zero-plus.dts` with the child `ramoops@50000000` and the values
  above. Add it to `SRC_URI`.
- [ ] Run it again. Expected: both checks pass, and so do `devctl_cpu_speed_assert` and
  `devctl_size_assert`.
- [ ] Commit.

## Task 2: from the RAM into the log

**Files** (under `meta-devices-controller/`): modify
`classes/devctl-image-checks.bbclass` and `recipes-core/devctl-journal/devctl-journal.bb`;
create `recipes-core/systemd/systemd_%.bbappend`
(`PACKAGECONFIG:append:orange-pi-zero-plus = " pstore"`) and, in
`recipes-core/devctl-journal/files/`:

| File | Installed as | Lines that count |
|---|---|---|
| `10-devctl-pstore.conf` | `${systemd_unitdir}/pstore.conf.d/` | `Storage=journal`, `Unlink=yes` |
| `10-devctl-no-state-directory.conf` | `${systemd_system_unitdir}/systemd-pstore.service.d/` | `StateDirectory=` (empty) |

- [ ] Add `devctl_check_pstore`, called after `devctl_check_journal_on_data`. It fails
  unless the lines of the table are in their files, exactly; the program
  `systemd-pstore` is in the image; `sysinit.target` wants `systemd-pstore.service`; and
  no other `pstore.conf` or `pstore.conf.d/*.conf`, in `${systemd_unitdir}` or
  `${sysconfdir}/systemd`, sets `Storage=` or `Unlink=` to something else.
- [ ] Run `bitbake devices-controller-image`. Expected: FAIL with the problems of the new
  check and of no other.
- [ ] Write the `.bbappend`, the two files and the recipe's lines. Run it again (systemd is
  built anew). Expected: all checks pass.
- [ ] Prove the check on copies of the finished files, each with one thing wrong: a line
  missing, `Storage=external` in a second file, the drop-in missing, the service not
  wanted, the program missing. Expected: every copy refused, the right one accepted.
- [ ] Run `systemd-analyze verify` of the PC on the service with its drop-in. Expected: no
  complaint about the unit itself.
- [ ] Commit.

## Task 3: documents

- [ ] Runbook: step 3.27, "The kernel's messages survive a crash", and its row in the
  gate 3 summary. The kept messages are read with
  `journalctl -b -u systemd-pstore -o cat --output-fields=FILE --no-pager`.

| Part | Do | Must see |
|---|---|---|
| 1. The memory | `dmesg \| grep ramoops`, `grep 50000000 /proc/iomem`, `systemctl --failed` | `using 0x80000@0x50000000, ecc: 16`; the area is reserved; no failed unit |
| 2. A normal restart | `reboot` | the kept messages end with `reboot: Restarting system`, which the log of that start does not have |
| 3. A crash the kernel notices | `sync`, `echo devctl-test-3 > /dev/kmsg`, at once `echo c > /proc/sysrq-trigger` | a restart after 10 s; `PStore dmesg-ramoops-0` and `PStore console-ramoops-0` in the log, both with `devctl-test-3` and `Kernel panic` |
| 4. A stop the kernel does not notice | `sync`, `echo devctl-test-4 > /dev/kmsg`, at once `kill -SEGV 1` | a restart by the watchdog; only `PStore console-ramoops-0`, with `devctl-test-4` |
| 5. Power off for a minute | the owner | a normal start, no kept messages, no failed unit |

- [ ] README: how to look at the messages after an unexplained restart, and the limits
  (not after a power cut; the messages of a start up to the copying are only in the log).
- [ ] `CLAUDE.md`, "Values shared between files": the address and sizes (kernel patch 0005,
  `linux-mainline_%.bbappend`, runbook 3.27).
- [ ] Commit.

## Task 4: build, review, board

- [ ] `make build`. Expected: all tests and checks pass.
- [ ] Review of the whole branch by a fresh Fable reviewer; one fix pass.
- [ ] **Ask the owner**, then install. The update goes into slot A and replaces the image
  from before the access point.
- [ ] Run 3.27: parts 1 to 4 by Claude Code, after asking for the crash and the stop;
  part 5 by the owner. Record the results.
- [ ] **Ask the owner**, then push and open the pull request.
