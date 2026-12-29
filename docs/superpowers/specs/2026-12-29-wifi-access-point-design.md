# Wi-Fi access point and dongle — design

Date: 2026-12-29. Status: approved by the owner on 2026-12-29.
Size: a project, in two parts that can be built and installed one after the
other. It changes the network part of the base firmware
(`2026-12-13-base-firmware-design.md`, section 8.6).

Parts marked **(owner)** were decided by the owner. Everything else is the
designer's proposal.

## 1. Intent

The board is going to collect readings from Wi-Fi sensors, and the owner will
set those sensors up on a web page **(owner)**. For that the board gets a Wi-Fi
network of its own, and stays on the home network at the same time.

- **The built-in adapter becomes the access point (owner).** Sensors and phones
  join it.
- **A USB dongle with the MT7601 chip becomes the home connection (owner).** The
  built-in adapter has that job today.
- **The board passes traffic on with NAT (owner)**, so that a phone on the access
  point has internet. Without internet a phone leaves the network by itself;
  that happened in the tests.

The web page will run on the board **(owner)**. The page, and the program that
collects the readings, are a separate project. This design only makes sure that
both networks reach the board.

## 2. Goals

1. The board joins the home network over the dongle and offers an access point on
   the built-in adapter, without anyone doing anything after a start.
2. When the home router goes away, the access point stays up, and the board is
   back on the home network within a minute of the router's return.
3. A device on the access point gets an address, reaches the board and, through
   it, the internet.
4. The board can be reached by SSH, and later by its web page, from both
   networks. The access point is the second way in when the router or the dongle
   fails.
5. A missing or late dongle does not hold up the start. A dongle plugged in later
   is used without a restart.
6. The access point's name and password never get into git.
7. Part 2: after a crash the kernel's last messages can be read on the board.

**Non-goals:** the web page and the sensor program; keeping devices on the access
point away from the home network or the internet; a firewall; IPv6 on the access
point; 5 GHz (neither adapter has it); automatic use of the built-in adapter as
the home connection when the dongle is missing; `confirm-boot` checking the Wi-Fi.

**Anti-goals:** a wrong or missing password that leaves an open access point; an
update after which the older slot can no longer join the home network.

## 3. What was measured

A trial on the board on 2026-12-28, with drivers and settings loaded into RAM and
nothing installed. One phone was the only client. An outage was simulated by making
the board look for a network that does not exist, for 40 seconds or more.

The kernel has no NAT yet, so the trial passed the phone's traffic on another way
(proxy ARP). **NAT and the DNS arrangement of section 6.4 rest on the sources, not
on a trial.**

| | Built-in adapter does both jobs | Dongle + built-in adapter |
|---|---|---|
| Pings the phone answered during outages | from 0 to 200 of 200, up to 18 s late | 799 of 800, at most 2.6 s late |
| Phone stayed connected during outages | no | yes |
| Back on the router with the phone connected | 26 s, 42 s, once not within 82 s; 11 of 13 attempts failed | 2 to 7 s, always at the first attempt |
| Pings answered with the router there | 7 to 35 of 50 | 47 to 50 of 50 |

Searching only the router's channel instead of all 13 did not make the first
arrangement reliable.

**The load test**, one hour on the second arrangement, 20 rounds of about three
minutes. It needs nothing that is not in the image, and a PC on the home network
that serves a file over HTTP. A round:

1. *Heavy*, about 30 s: four `ping` streams at once to the phone (1400 bytes, 2 ms
   apart), while the board pings the router 40 times and downloads twice from the
   PC over the dongle.
2. *Disconnection*: under the same load the board itself throws the phone off the
   access point (`wpa_cli deauthenticate`). The phone has to come back by itself.
3. *Light*, 90 s: one ping a second to the router, then 100 kB from the PC.
4. *Rest*, 60 s.

Result: no restart, no kernel error; 2600 of 2600 pings to the router answered; after
18 of the 19 disconnections the phone came back at once; 43 °C at most; free memory
did not fall. The dongle downloaded 0.1 to 12 Mbit/s during the heavy part,
typically 4. The owner also switched the phone's Wi-Fi off and on about 13 times
during that hour, which did no harm.

**One crash is unexplained.** On 2026-12-28 at about 21:00 the board restarted by
itself during the first load test of the second arrangement. The log has nothing
about it, the console was not being recorded, and it did not happen again. Part 2
exists because of it.

## 4. Facts and constraints

| Fact | Source |
|---|---|
| The dongle (USB `148f:7601`) needs `CONFIG_MT7601U` and the firmware file `mt7601u.bin`. The driver can only be a client | kernel 6.18 source; trial |
| `mac80211`, which it depends on, is already built as a module | kernel `.config` |
| On a long USB extension cable the dongle failed at every start; straight in the board it always worked | trial |
| The dongle's driver prints 16 long warnings at every start (`s6_validate`), because power values stored in this dongle are out of range. It then uses the value cut to size | trial; `mt7601u/eeprom.h` |
| Both drivers ask for the name `wlan%d`, so who gets `wlan0` depends on who is first | driver sources |
| The built-in driver makes two interfaces. Its module parameters `ifname` and `if2name` set their names | `rtl8189fs`, `os_dep/linux/os_intfs.c` |
| The trial's access point ran on the second interface in all the long tests | trial |
| **At most 15 devices can be on the access point at once.** The chip has 16 entries for them, and the access point's broadcasts take one | `rtl8189fs`: `rtl8188f_hal_init.c` (`macid_num`), `rtw_sta_mgt.c` (`rtw_aid_alloc`), `rtw_wlan_util.c` |
| The `wpa_supplicant` in the image can run a WPA2 access point | trial |
| The access point delivers late to a phone that is dozing, up to about 3 s. The same phone answers the home router faster | trial |
| networkd's DHCP server does not start in our image unless `PersistLeases=no`: the service that announces permanent storage is masked | systemd 259.5 source; trial |
| It picks a client's address from the client's identity, so a device normally keeps its address when the board restarts | systemd 259.5 source |
| It learns the DNS servers of the home connection only when it is set up. The access point is up before the home connection, so it would hand out none | systemd 259.5 source |
| `IPMasquerade=ipv4` makes networkd write the NAT rules itself, with nf_tables and without the program `nft`, and turns forwarding on for all interfaces. It uses the expressions `fib`, `nat` and `masq`, for IPv4 only | systemd 259.5 source |
| The kernel has connection tracking, but neither NAT nor nf_tables | kernel `.config` |
| `wpa_supplicant@.service` waits for its interface. Wanted by `multi-user.target`, as today, it holds the start up for 90 s if the interface is missing | unit file; systemd default |
| `/etc` changes live in one overlay shared by both slots. The older slot needs `wpa_supplicant-wlan0.conf` and `wpa_supplicant@wlan0` | base design 8.4 |

## 5. Approaches

**Who does what:**

| Approach | Trade-off | |
|---|---|---|
| Dongle = home connection, built-in adapter = access point | Two radios on distant channels; one more part and driver, more power | **Chosen (owner)** |
| Built-in adapter does both | No extra part; unreliable when the router goes away (section 3) | Tested, rejected |
| Dongle = access point | Its driver cannot do it | |

**How the access point is made:**

| Approach | Trade-off | |
|---|---|---|
| `wpa_supplicant`, addresses and NAT by networkd | Everything is in the image already, except the kernel options; tested | **Chosen (owner)** |
| `hostapd`, with the rest as above | More settings; one more package. Nothing seen in the trial needs it, and the late deliveries come from the driver | |
| `hostapd` + `dnsmasq` + own firewall rules | The usual recipe elsewhere; three more parts to configure and update | |

## 6. Part 1: access point and dongle

### 6.1 Names of the interfaces

Fixed names that say what the interface is for, whatever order the drivers start
in:

| Name | Interface | Set by |
|---|---|---|
| `home0` | the dongle | a `.link` file that matches the driver `mt7601u` |
| `ap0` | the built-in adapter's second interface | the module option `if2name=ap0` |
| `wlan0` (as a rule) | the built-in adapter's first interface: unused, stays down | nothing |

The access point is on the second interface because that is what the long tests
ran on. Matching by driver, not by USB port, lets the dongle go into any port. It
also means one dongle of this kind only: with a second one, which of them becomes
`home0` is not defined.

### 6.2 The home connection, `home0`

- `wpa_supplicant@home0` with `wpa_supplicant-home0.conf`, written at build time
  from `WIFI_SSID`, `WIFI_PSK` and `WIFI_COUNTRY` exactly as `wlan0`'s is now, and
  mode 0600.
- A `.network` file with today's settings for Wi-Fi: DHCP, `RouteMetric=20`,
  `RequiredForOnline=routable`. Ethernet stays preferred.
- The dongle has another MAC address than the built-in adapter, so the router
  gives the board a new address. The name `devices-controller-xxxxxx.local` stays:
  it comes from the Ethernet address.

### 6.3 The access point, `ap0`

- `wpa_supplicant@ap0` with `wpa_supplicant-ap0.conf`: access point mode, WPA2
  with CCMP only, **channel 1** (2412 MHz). The owner asked for channels as far
  apart as possible; the router is on 11.
- **Name and password** are two new values in `wifi-credentials.env`: `AP_SSID`
  and `AP_PSK`, with the same rules and messages as `WIFI_SSID` and `WIFI_PSK`.
  The country is `WIFI_COUNTRY`.
  - Both missing: the image has the access point turned off, and the build prints
    a warning, as it does for the home network today.
  - One missing, or a value against the rules: the build stops.
  - There is never an open access point, nor one with a known password.
- **One board per credentials file.** Two boards built from the same file would offer
  the same network, and a sensor could join either. A second board needs its own
  `AP_SSID`.
- Like the home password, these values are in clear in the image, the update file,
  `build/` and `sstate-cache/`.

### 6.4 Addresses, names and internet for the devices

A `.network` file for `ap0`:

- The board is `192.168.77.1/24`. A home network with the same range would not
  work; the address is written in as few places as possible.
- networkd's DHCP server hands out `.100` to `.199`. `.2` to `.99` stay free for
  sensors with a fixed address. `PersistLeases=no` (section 4).
- **The board is the DNS server** it hands out (`DNS=_server_address`), and
  systemd-resolved also listens on `192.168.77.1` (`DNSStubListenerExtra=`). A
  device that joins before the home connection is up then still has a working
  name service later.
- `IPMasquerade=ipv4`: NAT towards whichever connection leads out, Ethernet
  included.
- `RequiredForOnline=no`: the access point alone must not count as "online", or
  the clock's NTP client would believe there is a network.

Avahi already answers on every interface, so the board's `.local` name works on
the access point too.

### 6.5 When things start

Both `wpa_supplicant` instances are started **by their interface appearing** and
stopped when it goes, not by `multi-user.target`:

- no dongle: the start does not wait, and nothing is reported as failed;
- dongle plugged in later, or pulled out and put back: the board joins again.

### 6.6 The older slot

- The new files have new names. `wpa_supplicant-wlan0.conf`, `25-wireless.network`
  and the enabled `wpa_supplicant@wlan0` are no longer in the new image. The older
  image has its own copies and goes on using the built-in adapter.
- **The new image masks `wpa_supplicant@wlan0`.** If it was ever switched off and
  on again on the board, the overlay in `/etc` holds a link that would start it in
  the new image too. The built-in adapter would then join the home network and
  pull the access point to the router's channel.
- Home credentials changed on the board with `wpa_cli` are in the file of
  `wlan0` and are not taken over. README says so.

### 6.7 Kernel, driver and firmware

- New options, as modules: `CONFIG_MT7601U`, `CONFIG_NF_NAT`,
  `CONFIG_NF_TABLES`, `CONFIG_NFT_NAT`, `CONFIG_NFT_MASQ`,
  `CONFIG_NFT_FIB_IPV4`; and `CONFIG_NF_TABLES_IPV4=y`, which cannot be a module.
- A kernel patch, made with `git format-patch`, that takes the warning out of
  `s6_validate` and keeps the cut. 16 traces are about 750 lines on the console
  and in the log at every start, and they hide real errors.
- The firmware from openembedded-core's package `linux-firmware-mt7601u`.

### 6.8 Checks

**Unit tests:** `devctl.wificreds` for the new values and the turned-off access
point.

**The build stops** when one of these is not so (each check is added first and
seen to fail):

- the kernel options above, in `DEVCTL_REQUIRED_CONFIG`;
- the dongle's module and its firmware file are in the image;
- the names: the `.link` file for `home0`, `if2name=ap0` for the built-in driver;
- both `wpa_supplicant` files are regular files with mode 0600. A placeholder
  network is turned off. The access point has WPA2 and channel 1;
- both `wpa_supplicant` services are started by their interface and not by
  `multi-user.target`, and `wpa_supplicant@wlan0` is masked;
- `ap0`'s address, DHCP server, `PersistLeases=no`, NAT and
  `RequiredForOnline=no`; resolved listens on the same address;
- nothing else configures `wlan0` or `wlan1`.

The present checks for `wlan0` are replaced by these.

**On the board** (new runbook steps, for the image as installed):

1. After a start: `home0` on the home network, `ap0` on channel 1, no failed unit,
   no warning from the dongle's driver.
2. A phone on the access point gets an address and internet, and SSH works to the
   board's address and to its `.local` name, from both networks.
3. The home router switched off for a minute, for real: the phone stays connected,
   and the board is back within a minute of the router being ready.
4. The dongle pulled out and put back; and a start without it, which must not take
   90 seconds longer.
5. The one-hour load test of section 3, with the console recorded and at least two
   devices on the access point. Passed when: no restart and no kernel error; at
   least 99 % of the pings to the router answered; after every disconnection the
   device is back within a minute; free memory does not keep falling. The runbook
   gets the script.
6. The older slot still joins the home network over the built-in adapter.

### 6.9 Installing it

It is an update file. U-Boot, the partitions and `/data` need no change. The
dongle must be in the board before the restart, plugged in directly. SSH drops at
the restart, and the board then has a new address on the home network. The serial
console should be connected for the first start, because `confirm-boot` ends the
trial without looking at the Wi-Fi.

## 7. Part 2: the kernel's last messages

**Idea:** the kernel also writes its messages to a reserved piece of RAM
(`ramoops`). After a restart without a power cut the next start finds them there
and copies them into the log on the SSD.

**First, a test that decides (gate):** does this board's RAM keep its content over
a restart? The boot loader sets the memory up again, and nobody has checked what
that does to it. If the content is lost, part 2 is dropped, and a crash can only be
caught by recording the serial console.

**The test's result (2026-12-29): it is kept.** A throwaway kernel module wrote a
pattern to 256 MiB of free memory and looked for it after the restart:

| | Restart with `reboot` | All CPUs stopped, restart by the watchdog |
|---|---|---|
| Pages still exact | 64753 of 65535 | 62959 of 65535 |
| Pages with single wrong bits | 0 | 0 |

The other pages hold new data: they were used while U-Boot and Linux started. From
`0x50000000` to `0x58EFFFFF` every page was exact both times. The kernel's last
message before the CPUs stopped is not in the log on the SSD: that is the gap this
part closes. Not tested: a hot board (this one was at about 40 °C), and a power cut,
after which the content is lost.

So:

- a kernel patch reserves the memory in the device tree, 512 KiB at `0x50000000`,
  with error correction for a hot board;
- `CONFIG_PSTORE_RAM=y` and `CONFIG_PSTORE_CONSOLE=y`, which keeps the console's
  messages and not only those of a crash the kernel noticed;
- `systemd-pstore`, switched on in systemd's build, with `Storage=journal`: the
  journal is on the SSD, `/var/lib` is not. No script of our own;
- a drop-in for `systemd-pstore.service` that clears `StateDirectory=`. The unit runs
  before `/var/lib` is writable and would fail there at every restart, as
  `systemd-networkd-persistent-storage.service` did (runbook 2.7). With
  `Storage=journal` it does not need the directory;
- a build check for each, and a runbook step that crashes the kernel on purpose
  and reads the messages after the restart.

One limit: once the old messages are copied, the kernel empties that memory, and the
messages of the running start up to that moment go with them. They are in the log on
the SSD, unless the board crashes again before the log is written there.

Part 2 does not need part 1. It has its own pull request, so that a failed gate
does not hold up the access point.

## 8. Limits and risks

- **The unexplained crash.** The load test passed for an hour, which does not
  prove the cause is gone. A weak power supply is one possible cause: the board,
  the SSD and the dongle hang on one micro USB socket, and the supply's rating is
  not known yet.
- **15 devices at most**, sensors and phones together. More than one at a time has
  not been tried yet.
- **Late deliveries.** A request *to* a dozing device can take about 3 seconds. A
  sensor that sends its readings by itself should hardly notice.
- **The router's channel.** Set to "automatic", the router can move close to
  channel 1. It should stay on 11; that is a setting in the router.
- **Everyone with the access point's password** reaches the board's SSH, the home
  network and the internet. Before the board is claimed, SSH accepts an empty
  password, as on the home network today.
- **Slow home connection under load:** typically 4 Mbit/s while the access point is
  busy.

## 9. Documents to change

- README: the credentials file, the two networks, the dongle, what is lost without
  it, the limits above.
- Runbook: the steps of 6.8 and 7, and the present steps that name `wlan0`.
- `CLAUDE.md`: the shared values (interface names, the access point's address and
  channel) and where they are repeated.
- Base design 8.6: a pointer to this document.

## 10. Left to the builder

- File names and their numbers, and whether the new files stay in
  `devctl-network`.
- How the services are tied to their interfaces, as long as 6.5 holds.
- How the turned-off access point is written, as long as it cannot start.
