# The log on the SSD — design

Date: 2026-12-27. Status: approved by the owner, 2026-12-27.
Size: a small change to the base firmware
(`2026-12-13-base-firmware-design.md`, section 8.4: `/var/log` is volatile).

Parts marked **(owner)** were decided by the owner. Everything else is the
designer's proposal.

## 1. Intent

The log survives a restart **(owner)**. Until now it was in RAM: after a crash
or a power cut nothing on the board said what had happened. The board is going
to run unattended and save sensor readings, so that matters more than before.

## 2. Goals

1. After a restart, wanted or not, the log of the starts before it can be read,
   from both slots.
2. The log never takes more than 500 MB **(owner)**, and never the space the
   board's data needs.
3. A power cut loses about the last minute at most **(owner)**.
4. Without `/data` the board starts and logs as before, in RAM.

**Non-goals:** text log files; sending the log to another machine; the last
messages of a kernel that crashes (section 6).

**Anti-goals:** a start that fails or waits because of the log; a log that fills
the RAM or `/data`.

## 3. Facts and constraints

| Fact | Source |
|---|---|
| `/var/log` is a link into `/var/volatile`, a RAM disk. The rule came with the template, which spares its SD card; here the data is on an SSD | base design 8.4; template README |
| An idle board writes one line an hour, a start about 600 lines | read on the board, 2026-12-27 |
| journald starts with its files in `/run` (RAM). `systemd-journal-flush.service` then moves them to `/var/log/journal`, if that directory exists (`Storage=auto`) | systemd 259.5 source |
| If the move is not started, journald stays in `/run`, at most 64 MB | systemd 259.5 source; oe-core's `journald.conf` |
| systemd makes the source directory of a bind mount, and the mount point before it mounts. If the mount then fails, an empty directory stays in the RAM disk | systemd 259.5 source (`mount_enter_mounting`) |
| A mount unit may not have a symbolic link in its path: `/var/log/journal` has to be written as `/var/volatile/log/journal` | systemd 259.5 source |
| A unit skipped by its condition does not fail the units that require it | systemd 259.5 source; `/root` overlay, runbook 3.18 |
| When the board shuts down, the flush service gives the files back, so that `/data` can be unmounted | systemd 259.5 source (`--smart-relinquish-var`) |
| `/etc/machine-id` is in the `/etc` overlay, so the directory name in the journal stays the same over restarts and updates | read on the board, 2026-12-27 |
| journald leaves 15% of the file system free by default, 4 GB at most, on top of the limit | `journald.conf(5)` |

## 4. Approaches

| Approach | Trade-off | |
|---|---|---|
| Only the journal on `/data`, with a bind mount | The rest of `/var/log` stays in RAM; without `/data` nothing changes | **Chosen (owner)** |
| All of `/var/log` on `/data` | Nothing useful is gained, only login records; more to go wrong without `/data` | |
| Journal in RAM, copied when the board shuts down | Fewest writes; loses the log in a crash, when it is needed | |
| Text files from a second log service | Readable without `journalctl`; every line stored twice, no selection by start or service. The build refuses a second log service (runbook 3.19) | |

## 5. Design

A new recipe, `devctl-journal`, with three files and no program:

- **A mount unit**, `var-volatile-log-journal.mount`: `/data/log/journal` appears
  at `/var/log/journal`. It has `ConditionPathIsMountPoint=/data`, like
  everything else that needs persistent storage.
- **A drop-in for `systemd-journal-flush.service`** that requires this mount.
  - `/data` works: the mount comes first, then the log moves to the SSD.
  - No `/data`: the mount is skipped, there is no `/var/log/journal`, and the log
    stays in RAM.
  - The mount fails: the move is not started, and the log stays in `/run`.
    Without the requirement it would go into the empty directory on the RAM disk,
    with a limit of 500 MB.
- **Settings for journald:** `Storage=auto` (the default, written down because the
  above relies on it), `SystemMaxUse=500M`, `SyncIntervalSec=1min` (the default
  is 5 minutes; critical messages are written at once in any case).

**Build check:** `devctl_check_journal_on_data` stops the build if one of these is
missing or different, or if another file changes the settings. The check that
`/var/log` itself is in RAM stays.

**Reading it:** `journalctl` as before; without `-b` it now shows earlier starts
too. `journalctl -b -1` is the start before this one.

It reaches the board as an update file. U-Boot, the partitions and `/data`'s
contents need no change; the directory is made on the first start. An older image
in the other slot ignores the directory and logs in RAM.

## 6. What it does not do

- **A kernel crash:** the kernel's last messages do not get to the SSD, because
  the program that writes them stops too. The serial console shows them.
- **Before the move**, about 15 seconds after the kernel starts: a crash there
  leaves nothing. U-Boot's messages are never in the log.
- **Two more warnings at every start.** systemd wants to turn off copy-on-write
  for the log's directories, which ext4 does not have: `Cannot set file attributes
  for '/var/log/journal'...`. They are harmless.
