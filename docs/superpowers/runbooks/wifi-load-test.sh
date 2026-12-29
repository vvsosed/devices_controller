#!/bin/sh
# Wi-Fi load test, runbook step 3.26. Runs on the board (BusyBox ash):
#
#   sh wifi-load-test.sh <rounds> <URL of a file on a PC of the home network>
#
# It loads both adapters at once: every device on the access point (ap0) with
# large pings, the home connection (home0) with pings to the router and
# downloads from the PC. A round takes about three minutes; 20 take an hour:
#   heavy       at least four ping streams, as many to each device, while the
#               board pings the router and downloads twice;
#   disconnect  under the same load the board throws every device off the
#               access point; each has to come back by itself;
#   light       one ping a second to the router, then a slow download;
#   rest        nothing.
# It changes no setting. Each part's line goes to the output and to the serial
# console, where the last one stays readable if the board restarts by itself.
# No address of a device or of the home network is printed.
# The devices are those on the access point at the start: one that leaves for
# good fails the test, one that joins later is not looked at.
#
# The last line is "PASS" or "FAIL: <what>" (exit status 0 or 1; 2: the test
# could not start). It fails when
#   - less than 99 % of the pings to the router were answered,
#   - less than 80 % of the downloads brought any data,
#   - a device did not answer a ping, in ten tries,
#   - a device had no new connection 60 seconds after it was thrown off; one
#     that was not thrown off at all counts too: its connection is the old one,
#   - at the end more than 10 MB less memory is free than after round 2,
#   - the kernel printed WARNING:, BUG: or Oops, or a USB device went away.

AP=${AP:-ap0}
HOME_IF=${HOME_IF:-home0}
CONSOLE=${CONSOLE:-/dev/ttyS0}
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

# start_load <seconds>: one stream to each device, and again until there are
# four or more.
start_load() {
	addresses=$(awk '{ print $2 }' "$work/devices")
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

# download <curl options>: one download over the home connection; add to the
# totals and leave its speed, or "failed", in $download_said. One that the time
# limit ends (28) is no failure if data came.
download() {
	result=$(curl -s -f --interface "$HOME_IF" -o /dev/null -w '%{size_download} %{speed_download}' "$@" "$url")
	case $? in
		0 | 28) ;;
		*) result="0 0" ;;
	esac
	download_said=$(echo "$result" | awk '{ if ($1 > 0) printf "%.1f Mbit/s\n", $2 * 8 / 1000000; else print "failed" }')
	downloads=$((downloads + 1))
	[ "$download_said" = failed ] || downloads_good=$((downloads_good + 1))
}

free_kb() { awk '/^MemAvailable:/ { print $2 }' "$MEMINFO"; }

temperature() {
	t=$(cat "$THERMAL" 2>/dev/null)
	echo "$((${t:-0} / 1000)) C"
}

add_failure() { failures="$failures${failures:+; }$1"; }

# answers <address>: the device answers a ping. A telephone that sleeps may
# need several.
answers() {
	tries=0
	until ping -c 1 -W 2 -I "$AP" "$1" > /dev/null 2>&1; do
		tries=$((tries + 1))
		[ "$tries" -lt 10 ] || return 1
	done
}

# ask_devices: ping each device, add the silent ones to the total and leave
# the number of those that answered in $answered.
ask_devices() {
	answered=0
	while read -r _ address; do
		if answers "$address"; then
			answered=$((answered + 1))
		else
			silent=$((silent + 1))
		fi
	done < "$work/devices"
}

# connected_since <MAC address> <seconds>: the device has a complete connection
# (AUTHORIZED: the key exchange is over) that is not older than that. "iw" would
# not do: it lists a device before the key exchange. And the "OK" of "wpa_cli
# deauthenticate" says nothing: it comes when the driver did nothing, too.
connected_since() {
	wpa_cli -i "$AP" sta "$1" | awk -v max="$2" '
		/^flags=.*\[AUTHORIZED\]/ { complete = 1 }
		/^connected_time=/ { sub(/^connected_time=/, ""); age = $0; known = 1 }
		END { exit !(complete && known && age + 0 <= max + 0) }'
}

# missing: how many devices have no connection made after $thrown. A second is
# added because both times are whole seconds.
missing() {
	n=0
	while read -r mac _; do
		connected_since "$mac" $(($(uptime_s) - thrown + 1)) || n=$((n + 1))
	done < "$work/devices"
	echo "$n"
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
awk 'NF < 2 { bad = 1 } END { exit bad }' "$work/devices" ||
	cannot "the board does not know the address of every device on $AP: open a web page on each first"
download -m 5
[ "$download_said" != failed ] || cannot "the file on the PC cannot be downloaded over $HOME_IF"

started=$(date +%s)
count=$(grep -c . "$work/devices")
sent_total=0
got_total=0
downloads=0
downloads_good=0
memory_before=""
failures=""
not_back=0
silent=0
say "start: $rounds rounds, devices on the access point: $count, $(free_kb) kB free, $(temperature)"

# --- Rounds -------------------------------------------------------------------

round=0
while [ "$round" -lt "$rounds" ]; do
	round=$((round + 1))

	ask_devices
	start_load "$HEAVY"
	router 40 0.1
	download -m 10
	first=$download_said
	download -m 10
	wait_load
	say "round $round heavy: loaded $answered of $count devices; $router_said; downloads $first, $download_said; $(temperature)"

	start_load 9
	sleep 3
	thrown=$(uptime_s)
	while read -r mac _; do
		wpa_cli -i "$AP" deauthenticate "$mac" > /dev/null
	done < "$work/devices"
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
		say "round $round disconnect: $away of $count devices without a new connection after $waited s"
	else
		say "round $round disconnect: $count of $count devices thrown off and back within $waited s"
	fi

	router "$LIGHT" 1
	download -m 8 --limit-rate 100k
	ask_devices
	say "round $round light: $router_said; slow download $download_said; $answered of $count devices answer"

	sleep "$REST"
	memory=$(free_kb)
	[ "$round" -ne 2 ] || memory_before=$memory
	say "round $round rest: $memory kB free, $(temperature)"
done

# --- Result -------------------------------------------------------------------

if [ $((got_total * 100)) -lt $((sent_total * 99)) ]; then
	add_failure "the router answered only $got_total of $sent_total pings"
fi
if [ $((downloads_good * 100)) -lt $((downloads * 80)) ]; then
	add_failure "only $downloads_good of $downloads downloads brought data"
fi
if [ "$silent" -gt 0 ]; then
	add_failure "$silent times a device did not answer a ping"
fi
if [ "$not_back" -gt 0 ]; then
	add_failure "$not_back times a device had no new connection $BACK s after the board threw it off"
fi
if [ -n "$memory_before" ] && [ $((memory_before - memory)) -gt 10240 ]; then
	add_failure "$((memory_before - memory)) kB less memory is free than after round 2"
fi
# From the journal: in the kernel's own buffer (dmesg) an early message may be
# overwritten by now.
if journalctl -k -b -q --no-pager -o cat --since "@$started" > "$work/kernel" 2>/dev/null; then
	bad=$(grep -c -E 'WARNING:|BUG:|Oops|USB disconnect' "$work/kernel")
	if [ "$bad" -gt 0 ]; then
		add_failure "$bad kernel messages with WARNING:, BUG:, Oops or USB disconnect (journalctl -k)"
	fi
else
	add_failure "the kernel's messages could not be read (journalctl)"
fi

say "end: router answered $got_total of $sent_total pings, $downloads_good of $downloads downloads brought data, $memory kB free"
if [ -n "$failures" ]; then
	say "FAIL: $failures"
	exit 1
fi
say "PASS"
