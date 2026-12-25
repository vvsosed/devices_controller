#!/bin/sh
# Host tests for clock-check, which writes one line into the boot log about the
# battery-backed clock module, and for its unit. No board and no Yocto build
# needed.
#
# The clock is a directory (DEVCTL_RTC) with the files name, since_epoch and
# hctosys, as the kernel shows it under /sys/class/rtc. since_epoch as a
# directory stands for a chip that has lost its time: the kernel then refuses
# the read, and reading a directory fails too, for root as well.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../files/clock-check"
UNIT="$HERE/../files/devctl-clock-check.service"
CONFIRM="$HERE/../../devctl-update/files"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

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

RTC="$WORK/rtc0"
WAIT="the time is not known until NTP answers"
LOST="<4>clock-check: the clock module has lost its time (cell empty or removed, or never set): $WAIT"
NONE="<4>clock-check: no clock module found: $WAIT"

rtc() {
	# rtc <name> <since_epoch> <hctosys>; since_epoch UNREADABLE: see above
	rm -rf "$RTC"
	mkdir "$RTC"
	echo "$1" > "$RTC/name"
	echo "$3" > "$RTC/hctosys"
	if [ "$2" = UNREADABLE ]; then
		mkdir "$RTC/since_epoch"
	else
		echo "$2" > "$RTC/since_epoch"
	fi
}

expect() {
	# expect <description> <line>: the output, standard error included, is
	# this one line, and the status is 0.
	out=$(DEVCTL_RTC="$RTC" sh "$SCRIPT" 2>&1) && rc=0 || rc=$?
	check "$1" "$2" "$out"
	check "$1: status" 0 "$rc"
}

# --- The module set the time -------------------------------------------------
rtc "rtc-ds1307 0-0068" 1798192800 1
expect "module set the time" "<6>clock-check: the clock module set the system time: 2026-12-25T10:00:00Z"
rtc "rtc-ds1307 1-0068" 1798192800 1
expect "another bus number" "<6>clock-check: the clock module set the system time: 2026-12-25T10:00:00Z"

# --- No module ---------------------------------------------------------------
rm -rf "$RTC"
expect "no rtc0" "$NONE"
rtc "sun6i-rtc 1f00000.rtc" 1798192800 1
expect "rtc0 is the H5's own clock" "$NONE"

# --- The module has lost its time --------------------------------------------
rtc "rtc-ds1307 0-0068" UNREADABLE 0
expect "clock stopped" "$LOST"
rtc "rtc-ds1307 0-0068" "" 0
expect "empty reading" "$LOST"
rtc "rtc-ds1307 0-0068" "12x" 1
expect "not a number" "$LOST"
rtc "rtc-ds1307 0-0068" 946685000 1
expect "running but never set" "<4>clock-check: the clock module gives 2000-01-01T00:03:20Z, before this firmware existed: it has lost its time (cell empty or removed, or never set); $WAIT"

# --- The limit: 2026-12-25 00:00 UTC -----------------------------------------
rtc "rtc-ds1307 0-0068" 1798156799 1
expect "one second before the limit" "<4>clock-check: the clock module gives 2026-12-24T23:59:59Z, before this firmware existed: it has lost its time (cell empty or removed, or never set); $WAIT"
rtc "rtc-ds1307 0-0068" 1798156800 1
expect "at the limit" "<6>clock-check: the clock module set the system time: 2026-12-25T00:00:00Z"

# --- A good date that the kernel did not use ---------------------------------
rtc "rtc-ds1307 0-0068" 1798192800 0
expect "good date, not used" "<4>clock-check: the clock module gives 2026-12-25T10:00:00Z, but the kernel did not set the system time from it: $WAIT"

# --- The unit ----------------------------------------------------------------
unit_line() {
	# unit_line <line>: how many times the unit has exactly this line
	grep -cx "$1" "$UNIT" || true
}
for line in "DefaultDependencies=no" "Before=systemd-timesyncd.service" "Type=oneshot" \
	"TimeoutStartSec=30" "ExecStart=/usr/libexec/devctl/clock-check" "WantedBy=multi-user.target"; do
	check "unit: $line" 1 "$(unit_line "$line")"
done
check "the confirmation of an update does not look at the clock" "" \
	"$(grep -liE 'clock-check|rtc0' "$CONFIRM/confirm-boot" "$CONFIRM/devctl-confirm-boot.service" || true)"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
