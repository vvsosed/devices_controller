# Wi-Fi access point and dongle: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (inline,
> in the owner's checkout). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the board joins the home network over the USB dongle and offers its own
Wi-Fi network, with internet, on the built-in adapter.

**Architecture:** two `wpa_supplicant` instances, `home0` (client) and `ap0` (access
point), each started by its interface appearing. networkd gives out addresses and
does the NAT. The interface names come from a `.link` file and a driver option.

**Tech stack:** Yocto Wrynose, Linux 6.18, systemd 259.5, wpa_supplicant 2.11.

**Spec:** `docs/superpowers/specs/2026-12-29-wifi-access-point-design.md`. This plan is
**part 1** (section 6). Part 2, the kernel's last messages, gets its own plan after
its first test.

## Global constraints

- The standing rules of `CLAUDE.md`: the check first and a build that fails on it; no
  claim about the board without a runbook result; kernel patches made with
  `git format-patch`; `wifi-credentials.env` is never opened or created.
- Names `home0`, `ap0`. Channel 1 (`frequency=2412`), WPA2 with CCMP only.
- Board `192.168.77.1/24`, pool `.100` to `.199`.
- New files get new names. No file of the older image changes its meaning.
- "Bitbake" below means the `KAS` form in `CLAUDE.md`, written out in full.

## Review focus

- `AP_SSID` equal to `WIFI_SSID`: the board could join its own access point. The build
  stops. (Task 1)
- `.example` copied and not filled in: no access point, and never one whose password is
  public in this repository. (Task 1)
- A link left in the board's `/etc` that starts `wpa_supplicant@wlan0`: it must not
  start in the new image. (Task 4, runbook 3.23)
- `wpa_cli -i ap0 save_config`: the file stays readable by root only. (Task 4)
- The dongle pulled out and put back several times: the board joins again each time,
  and no unit is left failed. (Runbook 3.25)

## Task 1: the access point's name and password

**Files** (under `meta-devices-controller/`):

- Modify: `lib/devctl/wificreds.py`, `lib/devctl/tests/test_wificreds.py`
- Create: `recipes-connectivity/devctl-network/files/wpa_supplicant-ap0.conf.in`
- Modify: `recipes-connectivity/devctl-network/files/wifi-credentials.env.example`

**Produces** (`network` is `"WIFI"` or `"AP"`; the country is always `WIFI_COUNTRY`):

- `given(creds: dict, network: str = "WIFI") -> bool`: the name or the password is in
  the file, even if empty
- `render(template: str, creds: dict, network: str = "WIFI") -> str`
- `render_placeholder(template: str, country: str = "", network: str = "WIFI") -> str`

- [ ] Write the failing tests. The existing tests stay as they are.

```python
AP = {"AP_SSID": "a", "AP_PSK": "abcdefgh", "WIFI_COUNTRY": "DE"}

class AccessPointTest(unittest.TestCase):   # setUp reads wpa_supplicant-ap0.conf.in
    def test_parse_reads_the_access_point_keys(self):
        self.assertEqual(parse("AP_SSID=a\nAP_PSK=abcdefgh\n"), {"AP_SSID": "a", "AP_PSK": "abcdefgh"})

    def test_given(self):
        for creds, network, expected in (({}, "AP", False), (OK, "AP", False), (OK, "WIFI", True),
                                         ({"AP_PSK": "x"}, "AP", True), ({"AP_SSID": ""}, "AP", True)):
            with self.subTest(creds=creds, network=network):
                self.assertIs(given(creds, network), expected)

    def test_template(self):
        out = render(self.template, {**OK, **AP}, "AP")
        self.assertEqual(network_block(out), ["mode=2", 'ssid="a"', 'psk="abcdefgh"', "frequency=2412",
                                              "key_mgmt=WPA-PSK", "proto=RSN", "pairwise=CCMP", "group=CCMP"])
        self.assertIn("country=DE", out.splitlines())

    def test_bad_values_are_refused_by_name(self):
        for field, bad in (("AP_SSID", ""), ("AP_SSID", "x" * 33), ("AP_SSID", 'a"b'),
                           ("AP_PSK", ""), ("AP_PSK", "1234567"), ("AP_PSK", "x" * 64), ("AP_PSK", 'ab"cdefgh')):
            with self.subTest(field=field, bad=bad):
                with self.assertRaisesRegex(ValueError, field):
                    render(self.template, {**AP, field: bad}, "AP")

    def test_one_missing_value_is_refused(self):
        for field in ("AP_SSID", "AP_PSK"):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, field):
                render(self.template, {k: v for k, v in AP.items() if k != field}, "AP")

    def test_same_name_as_the_home_network_is_refused(self):
        with self.assertRaisesRegex(ValueError, "AP_SSID.*WIFI_SSID"):
            render(self.template, {**OK, **AP, "AP_SSID": OK["WIFI_SSID"]}, "AP")

    def test_placeholder_is_turned_off(self):
        block = network_block(render_placeholder(self.template, "", "AP"))
        self.assertEqual(block[0], "disabled=1")
        self.assertIn('ssid="CHANGE_ME"', block)

    def test_the_example_file_sets_no_access_point(self):   # EXAMPLE_FILE, next to TEMPLATE_FILE
        self.assertFalse(given(parse(self.example), "AP"))
```

- [ ] Run `(cd meta-devices-controller/lib && python3 -B -m unittest devctl.tests.test_wificreds)`.
  Expected: FAIL, `given` cannot be imported.
- [ ] Change `wificreds.py`; write the template (`ctrl_interface`,
  `ctrl_interface_group` and `update_config` as in `wlan0`'s, then the country and the
  block above). In the `.example` the two values are comment lines without a value,
  `#AP_SSID=` and `#AP_PSK=`, with their rules and "not the name of your home network".
- [ ] Run it again. Expected: OK, old tests included. Then `make test`.
- [ ] Commit.

## Task 2: the kernel

**Files:** `recipes-kernel/linux/linux-mainline_%.bbappend`,
`recipes-kernel/linux/files/devctl.cfg`,
create `recipes-kernel/linux/files/0004-*.patch`.

- [ ] Add to `DEVCTL_REQUIRED_CONFIG`: `CONFIG_MT7601U=m`, `CONFIG_NF_NAT=m`,
  `CONFIG_NF_TABLES=m`, `CONFIG_NF_TABLES_IPV4=y`, `CONFIG_NFT_NAT=m`,
  `CONFIG_NFT_MASQ=m`, `CONFIG_NFT_FIB_IPV4=m`.
- [ ] Bitbake `-c devctl_config_assert linux-mainline`. Expected: FAIL, naming these
  seven and no other.
- [ ] Add the same lines to `devctl.cfg`, with a comment that says who needs them
  (the dongle; networkd's `IPMasquerade=`). Run it again. Expected: PASS.
- [ ] Make the patch in a shared clone of the kernel source in the scratch folder, as
  for patch 0003 (`git format-patch -1 --start-number 4`, same author line): in
  `drivers/net/wireless/mediatek/mt7601u/eeprom.h`, `s6_validate()` loses its `WARN_ON`
  and keeps `return reg & GENMASK(5, 0)`. The message says why: some dongles store
  values outside the range, the driver cuts them either way, and the warning is 16
  traces at every start. Add it to `SRC_URI`.
- [ ] Bitbake `linux-mainline`. Expected: it builds, and `mt7601u.ko`, `nf_nat.ko`,
  `nf_tables.ko`, `nft_nat.ko`, `nft_chain_nat.ko`, `nft_masq.ko` and `nft_fib_ipv4.ko`
  are among its modules.
- [ ] Commit.

## Task 3: the two adapters

**Files:** `classes/devctl-image-checks.bbclass`,
`recipes-core/images/devices-controller-image.bb`,
`recipes-kernel/rtl8189fs/rtl8189fs_git.bb`.

- [ ] Checks:
  - `devctl_check_wifi_driver` also wants `mt7601u.ko` and its line in `modules.dep`,
    and the file that `${nonarch_base_libdir}/firmware/mt7601u.bin` leads to
    (`devctl_image_path` follows the link inside the image);
  - `devctl_check_wifi_driver_log` becomes `devctl_check_wifi_driver_options`: its `awk`
    keeps the last value of every option of `8189fs`, and the function wants
    `rtw_drv_log_level=0` and `if2name=ap0`.
- [ ] Bitbake `devices-controller-image`. Expected: FAIL with two problems, the firmware
  and `if2name`.
- [ ] Add `linux-firmware-mt7601u` to `IMAGE_INSTALL` (the first build downloads the
  whole linux-firmware archive), and `if2name=ap0` to `module_conf_8189fs`.
- [ ] Run it again. Expected: PASS.
- [ ] Prove the changed function on copies: `if2name` missing; a later file that sets
  `if2name=wlan1`; `rtw_drv_log_level=4`. Expected: each is refused.
- [ ] Commit.

## Task 4: the two networks

**Files:** `classes/devctl-image-checks.bbclass` and, in
`recipes-connectivity/devctl-network/`, `devctl-network.bb` and `files/`.

**Consumes:** `given`, `render`, `render_placeholder` (Task 1); the name `ap0` (Task 3).

| File in `files/` | Installed as | Lines that count |
|---|---|---|
| `10-home0.link` | `${sysconfdir}/systemd/network/` | `Driver=mt7601u`, `Name=home0` |
| `25-home0.network` (from `25-wireless.network`, `git mv`) | the same | `Name=home0`, `RequiredForOnline=routable`, `DHCP=yes`, `RouteMetric=20` twice |
| `30-ap0.network` | the same | `Name=ap0`, `RequiredForOnline=no`, `Address=192.168.77.1/24`, `DHCPServer=yes`, `IPMasquerade=ipv4`, `LinkLocalAddressing=no`, `IPv6AcceptRA=no`; `[DHCPServer]`: `PoolOffset=100`, `PoolSize=100`, `DNS=_server_address`, `PersistLeases=no` |
| `resolved-ap0.conf` | `${nonarch_libdir}/systemd/resolved.conf.d/10-devctl-ap0.conf` | `DNSStubListenerExtra=192.168.77.1` |
| `wpa-supplicant-interface.conf` | `${systemd_system_unitdir}/wpa_supplicant@.service.d/10-devctl-interface.conf` | `BindsTo=sys-subsystem-net-devices-%i.device` |
| `wpa_supplicant-home0.conf.in` (from `wlan0`'s, `git mv`) | `${sysconfdir}/wpa_supplicant/wpa_supplicant-home0.conf`, 0600, `CONFFILES` | as now |
| `wpa_supplicant-ap0.conf.in` | `.../wpa_supplicant-ap0.conf`, 0600, `CONFFILES` | Task 1 |

Links, made by the recipe:

- `${systemd_system_unitdir}/sys-subsystem-net-devices-<if>.device.wants/wpa_supplicant@<if>.service`
  to `../wpa_supplicant@.service`, for `home0` and `ap0`;
- `${sysconfdir}/systemd/system/wpa_supplicant@wlan0.service` to `/dev/null`.

`pkg_postinst` no longer enables a `wpa_supplicant` unit. `do_install_wpa` renders both
files, each with its own warning when its values are not given.

- [ ] Checks. `devctl_check_network` wants:
  - every line of the table, with `devctl_check_lines`; the address in `30-ap0.network`
    and the one in `10-devctl-ap0.conf` are the same;
  - for `home0` and `ap0`: the configuration is a regular file with mode 600, and
    `CHANGE_ME` only together with `disabled=1`; `ap0`'s has `mode=2`,
    `frequency=2412`, `key_mgmt=WPA-PSK`, `proto=RSN`, `pairwise=CCMP`, `group=CCMP`;
  - for both units: the link in the interface's `.wants` directory, and none with the
    unit's name in any other `*.wants` or `*.requires` directory;
  - `wpa_supplicant@wlan0.service` is a link to `/dev/null` (read as
    `devctl_check_networkd_storage` does it);
  - no line that is not a comment names `wlan0` or `wlan1` in the directories the
    present check reads, plus `resolved.conf.d`.

  `devctl_check_wpa_umask <interface>` is called for `home0` and for `ap0`.
- [ ] Bitbake `devices-controller-image`. Expected: FAIL, naming the new files, the
  links and the mask.
- [ ] Write the files and change the recipe. Comments, `SUMMARY` and `DESCRIPTION` say
  `home0` and `ap0`; so does `wait-online-any.conf`.
- [ ] Run it again. Expected: PASS, whether or not the owner's file has the new values
  yet.
- [ ] Prove the check on copies, one thing wrong in each: another address in the
  resolved file; `PersistLeases=no` missing; `ap0` also in `multi-user.target.wants`; no
  mask; mode 644; `proto=RSN` missing; `CHANGE_ME` without `disabled=1`. Expected: each
  is refused, the right one accepted.
- [ ] `systemd-analyze verify` of the PC on `wpa_supplicant@ap0.service` with its
  drop-ins. Expected: no complaint about the unit itself.
- [ ] `make test`. Expected: all pass. Commit.

## Task 5: documents and the load test

**Files:** `README.md`, `CLAUDE.md`, the runbook, the base design (8.6: a pointer to the
new design), create `docs/superpowers/runbooks/wifi-load-test.sh`.

- [ ] `wifi-load-test.sh <rounds> <URL of a file on a PC>`: runs on the board, POSIX sh,
  the round of section 3 of the spec. It loads **every** device on `ap0`. Every loop has
  an end; a signal stops its children. A line per part goes to the output and to the
  serial console. The last line is `PASS` or `FAIL: <what>`, by the spec's rules: at
  least 99 % of the router's pings answered, every device back within 60 s, free memory
  at the end not more than 10 MB below that after round 2, no `WARNING:`, `BUG:` or
  `Oops` in `dmesg`. Check with `sh -n`, and once on the PC with stubs for `ping`, `curl`,
  `iw` and `wpa_cli`: one run that passes, one with a device that does not come back.
- [ ] Runbook, new steps. Recorded results are not rewritten; the "Wi-Fi" paragraph
  before 3.1 says that from this image on `home0` stands for `wlan0` in 3.3 to 3.5, 4.3
  and 4.12.

| Step | Do | Must see |
|---|---|---|
| 3.23 The two networks | after a start: `networkctl`, `iw dev`, `systemctl --failed`, `dmesg` | `home0` on the home network; `ap0` on 2412 MHz with `192.168.77.1`; the first interface down; `wpa_supplicant@wlan0` masked; no failed unit; no `s6_validate` |
| 3.24 A device on the access point | a phone joins; a web page; SSH to `192.168.77.1` and to the `.local` name, then the name from the home network; `systemctl restart systemd-networkd` | an address from `.100` to `.199`; internet, so NAT and DNS; SSH both ways; the same after the restart |
| 3.25 The router and the dongle go away | router off for a minute; dongle out and in, three times; a start without the dongle | the phone stays; home again within a minute; no failed unit; the start is not longer (`systemd-analyze`) |
| 3.26 One hour of load | `wifi-load-test.sh 20 <URL>` with two devices, console recorded | `PASS`, no restart |
| 4.15 The older slot | `fw_setenv devctl_slot` to the other slot, restart; then back the same way | it joins the home network over the built-in adapter |

- [ ] Runbook 4.7 ("the only open port is SSH"): from this image on, port 53 on
  `192.168.77.1` as well.
- [ ] README: the two new values; the two networks and how to reach the board on each;
  what is lost without the dongle; the limits of the spec's section 8; the journal
  example uses `home0`. It says that NAT and the access point are not verified on
  hardware until the runbook has the results.
- [ ] `CLAUDE.md`, "Values shared between files": `home0`, `ap0`, the address and the
  channel, with every place that repeats them.
- [ ] `git grep -n 'wlan[01]'`: every line left is a recorded result, a plan, a spec, the
  mask, or a test's sample name. `make test`. Commit.

## Task 6: build, review, install

- [ ] The owner adds `AP_SSID` and `AP_PSK` to `wifi-credentials.env`. Without them the
  image is built with the access point off.
- [ ] `make build`. Expected: every check passes, and the log of the run that makes the
  root file system has the line `wpa_supplicant-ap0.conf: no placeholder network
  CHANGE_ME`. That there is no warning about missing credentials proves nothing: a run
  that takes the recipe from the cache does not print it.
- [ ] Review of the whole branch by a fresh reviewer (Fable), with the spec, this plan
  and its Review focus. Fix, build again.
- [ ] **Ask the owner**, then: list the files changed in the board's `/etc` (names only)
  and look for any that would hide a new one or name `wlan0`; install the update; restart
  with the serial console recorded.
- [ ] Run 3.23 to 3.26 and 4.15 with the owner (router, phone and dongle are theirs) and
  record the results.
- [ ] **Ask the owner**, then push and open the pull request.
