#!/bin/sh
# Wi-Fi load test, runbook step 3.26. Runs on the board (BusyBox ash):
#
#   sh wifi-load-test.sh <rounds> <URL of a file on a PC of the home network>
#
# It loads both adapters at once: every device on the access point (ap0) with
# large pings, the home connection (home0) with pings to the router and
# downloads from the PC. A round takes about three minutes; 20 take an hour:
#   heavy       four ping streams, shared among the devices, while the board
#               pings the router and downloads twice;
#   disconnect  under the same load the board throws every device off the
#               access point; each has to come back by itself;
#   light       one ping a second to the router, then a small download;
#   rest        nothing.
# It changes no setting. Each part's line goes to the output and to the serial
# console, where the last one stays readable if the board restarts by itself.
# No address of a device or of the home network is printed.
#
# The last line is "PASS" or "FAIL: <what>" (exit status 0 or 1; 2: the test
# could not start). It fails when
#   - less than 99 % of the pings to the router were answered,
#   - a device was not back 60 seconds after it was thrown off,
#   - at the end more than 10 MB less memory is free than after round 2,
#   - the kernel printed WARNING:, BUG: or Oops,
#   - wpa_supplicant refused to throw a device off.

AP=${AP:-ap0}
HOME_IF=${HOME_IF:-home0}
CONSOLE=${CONSOLE:-/dev/ttyS0}
KMSG=${KMSG:-/dev/kmsg}
MEMINFO=${MEMINFO:-/proc/meminfo}
THERMAL=${THERMAL:-/sys/class/thermal/thermal_zone0/temp}
# Seconds: the load of a heavy part, the wait for a device, light, rest.
HEAVY=${HEAVY:-24}
BACK=${BACK:-60}
LIGHT=${LIGHT:-90}
REST=${REST:-60}

children=""
work=""

uptime_s() { cut -d. -f1 /proc/uptime; }

say() {
	echo "$*"
	# The console may be missing or busy: that must not stop the test.
	printf '\r\nTEST %s s: %s\r\n' "$(uptime_s)" "$*" 2>/dev/null >> "$CONSOLE" || :
}

stop_children() {
	# shellcheck disable=SC2086 # a list of process ids
	[ -z "$children" ] || kill $children 2>/dev/null
	children=""
}

cleanup() {
	stop_children
	[ -z "$work" ] || rm -rf "$work"
}

cannot() { echo "cannot start: $*" >&2; exit 2; }

# The devices on the access point, a line each: its MAC address, and its IPv4
# address when the board knows it.
devices() {
	ip neigh show dev "$AP" > "$work/neigh"
	iw dev "$AP" station dump | awk -v neigh="$work/neigh" '
		BEGIN {
			while ((getline line < neigh) > 0) {
				n = split(line, f, " ")
				for (i = 2; i < n; i++)
					if (f[i] == "lladdr" && f[1] ~ /^[0-9.]+$/) ip[f[i + 1]] = f[1]
			}
		}
		/^Station/ { print $2, ip[$2] }'
}

# load <seconds> <address>: one stream of large pings. ping ends at once when
# the device is away, so it is started again until the time is over.
load() {
	load_end=$(($(uptime_s) + $1))
	while [ "$(uptime_s)" -lt "$load_end" ]; do
		ping -w 2 -i 0.002 -s 1400 -I "$AP" "$2" > /dev/null 2>&1 || sleep 1
	done
}

# start_load <seconds>: four streams, shared among the devices in
# $work/devices that have an address; one each when there are more than four.
start_load() {
	addresses=$(awk 'NF > 1 { print $2 }' "$work/devices")
	[ -n "$addresses" ] || return 0
	streams=0
	while [ "$streams" -lt 4 ]; do
		for address in $addresses; do
			load "$1" "$address" &
			children="$children $!"
			streams=$((streams + 1))
		done
	done
}

wait_load() {
	# shellcheck disable=SC2086 # a list of process ids
	[ -z "$children" ] || wait $children
	children=""
}

# router <count> <seconds between two>: ping the router, add to the totals and
# leave the result in $router_said.
router() {
	ping -c "$1" -i "$2" -W 1 -I "$HOME_IF" "$gateway" > "$work/router" 2>/dev/null
	got=$(awk '/packets transmitted/ { print $4 }' "$work/router")
	sent_total=$((sent_total + $1))
	got_total=$((got_total + ${got:-0}))
	router_said="router answered ${got:-0} of $1"
}

# download <curl options>: one download over the home connection; prints its
# speed, or that it failed. One that the time limit ends is no failure.
download() {
	speed=$(curl -s -f --interface "$HOME_IF" -o /dev/null -w '%{speed_download}' "$@" "$url")
	case $? in
		0 | 28) echo "$speed" | awk '{ printf "%.1f Mbit/s\n", $1 * 8 / 1000000 }' ;;
		*) echo "failed" ;;
	esac
}

free_kb() { awk '/^MemAvailable:/ { print $2 }' "$MEMINFO"; }

temperature() {
	t=$(cat "$THERMAL" 2>/dev/null)
	echo "$((${t:-0} / 1000)) C"
}

add_failure() { failures="$failures${failures:+; }$1"; }

# missing: how many devices of $work/devices are not on the access point.
missing() {
	iw dev "$AP" station dump | awk '/^Station/ { print $2 }' > "$work/now"
	awk -v now="$work/now" '
		BEGIN { while ((getline mac < now) > 0) here[mac] = 1 }
		!($1 in here) { n++ }
		END { print n + 0 }' "$work/devices"
}

# --- Start --------------------------------------------------------------------

case ${1:-} in
	'' | *[!0-9]* | 0*) echo "usage: sh wifi-load-test.sh <rounds> <URL>" >&2; exit 2 ;;
esac
[ $# -eq 2 ] || { echo "usage: sh wifi-load-test.sh <rounds> <URL>" >&2; exit 2; }
rounds=$1
url=$2

trap cleanup EXIT
trap 'say "stopped by a signal"; exit 130' INT TERM HUP
work=$(mktemp -d) || cannot "no temporary directory"

gateway=$(ip -4 route show default dev "$HOME_IF" 2>/dev/null | awk '{ print $3; exit }')
[ -n "$gateway" ] || cannot "$HOME_IF has no route to a router"
devices > "$work/devices"
[ -s "$work/devices" ] || cannot "no device is on the access point $AP"
awk 'NF > 1 { found = 1 } END { exit !found }' "$work/devices" ||
	cannot "the board knows no address of a device on $AP: open a web page on it first"
curl -s -f --interface "$HOME_IF" -m 10 -r 0-999 -o /dev/null "$url"
case $? in
	0 | 28) ;;
	*) cannot "the file on the PC cannot be downloaded over $HOME_IF" ;;
esac

# Only the kernel's messages after this line count.
marker="wifi-load-test $$ started"
echo "$marker" > "$KMSG" 2>/dev/null || :

sent_total=0
got_total=0
memory_before=""
failures=""
not_back=0
refused=0
say "start: $rounds rounds, devices on the access point: $(grep -c . "$work/devices"), $(free_kb) kB free, $(temperature)"

# --- Rounds -------------------------------------------------------------------

round=0
while [ "$round" -lt "$rounds" ]; do
	round=$((round + 1))

	devices > "$work/devices"
	count=$(grep -c . "$work/devices")
	addressed=$(awk 'NF > 1' "$work/devices" | grep -c .)
	start_load "$HEAVY"
	router 40 0.1
	first=$(download -m 10)
	second=$(download -m 10)
	wait_load
	say "round $round heavy: loaded $addressed of $count devices; $router_said; downloads $first, $second; $(temperature)"

	if [ "$count" -gt 0 ]; then
		start_load 9
		sleep 3
		while read -r mac address; do
			[ "$(wpa_cli -i "$AP" deauthenticate "$mac")" = OK ] || refused=$((refused + 1))
		done < "$work/devices"
		thrown=$(uptime_s)
		sleep 2
		away=$(missing)
		while [ "$away" -gt 0 ] && [ $(($(uptime_s) - thrown)) -lt "$BACK" ]; do
			sleep 1
			away=$(missing)
		done
		waited=$(($(uptime_s) - thrown))
		wait_load
		if [ "$away" -gt 0 ]; then
			not_back=$((not_back + away))
			say "round $round disconnect: $away of $count devices not back after $waited s"
		else
			say "round $round disconnect: $count of $count devices back within $waited s"
		fi
	else
		say "round $round disconnect: no device on the access point"
		not_back=$((not_back + 1))
	fi

	router "$LIGHT" 1
	say "round $round light: $router_said; small download $(download -m 8 -r 0-99999)"

	sleep "$REST"
	memory=$(free_kb)
	[ "$round" -ne 2 ] || memory_before=$memory
	say "round $round rest: $memory kB free, $(temperature)"
done

# --- Result -------------------------------------------------------------------

if [ $((got_total * 100)) -lt $((sent_total * 99)) ]; then
	add_failure "the router answered only $got_total of $sent_total pings"
fi
if [ "$not_back" -gt 0 ]; then
	add_failure "$not_back times a device was not back within $BACK s"
fi
if [ "$refused" -gt 0 ]; then
	add_failure "$refused times wpa_supplicant did not throw a device off"
fi
if [ -n "$memory_before" ] && [ $((memory_before - memory)) -gt 10240 ]; then
	add_failure "$((memory_before - memory)) kB less memory is free than after round 2"
fi
# When the marker is gone, the kernel printed so much that it fell out of the
# buffer: then the whole buffer is newer.
dmesg > "$work/dmesg"
bad=$(awk -v marker="$marker" '
	index($0, marker) { n = 0; next }
	/WARNING:|BUG:|Oops/ { n++ }
	END { print n + 0 }' "$work/dmesg")
if [ "$bad" -gt 0 ]; then
	add_failure "$bad kernel messages with WARNING:, BUG: or Oops (dmesg)"
fi

say "end: router answered $got_total of $sent_total pings, $memory kB free"
if [ -n "$failures" ]; then
	say "FAIL: $failures"
	exit 1
fi
say "PASS"
