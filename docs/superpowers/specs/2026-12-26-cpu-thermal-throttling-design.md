# CPU speed control against overheating — design

Date: 2026-12-26. Status: approved by the owner, 2026-12-26.
Size: a small change to the base firmware
(`2026-12-13-base-firmware-design.md`).

Parts marked **(owner)** were decided by the owner. Everything else is the
designer's proposal.

## 1. Intent

The CPU slows down when it gets too hot **(owner)**. Until now it ran at
816 MHz all the time, the speed U-Boot sets. The kernel had the temperature
sensor and a rule "cool at 80 °C", but nothing to cool with; at 100 °C it shuts
the system down.

## 2. Goals

1. At 80 °C and above the CPU slows down, in steps, to 408 MHz if needed, and
   returns to full speed once it is cooler.
2. It also slows down when there is little to do.
3. It never runs faster than before (816 MHz), and its voltage is not touched
   **(owner: "cooling only")**.

**Non-goals:** speeds above 816 MHz (section 4); the graphics unit; the limits
80 °C and 100 °C, which stay as in the kernel's H5 file.

**Anti-goals:** a speed the CPU voltage is too low for; a board that hangs when
the speed changes.

## 3. Facts and constraints

| Fact | Source |
|---|---|
| The kernel's drivers for this are already on; only the list of speeds is missing from the board's device tree | kernel source and configuration |
| The kernel's H5 list asks for 1.00 V at 408 MHz, 1.04 V at 648 MHz, 1.08 V at 816 MHz, 1.12 to 1.30 V above | kernel source |
| The board ran 30 minutes at full load, 55.3 °C at most; the speed was not recorded, U-Boot sets 816 MHz | runbook 2.15; U-Boot source |
| Without a CPU supply in the device tree the driver changes the speed only. It would then use every speed in the list, whatever the voltage is | kernel source |
| Armbian switches this board's CPU voltage between 1.1 and 1.3 V with pin PL6. The mainline kernel does not describe it for this board. A patch for it from 2019, never merged, calculates 1.11 and 1.31 V from the schematic and says that it was not tested on a board. Both are enough for 816 MHz. Not measured, and not known: which of the two the board has while nothing drives PL6 | Armbian's patches; [the 2019 patch](https://lkml.iu.edu/hypermail/linux/kernel/1901.3/06714.html) |
| With some divider settings of the CPU's clock (M or P above 1) the chip can lock up. For 408, 648 and 816 MHz the kernel picks M = 1 and P = 1. U-Boot sets its 816 MHz with M = 2, so the first change after every start is from M = 2 to M = 1; the kernel runs the CPU from the 24 MHz clock meanwhile | Armbian's patches; calculated from the kernel's search; U-Boot source |
| Cooling goes one step further each time a reading (four a second) is higher than the one before, and ends when the temperature falls below 78 °C | kernel source |
| When the speed limit goes down and up again within a few milliseconds, the CPU can stay at the low speed until its load changes: `schedutil` still has its old choice and does not ask the driver again. The limit going down always works. The cooling reacts to the sensor, every 250 ms, and is not affected | kernel source (`sugov_update_next_freq`); seen on the board while runbook 3.21 was tried |
| The kernel can be given a simulated temperature (`emul_temp`), unless the real one is at the 100 °C limit | kernel source |

## 4. Approaches

| Approach | Trade-off | |
|---|---|---|
| Three speeds up to 816 MHz, voltage untouched | No unconfirmed circuit involved; not faster than today | **Chosen (owner)** |
| All speeds up to 1152 MHz, voltage switched with PL6 | Up to 41% faster, hotter; a wrong voltage can crash the board; needs a measurement on the board first | Possible later |

The kernel's own list (`sun50i-h5-cpu-opp.dtsi`) is not included: without a
supply the CPU would run at up to 1152 MHz at an unknown voltage.

## 5. Design

- **Device tree:** patch 0003 adds a table with 408, 648 and 816 MHz and links
  the four CPU cores to it. The link from the temperature to the CPU is in the
  kernel's H5 file already.
- **Kernel configuration:** the options this needs come from the defconfig.
  They are repeated in `devctl.cfg` and `DEVCTL_REQUIRED_CONFIG`, so that a
  kernel without one of them does not build. The simulated temperature is one
  of them, because the runbook step uses it.
- **Build check:** a new task, `devctl_cpu_speed_assert`, reads the built device
  tree and stops the build unless the speeds are exactly these three, all four
  cores share them, no core has a supply (the kernel would change its voltage),
  and the 80 °C limit slows down the CPU.
- **Runbook:** step 3.21 checks that the sensor reports, the speeds at rest and
  under load, the slowing down with a simulated temperature, that the CPU really
  is slower, several thousand speed changes, and ten restarts.

It reaches the board as an update file. The device tree is in the slot image, so
U-Boot does not change, and U-Boot goes back to the old slot after three failed
starts. A hang before systemd is not restarted by a watchdog, though: then someone
has to switch the board off and on.
