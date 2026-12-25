# Battery-backed clock (TinyRTC) — design

Date: 2026-12-25. Status: approved by the owner, 2026-12-25.
Size: a small change to the base firmware
(`2026-12-13-base-firmware-design.md`).

Parts marked **(owner)** were decided by the owner. Everything else is the
designer's proposal.

## 1. Intent

The board will later read sensors and save the values **(owner)**. The
timestamps must be right even when there is no network and so no NTP
**(owner)**. Today the board has no battery-backed clock: after a power-off
the time starts in the past and stays wrong until an NTP server answers.

This piece of work gives the board a clock that runs through a power cut.
Reading and saving sensor values is a later project.

## 2. Goals

1. After a power-off with no network, the system time is right from early in
   the boot, before any service that would record data.
2. With a network, NTP time wins and also corrects the module.
3. The boot log says in one line whether the module set the time, and if not,
   why: no module, or a module that has lost its time.

**Non-goals:** sensors and their storage; the module's EEPROM **(owner: left out
for now, see 5.5)**; its `SQ` output and its temperature-sensor footprint;
alarms and wake-up; correcting the crystal's drift in software.

**Anti-goals:** a wrong time used without a word in the log; 5 V on a pin of the
H5; charging current into a CR2032; a board that does not start, or an update
that rolls back, because the module is missing or broken.

## 3. Facts and constraints

| Fact | Source |
|---|---|
| The module matches the published TinyRTC schematic: DS1307, AT24C32 EEPROM, R2 and R3 (3.3 kΩ) from SCL and SDA to VCC, R5 (200 Ω) and D1 from VCC to the cell. The chip markings are not readable; the DS1307 follows from the layout and the separate crystal | owner's photos, schematic |
| The cell fitted is a CR2032, which must not be charged | owner's photo |
| DS1307: supply 4.5 to 5.5 V; a logic 1 is 2.2 V or more; bus speed up to 100 kHz | datasheet |
| H5 port A inputs: at most VCC-IO + 0.3 V, that is 3.6 V | datasheet |
| H5 internal pull-ups are 50 to 150 kΩ, too weak for the bus | datasheet |
| I2C0 is PA12 (SDA, header pin 3) and PA11 (SCL, header pin 5). It is disabled in the board's device tree | kernel source, linux-sunxi |
| The kernel sets the system time from `rtc0` only, and writes NTP time back to `rtc0` only, about every 11 minutes | kernel source and configuration |
| The H5's own clock takes the number `rtc0` today | kernel source |
| A module that does not answer leaves no message in the kernel log (`-ENXIO` is a debug message) | kernel source |
| The module's I2C addresses are 0x68 (clock) and 0x50 (EEPROM) | schematic, datasheet |

Not known: whether this board has pull-ups of its own on header pins 3 and 5,
and whether the 26-pin header can be reached with the NAS board fitted. The
header is sold without pins, so wires or pins may have to be soldered.

## 4. Approaches

| Approach | Trade-off | |
|---|---|---|
| TinyRTC at 5 V, modified | Already there; three resistors off, two on; drifts about 50 s a month with a typical 20 ppm crystal, more when the temperature varies | **Chosen (owner)**: the module is at hand |
| DS3231 module at 3.3 V | About 5 s a month, no 5 V near the H5; has to be bought | Recommended by the designer, not chosen |
| TinyRTC at 3.3 V, unmodified | No soldering, but below the DS1307's minimum supply: it can fail unnoticed | Rejected |

A later change to a DS3231 uses the same driver and address: one line of the
device tree changes.

## 5. Design

### 5.1 The module and the wiring

Changes to the module, before it is connected to anything:

- **Remove R5** (marked `201`, next to D1). This stops the charging.
- **Remove R2 and R3** (both marked `332`, at the bottom edge, below U3 and
  U2). These are the pull-ups to 5 V. R1 and R8 are marked `332` too and stay.
- **Bridge R6** (marked `514`, left of D1). R4 (marked `155`) stays. **(Owner,
  2026-12-25, after the review; the approved design had left both.)**
- Fit a **new CR2032** if the module was ever powered with the present one in
  it. Never a rechargeable LIR2032: it gives up to 4.2 V.

Why R6: the clock chip needs 2.0 to 3.5 V from the cell. R6 (510 kΩ) and R4
(1.5 MΩ) divide a 3.0 V cell to 2.24 V without load, and to 2.12 to 2.05 V with
the chip's own current (0.3 µA typical, 0.5 µA at most). That is under the
minimum once the cell is below about 2.8 to 2.9 V. With R6 bridged the chip
gets the cell's full voltage. R4 then takes about 2 µA from the cell all the
time: by calculation a 220 mAh cell lasts about 10 years. R4 stays because it
holds the chip's battery pin at 0 V when no cell is fitted.

The chip stops answering when its supply falls under 1.25 times the cell's
voltage (1.284 at most): 4.2 V with a 3.3 V cell. The supply must be 4.5 V or
more in any case; runbook 5.1 measures it.

| Module (P1) | Board, 26-pin header |
|---|---|
| VCC | pin 4 (5 V) |
| GND | pin 6 (GND) |
| SDA | pin 3, and 4.7 kΩ from pin 3 to pin 1 (3.3 V) |
| SCL | pin 5, and 4.7 kΩ from pin 5 to pin 1 (3.3 V) |
| SQ, DS, BAT | not connected |

SQ and DS are pulled up to 5 V on the module, so they must never touch the
board's header. The two 4.7 kΩ resistors do no harm if the board has pull-ups
to 3.3 V of its own, so they are always fitted.

The bus then runs at 3.3 V. Later sensors that work at 3.3 V can share it,
except at the addresses 0x68 and 0x50.

### 5.2 Kernel

- `CONFIG_RTC_DRV_DS1307=y`, built in.
- A second device-tree patch: I2C0 on, a `dallas,ds1307` node at 0x68, and the
  aliases `rtc0` for the module and `rtc1` for the H5's clock. Both aliases are
  needed: the H5's driver can start first and would then take `rtc0`.
- Build-time assertions for the option, the I2C0 status, the node and both
  aliases, written before the change.

The kernel then does goals 1 and 2 by itself. U-Boot and its environment do not
change: this arrives as a normal update.

### 5.3 The boot message

A small script, `/usr/libexec/devctl/clock-check`, run once per boot by
`devctl-clock-check.service`, writes one line to the journal:

- the module set the time (and the time it gave);
- no clock module found;
- the module is there but has lost its time (cell empty or removed), or gives a
  date earlier than the image itself.

The last two are warnings. The script always ends with success, so a missing
module is never a failed unit, and the confirmation of an update does not look
at the clock. It has a host test like the other scripts.

### 5.4 When the module is missing or has lost its time

The board starts, and NTP sets the time as today. One thing gets worse: after a
restart without a power cut, the H5's own clock may still have the right time,
and the kernel no longer uses it, because the module has its place. This is
accepted: it matters only with a broken module and no network at the same time.

One case stays without a word in the log *(added after the review)*. The DS1307
marks only a clock that was reset. If a nearly empty cell lets it stand still
and it goes on later, the date is behind but plausible, and the boot message
cannot tell. The README says so.

### 5.5 The EEPROM, left out for now

The module's AT24C32 holds 4 KB. Powered from 5 V it needs 3.5 V for a logic 1
(0.7 x VCC, datasheet), and this bus runs at 3.3 V: it may work, but outside its
limits. Using it later takes an I2C level shifter between the board and the
module (R2 and R3 are then needed on the module's side), the `at24` driver and
an `atmel,24c32` node at 0x50. Sensor values belong on `/data`, not here.

## 6. Verification

On the build host: `make test`, the assertions, a full build.

On the board, as a new stage 5 of the acceptance runbook, results filled in by
the owner:

1. The header alone: no shorts between neighbouring pins, and no 5 V on pins 3
   and 5; 3.3 V on pin 1 and 5 V on pin 4. The module alone, cell out: R6 is
   bridged; with 5 V on VCC there is no 5 V on SDA or SCL, and no voltage at
   the cell holder. **Only then is the module connected to the board, with the
   power off.**
2. After the update: `rtc0` is the module, and the boot log has the check's
   line. The first start may say "lost its time"; the clock has never been set.
3. With a network, after NTP and at least 11 minutes: the module has the right
   time.
4. Power off for at least 10 minutes, start with no network: the time is right
   and the log says the module set it.
5. The drift after at least a day without a network, written down.
6. Module disconnected (power off first): the board starts, the log says no
   module was found, no unit has failed.
7. Cell removed and the board powered off and on: the log says the time was
   lost.

## 7. Left to the builder

The exact wording of the log lines, how the script learns the image's date, the
order of the unit among the boot units, and which tool the runbook uses to read
the module. The change also adds the module to the README and corrects the
places that say the board has no battery-backed clock: the comment in
`timesyncd-ntp.conf` and runbook steps 2.9 and 3.6.
