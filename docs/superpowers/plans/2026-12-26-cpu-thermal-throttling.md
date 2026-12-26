# CPU speed control against overheating: implementation plan

**Goal:** the CPU slows down at 80 °C, and never runs faster than 816 MHz.

**Spec:** `docs/superpowers/specs/2026-12-26-cpu-thermal-throttling-design.md`

**Constraints:** the standing rules of `CLAUDE.md`. In particular: the assertion
first and a build that fails on it; the device-tree change as a patch from
`git format-patch`; no claim about the board without a runbook result.

## Review focus

- A speed above 816 MHz, or a missing link between the temperature and the CPU,
  stops the build.
- The runbook step cannot shut the board down (a simulated 100 °C would).
- The runbook step leaves no simulated temperature behind.

## Task 1: the check, then the patch

**Files:** `recipes-kernel/linux/linux-mainline_%.bbappend`, `files/devctl.cfg`,
`files/0003-*.patch` (all under `meta-devices-controller/`).

- [ ] Add the task `devctl_cpu_speed_assert` to the bbappend. Run
  `bitbake -c devctl_cpu_speed_assert linux-mainline`. Expected: FAIL, no speeds,
  no core with a table.
- [ ] Add to `devctl.cfg` and `DEVCTL_REQUIRED_CONFIG`: `CPUFREQ_DT`,
  `CPUFREQ_DT_PLATDEV`, `CPU_FREQ_DEFAULT_GOV_SCHEDUTIL`, `CPU_THERMAL`,
  `CPU_FREQ_THERMAL`, `THERMAL_DEFAULT_GOV_STEP_WISE`, `THERMAL_EMULATION`.
- [ ] Make the patch in a clone of the kernel source, with
  `git format-patch -1 --start-number 3`, and add it to `SRC_URI`.
- [ ] Run the check again. Expected: the three speeds, no failure.
- [ ] Commit.

## Task 2: documents

- [ ] Runbook: step 3.21 and its row in the gate 3 summary.
- [ ] README: the build check, 3.21 without a result, the known limit (816 MHz).
- [ ] `CLAUDE.md`: the new spec under "Where things are".
- [ ] `make test`; commit.

## Task 3: build and review

- [ ] `make build`. Expected: every check passes, and the update file is there.
- [ ] A review of the whole branch by a fresh reviewer (Fable).
