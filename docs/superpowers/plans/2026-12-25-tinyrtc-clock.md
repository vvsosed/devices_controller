# Battery-backed clock (TinyRTC) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The board takes the time from a TinyRTC (DS1307) module at startup, NTP corrects the module, and the boot log says whether the module set the time.

**Architecture:** The kernel does the work: a built-in DS1307 driver, I2C0 turned on in the device tree, and the alias `rtc0` on the module, because the kernel sets the system time from `rtc0` and writes NTP time back to it. A small new package, `devctl-clock`, adds one script and one unit that report the result in one journal line. Everything is in the root file system slot; U-Boot and its environment do not change.

**Tech Stack:** Linux 6.18.64 (`linux-mainline`), device tree, Yocto Wrynose recipes, systemd 259, POSIX sh (BusyBox ash).

**Spec:** `docs/superpowers/specs/2026-12-25-tinyrtc-clock-design.md`

## Global Constraints

- `CLAUDE.md` applies in full. Builds run only in the container; below, `KAS '<command>'` stands for (type it out in full):
  `DL_DIR=$PWD/downloads SSTATE_DIR=$PWD/sstate-cache ./scripts/kas-container shell kas/devices-controller.yml -c '<command>'`
- Add each build-time assertion first, see the build fail, then make the change.
- Device-tree changes are patches made with `git format-patch` from the real source tree, never written by hand.
- The module: `dallas,ds1307` at address `0x68` on I2C0 (`/soc/i2c@1c2ac00`), alias `rtc0`. The H5's own clock (`/soc/rtc@1f00000`): alias `rtc1`.
- The EEPROM at `0x50` gets no driver and no node (owner's decision).
- A missing or broken module never makes a failed unit, never stops the boot, and is never looked at by `confirm-boot`.
- Scripts are POSIX sh with a host test: `set -eu`, a temp dir, an environment variable for every path the script touches.
- `devctl-uboot.env` and everything under `recipes-bsp/` stay unchanged.
- No claim that anything works on the board; the runbook's result fields stay empty for the owner.

**Decision made here (spec, section 7):** "a date earlier than the image" is a fixed limit in the script, `1798156800` (2026-12-25 00:00 UTC, the day of the design). The image's own dates cannot serve: `/etc/version` and `/usr/lib/clock-epoch` are both 2018-03-09 in every build, for reproducibility. A DS1307 that lost its time gives 2000-01-01.

## Review Focus

Each has its test in Task 2, Step 1.

1. The module holds a good date but the kernel did not use it (an I2C error at the moment it was read): the log must not say the module set the time.
2. The module's clock runs but was never set, so it gives a valid date in 2000: reported as lost, not as the time.
3. `rtc0` is another clock (the H5's own): reported as no module, not as a working one.
4. Reading the module fails or gives something that is not a number: one clean line and status 0, with no `cat:` error beside it.
5. A date exactly at the limit is accepted, one second before it is not.

## Files

| File | Responsibility |
|---|---|
| `meta-devices-controller/recipes-kernel/linux/files/devctl.cfg` | modify: the driver |
| `meta-devices-controller/recipes-kernel/linux/files/0002-arm64-dts-orangepi-zero-plus-add-the-TinyRTC-clock-m.patch` | create (generated): I2C0, the module, the aliases |
| `meta-devices-controller/recipes-kernel/linux/linux-mainline_%.bbappend` | modify: the patch and the assertions |
| `meta-devices-controller/recipes-support/devctl-clock/devctl-clock.bb` | create: the package |
| `.../devctl-clock/files/clock-check`, `.../files/devctl-clock-check.service` | create: the report and its unit |
| `.../devctl-clock/tests/test-clock-check.sh` | create: host test |
| `meta-devices-controller/classes/devctl-image-checks.bbclass` | modify: `devctl_check_clock` |
| `meta-devices-controller/recipes-core/images/devices-controller-image.bb` | modify: install the package |
| `README.md`, the acceptance runbook, `timesyncd-ntp.conf` | modify: documentation |

---

### Task 1: The kernel knows the module as `rtc0`

**Files:**
- Modify: `meta-devices-controller/recipes-kernel/linux/linux-mainline_%.bbappend`
- Modify: `meta-devices-controller/recipes-kernel/linux/files/devctl.cfg`
- Create: `meta-devices-controller/recipes-kernel/linux/files/0002-arm64-dts-orangepi-zero-plus-add-the-TinyRTC-clock-m.patch`

**Interfaces:**
- Consumes: `DEVCTL_REQUIRED_CONFIG`, `DEVCTL_KERNEL_OKAY_NODES`, `do_devctl_dtb_assert` (all in the bbappend).
- Produces: on the board, `/sys/class/rtc/rtc0/name` reads `rtc-ds1307 <bus>-0068` when the module answers, and there is no `rtc0` when it does not. The H5's clock is `rtc1`.

- [ ] **Step 1: Add the assertions**

In the bbappend:

- `CONFIG_RTC_DRV_DS1307=y` in `DEVCTL_REQUIRED_CONFIG`;
- `/soc/i2c@1c2ac00` in `DEVCTL_KERNEL_OKAY_NODES`;
- a new list, `<node>:<property>=<string>`, empty by default as the two above it are:

```bitbake
DEVCTL_KERNEL_DT_STRINGS ??= ""
DEVCTL_KERNEL_DT_STRINGS:orange-pi-zero-plus = " \
    /soc/i2c@1c2ac00/rtc@68:compatible=dallas,ds1307 \
    /aliases:rtc0=/soc/i2c@1c2ac00/rtc@68 \
    /aliases:rtc1=/soc/rtc@1f00000 \
"
```

- in `do_devctl_dtb_assert`, a second loop over this list, in the style of the first: read each property with `fdtget -t s`, print `devctl-dtb-assert: <node> <property>: <value>`, and collect the ones that differ. Both loops finish before one `bbfatal` names every problem. The comment above the task says why both aliases are needed: the H5's driver can start first, and without an alias of its own it takes the free number 0.

- [ ] **Step 2: See the configuration assertion fail**

Run: `KAS 'bitbake virtual/kernel -c devctl_config_assert'`
Expected: FAIL, `1 of 33 required lines missing`, naming `CONFIG_RTC_DRV_DS1307=y`.

- [ ] **Step 3: Add the driver to `devctl.cfg`**

A section `Battery-backed clock` with `CONFIG_RTC_DRV_DS1307=y`. Its comment says: built in, so that the kernel sets the system time before the first service starts; `RTC_HCTOSYS` and `RTC_SYSTOHC` (both on, both for `rtc0`) come from the defconfig. Add those two to `DEVCTL_REQUIRED_CONFIG` and to the fragment as well, with their device names, since goals 1 and 2 rest on them:

```
CONFIG_RTC_HCTOSYS=y
CONFIG_RTC_HCTOSYS_DEVICE="rtc0"
CONFIG_RTC_SYSTOHC=y
CONFIG_RTC_SYSTOHC_DEVICE="rtc0"
```

(In the BitBake list the quotes are written `\"rtc0\"`; see the header of `devctl-config-assert.bbclass`.)

Run: `KAS 'bitbake virtual/kernel -c devctl_config_assert'` — Expected: PASS.

- [ ] **Step 4: See the device-tree assertion fail**

Run: `KAS 'bitbake virtual/kernel -c devctl_dtb_assert'` (compiles the kernel)
Expected: FAIL, naming `/soc/i2c@1c2ac00` as not okay and all three entries of `DEVCTL_KERNEL_DT_STRINGS`.

- [ ] **Step 5: Generate the patch**

Work in a sparse clone, so that the build's own source tree stays clean. Its newest commit must be `enable header USB ports` (patch 0001, already applied):

```sh
K=$PWD/build/tmp/work-shared/orange-pi-zero-plus/kernel-source
T=$(mktemp -d)/linux
git clone -q --shared --no-checkout "$K" "$T"
git -C "$T" sparse-checkout set --no-cone /arch/arm64/boot/dts/allwinner/
git -C "$T" checkout -q && git -C "$T" log --oneline -1
```

In `sun50i-h5-orangepi-zero-plus.dts`, add to `aliases`, after `serial0`:

```dts
		/* the clock module; the H5's own clock has no battery */
		rtc0 = &ds1307;
		rtc1 = &rtc;
```

and before `&mmc0`:

```dts
/* 26-pin header: SDA on pin 3, SCL on pin 5 */
&i2c0 {
	status = "okay";

	ds1307: rtc@68 {
		compatible = "dallas,ds1307";
		reg = <0x68>;
	};
};
```

Commit as `Devices Controller <devnull@localhost>` with the subject `arm64: dts: orangepi-zero-plus: add the TinyRTC clock module`, a body that says why, and the line `Upstream-Status: Inappropriate [configuration: the clock module is an add-on of this device]`. Then:

```sh
git -C "$T" format-patch -1 --start-number 2 -o "$PWD/meta-devices-controller/recipes-kernel/linux/files"
```

Add the file to `SRC_URI` after 0001, and mention the module in the bbappend's header comment.

- [ ] **Step 6: See both assertions pass**

Run: `KAS 'bitbake virtual/kernel linux-yocto-fitimage'`
Expected: PASS, with `/soc/i2c@1c2ac00 status: okay` and the three strings as listed in Step 1.

- [ ] **Step 7: Commit**

```bash
git add meta-devices-controller/recipes-kernel/linux
git commit -m "linux: the TinyRTC module is rtc0 (DS1307 on I2C0)"
```

---

### Task 2: One line in the boot log says what the module did

**Files:**
- Create: `meta-devices-controller/recipes-support/devctl-clock/devctl-clock.bb`
- Create: `meta-devices-controller/recipes-support/devctl-clock/files/clock-check` (0755)
- Create: `meta-devices-controller/recipes-support/devctl-clock/files/devctl-clock-check.service`
- Test: `meta-devices-controller/recipes-support/devctl-clock/tests/test-clock-check.sh`
- Modify: `meta-devices-controller/classes/devctl-image-checks.bbclass`
- Modify: `meta-devices-controller/recipes-core/images/devices-controller-image.bb`

**Interfaces:**
- Consumes: `/sys/class/rtc/rtc0/{name,since_epoch,hctosys}` from Task 1. `hctosys` is `1` only when the kernel set the system time from this clock at boot; `since_epoch` cannot be read (`EINVAL`) while the chip's "clock stopped" bit is set.
- Produces: `/usr/libexec/devctl/clock-check` (no arguments, always exits 0, one line on standard output) and the enabled unit `devctl-clock-check.service`. Test seam: `DEVCTL_RTC`, default `/sys/class/rtc/rtc0`.

The five lines, exactly. `<6>` and `<4>` are journal priorities (information, warning); systemd removes them:

| Case | Line |
|---|---|
| set | `<6>clock-check: the clock module set the system time: <date>` |
| no module | `<4>clock-check: no clock module found: the time is not known until NTP answers` |
| lost | `<4>clock-check: the clock module has lost its time (cell empty or removed, or never set): the time is not known until NTP answers` |
| too old | `<4>clock-check: the clock module gives <date>, before this firmware existed: it has lost its time (cell empty or removed, or never set); the time is not known until NTP answers` |
| not used | `<4>clock-check: the clock module gives <date>, but the kernel did not set the system time from it: the time is not known until NTP answers` |

`<date>` is UTC, `%Y-%m-%dT%H:%M:%SZ`.

- [ ] **Step 1: Write the failing test**

`check` is the helper of `test-confirm-boot.sh`, copied; so are the last three lines (the count and the exit status).

```sh
RTC="$WORK/rtc0"
WAIT="the time is not known until NTP answers"
LOST="<4>clock-check: the clock module has lost its time (cell empty or removed, or never set): $WAIT"
NONE="<4>clock-check: no clock module found: $WAIT"

# rtc <name> <since_epoch> <hctosys>: a clock as sysfs shows it. The value
# UNREADABLE makes since_epoch a directory: reading it fails, as root too.
rtc() {
	rm -rf "$RTC"; mkdir "$RTC"
	echo "$1" > "$RTC/name"; echo "$3" > "$RTC/hctosys"
	if [ "$2" = UNREADABLE ]; then mkdir "$RTC/since_epoch"; else echo "$2" > "$RTC/since_epoch"; fi
}
# expect <description> <line>: the output, standard error included, is this
# one line, and the status is 0.
expect() {
	out=$(DEVCTL_RTC="$RTC" sh "$SCRIPT" 2>&1) && rc=0 || rc=$?
	check "$1" "$2" "$out"
	check "$1: status" 0 "$rc"
}

rtc "rtc-ds1307 0-0068" 1798192800 1
expect "module set the time" "<6>clock-check: the clock module set the system time: 2026-12-25T10:00:00Z"
rtc "rtc-ds1307 1-0068" 1798192800 1
expect "another bus number" "<6>clock-check: the clock module set the system time: 2026-12-25T10:00:00Z"
rm -rf "$RTC"
expect "no rtc0" "$NONE"
rtc "sun6i-rtc 1f00000.rtc" 1798192800 1
expect "rtc0 is the H5's own clock" "$NONE"
rtc "rtc-ds1307 0-0068" UNREADABLE 0
expect "clock stopped" "$LOST"
rtc "rtc-ds1307 0-0068" "" 0
expect "empty reading" "$LOST"
rtc "rtc-ds1307 0-0068" "12x" 1
expect "not a number" "$LOST"
rtc "rtc-ds1307 0-0068" 946685000 1
expect "running but never set" "<4>clock-check: the clock module gives 2000-01-01T00:03:20Z, before this firmware existed: it has lost its time (cell empty or removed, or never set); $WAIT"
rtc "rtc-ds1307 0-0068" 1798156799 1
expect "one second before the limit" "<4>clock-check: the clock module gives 2026-12-24T23:59:59Z, before this firmware existed: it has lost its time (cell empty or removed, or never set); $WAIT"
rtc "rtc-ds1307 0-0068" 1798156800 1
expect "at the limit" "<6>clock-check: the clock module set the system time: 2026-12-25T00:00:00Z"
rtc "rtc-ds1307 0-0068" 1798192800 0
expect "good date, not used" "<4>clock-check: the clock module gives 2026-12-25T10:00:00Z, but the kernel did not set the system time from it: $WAIT"

unit_line() { grep -cx "$1" "$UNIT" || true; }
for line in "DefaultDependencies=no" "Before=systemd-timesyncd.service" "Type=oneshot" \
	"TimeoutStartSec=30" "ExecStart=/usr/libexec/devctl/clock-check" "WantedBy=multi-user.target"; do
	check "unit: $line" 1 "$(unit_line "$line")"
done
CONFIRM="$HERE/../../devctl-update/files"
check "the confirmation of an update does not look at the clock" "" \
	"$(grep -liE 'clock-check|rtc0' "$CONFIRM/confirm-boot" "$CONFIRM/devctl-confirm-boot.service" || true)"
```

- [ ] **Step 2: Run it to see it fail**

Run: `sh meta-devices-controller/recipes-support/devctl-clock/tests/test-clock-check.sh`
Expected: FAIL (no script, no unit).

- [ ] **Step 3: Write `clock-check` and the unit**

The script decides in this order: the name does not start with `rtc-ds1307 ` → no module; `since_epoch` unreadable or not only digits → lost; below `1798156800` → too old; `hctosys` not `1` → not used; otherwise set. The date comes from `date -u -d "@$since"`, which BusyBox has too. The header comment explains the limit (see "Decision made here") and why the script exists: the kernel logs nothing when the module does not answer.

The unit has the six lines of the test and `RemainAfterExit=yes`. Its comment says why it runs before `systemd-timesyncd`: once NTP has answered, the kernel writes the right time into the module, and the reading no longer shows what it held at startup.

- [ ] **Step 4: Run the tests**

Run: `make test`
Expected: PASS, with `test-clock-check.sh` in the list, and `lint: clean`.

- [ ] **Step 5: Add the image check, and see the build fail**

`devctl_check_clock` in `devctl-image-checks.bbclass`, called after `devctl_check_network`, in the style of `devctl_check_update_command`: `${libexecdir}/devctl/clock-check` is an executable file; `devctl-clock-check.service` has the lines `ExecStart=${libexecdir}/devctl/clock-check`, `Type=oneshot` and `Before=systemd-timesyncd.service`; `devctl_check_enabled devctl-clock-check.service`; `devctl_check_tool` for `cat` and `date`.

Run: `KAS 'bitbake devices-controller-image'`
Expected: FAIL in `do_image`, with `clock-check is missing or not executable` and `the unit file devctl-clock-check.service is not in`.

- [ ] **Step 6: Write the recipe and install the package**

`devctl-clock.bb` follows `devctl-mdns.bb`: MIT, `inherit allarch systemd`, `SYSTEMD_SERVICE:${PN} = "devctl-clock-check.service"`, the script to `${libexecdir}/devctl/clock-check`. As in `devctl-update.bb`, `FILES:${PN}` names the script itself, not the directory, which belongs to `devctl-storage`. In the image recipe, `IMAGE_INSTALL += "devctl-clock"` with a comment in the file's style.

Run: `KAS 'bitbake devices-controller-image'`
Expected: PASS, with `devctl-clock-check.service: enabled in multi-user.target.wants`.

- [ ] **Step 7: Commit**

```bash
git add meta-devices-controller/recipes-support/devctl-clock meta-devices-controller/classes/devctl-image-checks.bbclass meta-devices-controller/recipes-core/images/devices-controller-image.bb
git commit -m "devctl-clock: the boot log says whether the clock module set the time"
```

---

### Task 3: The owner's documents, and the full build

**Files:**
- Modify: `README.md`
- Modify: `docs/superpowers/runbooks/2026-12-13-base-firmware-acceptance.md`
- Modify: `meta-devices-controller/recipes-connectivity/devctl-network/files/timesyncd-ntp.conf` (comment only)

**Interfaces:**
- Consumes: the five lines of Task 2; the wiring in section 5.1 of the spec.
- Produces: runbook stage 5 (steps 5.1 to 5.7, Gate 5), which the owner runs.

- [ ] **Step 1: README**

- A section `## Clock module (TinyRTC)` after "Updating, and how rollback works": which resistors come off (R5, R2, R3; R1 and R8 stay) and why, the wiring table with the two 4.7 kΩ resistors, the warning that SQ and DS carry 5 V, the command `journalctl -b -u devctl-clock-check` with what each line means, and that the board also runs without the module.
- "Build status": the clock report among the shell tests; the driver, the device tree and the enabled unit among the build's checks; "stages 0 to 4, four gates" becomes "stages 0 to 5, five gates"; stage 5 has not been run.
- "Known limits": with no network the module drifts, about 50 s a month with a typical 20 ppm crystal (a calculation, not a measurement); if the module fails, the H5's own clock is not used in its place.

- [ ] **Step 2: Comments that are no longer true**

In `timesyncd-ntp.conf`: the board's own clock has no battery; with the clock module the time is right before NTP answers, without it the time starts in the past. In the runbook, steps 2.9 and 3.6 say there is no battery-backed clock: add "(before stage 5)".

- [ ] **Step 3: Runbook stage 5**

`## Stage 5: the clock module`, after the Gate 4 summary, in the format of the other steps (Do, Must see, `**Result:** ______________`), a `## Gate 5 summary` table with empty results, a row for stage 5 in the table at the top, and `5` in "Gates passed". All results stay empty. "The report" below is `# journalctl -b -u devctl-clock-check --no-pager`.

| Step | Do | Must see |
|---|---|---|
| 5.1 The module alone | R5, R2, R3 off, cell out. Unpowered: measure SDA to VCC and SCL to VCC. Then only VCC to header pin 4 and GND to pin 6, board on: measure pin 1, pin 4, SDA, SCL and the cell holder against GND | Not about 3.3 kΩ. Pin 1 is 3.3 V, pin 4 is 5 V; SDA and SCL well below 3.3 V; no voltage at the cell holder. **If not, stop: do not connect SDA or SCL** |
| 5.2 The first start | Power off; cell in; all four wires and the two 4.7 kΩ resistors. Install the update as in 4.4 part 1, restart. `# cat /sys/class/rtc/rtc0/name /sys/class/rtc/rtc1/name`, the report, `# systemctl --failed` | `rtc-ds1307 <bus>-0068`, then a name starting `sun6i-rtc`; one line from `clock-check` (`has lost its time` is right for a module that was never set); no failed unit; the slot confirmed |
| 5.3 NTP sets the module | With a network, `timedatectl` says synchronized; wait 15 minutes. `# date -u; cat /sys/class/rtc/rtc0/date /sys/class/rtc/rtc0/time` | The same time, to a second or two |
| 5.4 A start with no network | Power off for 10 minutes. No Ethernet cable, Wi-Fi access point off. Start; on the serial console: `# date -u`, `# timedatectl`, the report | The right time; `System clock synchronized: no`; `the clock module set the system time: <date>` |
| 5.5 Drift | After 5.3, power off for a day or more; start as in 5.4; compare `# date -u` with the PC's clock | Nothing required: write down the hours off and the seconds of difference |
| 5.6 No module | Power off, disconnect all four wires, start. `# ls /sys/class/rtc`, the report, `# systemctl --failed` | Only `rtc1`; `no clock module found`; no failed unit |
| 5.7 A lost cell | Power off, module connected, cell out for a minute, start. The report. Then power off, cell in, start with a network, and repeat 5.3 | `has lost its time`, or `gives 2000-01-01...`; then the module is right again |

- [ ] **Step 4: Full build**

Run: `make build`
Expected: PASS. `devices-controller-update-orange-pi-zero-plus.swu` is new in `build/tmp/deploy/images/orange-pi-zero-plus/`. In that directory `fdtget sun50i-h5-orangepi-zero-plus.dtb /aliases rtc0` prints `/soc/i2c@1c2ac00/rtc@68`.

- [ ] **Step 5: Commit**

```bash
git add README.md docs/superpowers/runbooks meta-devices-controller/recipes-connectivity/devctl-network/files/timesyncd-ntp.conf
git commit -m "docs: the clock module: README, runbook stage 5"
```

After this the work waits for the owner: the soldering and stage 5 on the board.
