#!/bin/sh
# Host tests for set-hostname. No board and no Yocto build needed: /sys/class/net
# and /etc/hostname are faked through the script's DEVCTL_MDNS_* seams, and the
# kernel hostname is set through a stub "hostname" on PATH that logs its call.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/set-hostname"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ORIG_PATH=$PATH

pass=0
fail=0

check() {
	# check <description> <expected> <actual>
	if [ "$2" = "$3" ]; then
		pass=$((pass + 1))
		echo "ok - $1"
	else
		fail=$((fail + 1))
		echo "NOT OK - $1: expected [$2], got [$3]"
	fi
}

fresh_env() {
	rm -rf "$WORK"
	mkdir -p "$WORK/sys" "$WORK/etc" "$WORK/bin"
	cat > "$WORK/bin/hostname" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$WORK/hostname.log"
STUB
	chmod +x "$WORK/bin/hostname"
	# Stub "logger": nothing may reach the developer's syslog.
	printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/logger"
	chmod +x "$WORK/bin/logger"
	PATH="$WORK/bin:$ORIG_PATH"
	export PATH
	export DEVCTL_MDNS_NET_SYS="$WORK/sys"
	export DEVCTL_MDNS_HOSTNAME_FILE="$WORK/etc/hostname"
	export DEVCTL_MDNS_SET_KERNEL_HOSTNAME=1
	export DEVCTL_MDNS_RETRY_SECONDS=0
	rc=0
}

# fake_nic <name> <address>
fake_nic() {
	mkdir -p "$WORK/sys/$1"
	printf '%s\n' "$2" > "$WORK/sys/$1/address"
}

# run_script: runs the script, keeps its exit status in $rc and its output
# (standard output and error) in $WORK/out.
run_script() {
	rc=0
	"$SCRIPT" > "$WORK/out" 2>&1 || rc=$?
}

# content <file>: the file's content, or "(none)" when it does not exist.
content() {
	if [ -e "$1" ]; then cat "$1"; else echo "(none)"; fi
}

# --- name_uses_last_six_hex_of_eth0 (upper-case MAC) --------------------------
fresh_env; fake_nic eth0 02:42:AC:A1:B2:C3; run_script
check "hostname" "devices-controller-a1b2c3" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"
check "upper-case MAC: kernel hostname" "devices-controller-a1b2c3" "$(content "$WORK/hostname.log")"
check "upper-case MAC: exit status" "0" "$rc"

# --- lower-case MAC -----------------------------------------------------------
fresh_env; fake_nic eth0 00:11:22:aa:bb:cc; run_script
check "lower-case MAC" "devices-controller-aabbcc" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# --- the on-SoC NIC renamed end0 by udev's predictable names -------------------
fresh_env; fake_nic end0 00:11:22:aa:bb:cd; run_script
check "NIC named end0" "devices-controller-aabbcd" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# --- end0 wins over eth0 (once the on-SoC NIC is renamed end0, a dongle can be
# eth0); only wired on-SoC names count, never the Wi-Fi address ---------------
fresh_env; fake_nic end0 00:11:22:00:00:01; fake_nic eth0 00:11:22:00:00:02
fake_nic wlan0 de:ad:be:ef:00:11; run_script
check "end0 preferred over eth0" "devices-controller-000001" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# fake_usb <name>: makes the interface's "device" link lead into a USB device.
fake_usb() {
	mkdir -p "$WORK/devices/usb1/1-1/1-1:1.0"
	ln -s "$WORK/devices/usb1/1-1/1-1:1.0" "$WORK/sys/$1/device"
}
# fake_soc <name>: the "device" link leads to the on-SoC Ethernet controller.
fake_soc() {
	mkdir -p "$WORK/devices/platform/soc/1c30000.ethernet"
	ln -s "$WORK/devices/platform/soc/1c30000.ethernet" "$WORK/sys/$1/device"
}

# an eth0 that is a USB dongle never names the board
fresh_env; fake_nic eth0 00:11:22:00:00:09; fake_usb eth0; run_script
check "USB eth0 only: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"
check "USB eth0 only: file not written" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"

# a dongle as eth0 next to the on-SoC end0: end0 names the board
fresh_env; fake_nic end0 00:11:22:00:00:01; fake_soc end0
fake_nic eth0 00:11:22:00:00:09; fake_usb eth0; run_script
check "USB eth0 and SoC end0" "devices-controller-000001" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# eth0 alone, on the SoC (the kernel name before udev renames it)
fresh_env; fake_nic eth0 00:11:22:00:00:02; fake_soc eth0; run_script
check "SoC eth0 alone" "devices-controller-000002" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# a USB end0 (not the on-SoC one) is refused too
fresh_env; fake_nic end0 00:11:22:00:00:03; fake_usb end0; run_script
check "USB end0 only: fallback" "devices-controller" "$(content "$WORK/hostname.log")"

# --- no eth0 at all (only wlan0): fallback name for this boot, not saved ------
fresh_env; fake_nic wlan0 de:ad:be:ef:00:11; run_script
check "no eth0: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"
check "no eth0: file not written" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"
check "no eth0: exit status" "0" "$rc"

fresh_env; run_script
check "no NIC at all: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"
check "no NIC at all: file not written" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"

# --- unreadable, all-zero and malformed addresses: fallback ------------------
# "address" a directory: the file exists and reading it fails, for root too.
fresh_env; mkdir -p "$WORK/sys/eth0/address"; run_script
check "unreadable address: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"
check "unreadable address: file not written" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"
check "unreadable address: exit status" "0" "$rc"

fresh_env; fake_nic eth0 00:00:00:00:00:00; run_script
check "all-zero address: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"
check "all-zero address: file not written" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"

fresh_env; fake_nic eth0 ""; run_script
check "empty address: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"

fresh_env; fake_nic eth0 "not-a-mac"; run_script
check "malformed address: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"

fresh_env; fake_nic eth0 "02:42:ac:a1:b2"; run_script
check "five-byte address: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"

# an unusable first candidate (end0) does not hide a good eth0: each way of
# being unusable continues with the next interface
fresh_env; mkdir -p "$WORK/sys/end0/address"; fake_nic eth0 00:11:22:aa:bb:ce; run_script
check "unreadable end0, good eth0" "devices-controller-aabbce" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"
fresh_env; fake_nic end0 "not-a-mac"; fake_nic eth0 00:11:22:aa:bb:cf; run_script
check "malformed end0, good eth0" "devices-controller-aabbcf" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"
fresh_env; fake_nic end0 00:00:00:00:00:00; fake_nic eth0 00:11:22:aa:bb:d0; run_script
check "all-zero end0, good eth0" "devices-controller-aabbd0" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"

# --- idempotent: an existing hostname is never overwritten --------------------
fresh_env; printf 'already-set\n' > "$DEVCTL_MDNS_HOSTNAME_FILE"; fake_nic eth0 00:11:22:aa:bb:cc; run_script
check "existing hostname kept" "already-set" "$(cat "$DEVCTL_MDNS_HOSTNAME_FILE")"
check "existing hostname: exit status" "0" "$rc"

# --- hostname file that cannot be written (degraded boot: /etc is read-only) --
# The directory of the file does not exist, so the write fails for root too.
fresh_env; fake_nic eth0 02:42:AC:A1:B2:C3
export DEVCTL_MDNS_HOSTNAME_FILE="$WORK/no-such-dir/hostname"
run_script
check "unwritable file: kernel hostname still set" "devices-controller-a1b2c3" "$(content "$WORK/hostname.log")"
check "unwritable file: exit status (unit must not fail)" "0" "$rc"
check "unwritable file: nothing created" "(none)" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"

# The same, with a directory where the file should be.
fresh_env; fake_nic eth0 02:42:AC:A1:B2:C3
mkdir "$WORK/etc/hostname"
run_script
check "file is a directory: kernel hostname still set" "devices-controller-a1b2c3" "$(content "$WORK/hostname.log")"
check "file is a directory: exit status" "0" "$rc"

# --- a NIC that appears late is waited for, up to DEVCTL_MDNS_RETRY_SECONDS ---
fresh_env; export DEVCTL_MDNS_RETRY_SECONDS=5
( sleep 1; fake_nic eth0 02:42:AC:A1:B2:C3 ) &
late=$!
run_script
wait "$late"
check "NIC appearing after 1 s" "devices-controller-a1b2c3" "$(content "$DEVCTL_MDNS_HOSTNAME_FILE")"

# ... and given up on after the limit, with the fallback name.
fresh_env; export DEVCTL_MDNS_RETRY_SECONDS=1; run_script
check "NIC never appears: kernel hostname" "devices-controller" "$(content "$WORK/hostname.log")"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
