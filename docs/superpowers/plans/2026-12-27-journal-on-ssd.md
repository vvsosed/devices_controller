# The log on the SSD: implementation plan

**Goal:** the log survives a restart, with a limit of 500 MB.

**Spec:** `docs/superpowers/specs/2026-12-27-journal-on-ssd-design.md`

**Constraints:** the standing rules of `CLAUDE.md`. In particular: the check first
and a build that fails on it; units that need `/data` have
`ConditionPathIsMountPoint=/data`; no claim about the board without a runbook
result. Executed inline, in the owner's checkout, on the branch `journal-on-ssd`.

## Review focus

- Without `/data` the board starts as before and logs in RAM, with no failed unit.
- If the mount fails, the log stays in `/run` (64 MB) and does not go to the RAM
  disk `/var/volatile` (500 MB).
- A later systemd or oe-core setting that changes the storage or the limit stops
  the build.
- `/data` is still unmounted cleanly when the board shuts down.
- Nothing secret is in the log, which now stays: no private key, no Wi-Fi
  passphrase.

## Task 1: the check, then the recipe

**Files** (under `meta-devices-controller/`):

- Modify: `classes/devctl-image-checks.bbclass`,
  `recipes-core/images/devices-controller-image.bb` (`IMAGE_INSTALL += "devctl-journal"`)
- Create: `recipes-core/devctl-journal/devctl-journal.bb` and, in its `files/`:

| File | Installed as | Lines that count |
|---|---|---|
| `var-volatile-log-journal.mount` | `${systemd_system_unitdir}/` | `ConditionPathIsMountPoint=/data`, `What=/data/log/journal`, `Where=/var/volatile/log/journal`, `Type=none`, `Options=bind` |
| `10-devctl-journal-on-data.conf` | `${systemd_system_unitdir}/systemd-journal-flush.service.d/` | `RequiresMountsFor=/var/volatile/log/journal` |
| `10-devctl-journal.conf` | `${systemd_unitdir}/journald.conf.d/` | `Storage=auto`, `SystemMaxUse=500M`, `SyncIntervalSec=1min` |

The recipe is `allarch` and has no program, so there is no host test. The mount
unit has no `[Install]` section: the flush service brings it in.

- [ ] Add `devctl_check_journal_on_data`, called after `devctl_check_volatile_log`.
  It fails unless
  - every line of the table is in its file, exactly;
  - `systemd-journal-flush.service` is in the image and in
    `sysinit.target.wants`;
  - each of the three settings has this value wherever it is set: `journald.conf`
    and `journald.conf.d/*.conf`, in `${nonarch_libdir}/systemd` and
    `${sysconfdir}/systemd` (as `devctl_check_watchdog` does it).
- [ ] Run `bitbake devices-controller-image`. Expected: FAIL in `do_image`, with the
  problems of the new check and of no other.
- [ ] Write the recipe with its three files; add it to the image. Each file starts
  with a comment that says why it is there.
- [ ] Run it again. Expected: all checks pass.
- [ ] Prove the check: run the function on copies of the three files, each copy
  with one thing wrong (a line missing, `500M` changed, a second file that sets
  `Storage=volatile`, the drop-in missing, the service not wanted). Expected: every
  copy is refused, the right one accepted.
- [ ] Run `systemd-analyze verify` of the PC on the mount unit. Expected: no
  complaint about the unit itself.
- [ ] Correct the comments that say the log is lost at a restart:
  `devctl_check_volatile_log`, `devctl_check_one_log_daemon`, and `claim` line 293
  (comment only; what it logs has no secret in it).
- [ ] Commit.

## Task 2: documents

- [ ] Runbook: step 3.22, "The log survives a restart", and its row in the gate 3
  summary. Its parts:

| Part | Do | Must see |
|---|---|---|
| 1. Where the log is | `/proc/mounts`; the line of `systemd-journald` with `System Journal`; `systemctl --failed` | `/data`'s partition at `/var/volatile/log/journal`; `max 500M`; no failed unit |
| 2. A normal restart | `logger -t devctl-test`, `reboot`, `journalctl -b -1 -t devctl-test`, `journalctl --list-boots` | the line; at least two starts; `/data` clean at the start (no journal recovery in `dmesg`) |
| 3. A sudden restart | a line, 70 s, a second line, at once `echo b > /proc/sysrq-trigger` | the first line; the second may be missing; no failed unit |
| 4. Without `/data`, and with a mount that fails | on the running board, with a drop-in in `/run/systemd/system` for the mount unit: first a condition that is not met, then a `What=` that cannot be mounted; restart the flush service each time, then clean up | both times new lines are in `/run/log/journal`, nothing is in `/var/volatile`; after the cleaning up they are on the SSD again |
| 5. With the next update | `journalctl --list-boots` after it | the starts of the other slot too |

- [ ] README: the storage map, a short section "Reading the log", the build check,
  the known limits (a kernel crash; the last minute at a power cut).
- [ ] Base design 8.4: one line that points to the new spec.
- [ ] `CLAUDE.md`: the log next to "`/etc` and `/root` outlive an update"; the path
  and the settings under "Values shared between files"; the spec under "Where
  things are".
- [ ] `make test`; commit.

## Task 3: build and review

- [ ] `make build`. Expected: every check passes; the update file is there; U-Boot is
  not rebuilt.
- [ ] A review of the whole branch by a fresh reviewer (Fable). Fix what matters.

## After that, each only with the owner's yes

- Install the update file on the board and run step 3.22.
- Push the branch, open the pull request, merge it.
