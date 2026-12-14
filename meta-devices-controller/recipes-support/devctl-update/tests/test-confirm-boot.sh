#!/bin/sh
# Host tests for confirm-boot, which closes a good trial of a new slot, and for
# its unit. No board and no Yocto build needed.
#
# Stubs on PATH, each logging its call to $STUB_LOG:
#   fw_printenv  answers from a stub U-Boot environment, a directory with one
#                file per variable ($STUB_ENV). As libubootenv 0.3.7's tool
#                does, a name that is not set prints an empty value and is not
#                an error. Marker files model failures: .unreadable (every read
#                fails, exit 243) and .fail-<name> (reading <name> fails, exit
#                1); .fail-after-write-<name> makes reading <name> fail once
#                fw_setenv has run.
#   fw_setenv    logs its arguments and its standard input. With STUB_SETENV_RC
#                set it exits with that status and changes nothing (the write
#                failed), or, with STUB_SETENV_APPLY=1 as well, applies the
#                change and then exits with that status (the new copy was
#                written, marking the old one obsolete failed); with
#                STUB_SETENV_NOAPPLY=1 it exits 0 and changes nothing;
#                otherwise it applies the name=value lines of its input the
#                way libubootenv's script mode does (of STUB_SETENV_INPUT
#                instead, when set: a write that stored something else).
#   systemctl    (also DEVCTL_SYSTEMCTL, so that a test can never restart the
#                host) logs its arguments, keeps a copy of the console and of
#                the script's output as they were at the call, and exits with
#                STUB_SYSTEMCTL_RC (default 0), saying why when it is not 0.
# The console is a file (DEVCTL_CONSOLE); a path in a directory that does not
# exist stands for a console that cannot be written.
# devctl-slot is a stub (DEVCTL_SLOT_BIN), answering "running" from
# STUB_SLOT_RUNNING. The data mount point (DEVCTL_DATA_MOUNT) is /proc, always
# a mount point on Linux, when the data partition is mounted, and an empty
# directory when it is not; the script asks the real "mountpoint" tool. (Not
# "/": qemu-user's -L prefix, used to run the script under the target BusyBox,
# makes "/" and "/.." differ, and BusyBox mountpoint compares the two.)
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../files/confirm-boot"
UNIT="$HERE/../files/devctl-confirm-boot.service"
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

check_contains() {
	# check_contains <description> <haystack> <needle>
	case "$2" in
	*"$3"*)
		pass=$((pass + 1))
		echo "ok - $1"
		;;
	*)
		fail=$((fail + 1))
		echo "NOT OK - $1: expected [$3] in [$2]"
		;;
	esac
}

check_lacks() {
	# check_lacks <description> <haystack> <needle>
	case "$2" in
	*"$3"*)
		fail=$((fail + 1))
		echo "NOT OK - $1: [$3] found in [$2]"
		;;
	*)
		pass=$((pass + 1))
		echo "ok - $1"
		;;
	esac
}

# --- Stubs ----------------------------------------------------------------------

mkdir -p "$WORK/bin" "$WORK/not-mounted"

cat > "$WORK/bin/fw_printenv" <<'STUB'
#!/bin/sh
echo "fw_printenv $*" >> "$STUB_LOG"
if [ -e "$STUB_ENV/.unreadable" ]; then
	echo "Cannot read environment, using default" >&2
	echo "Cannot read default environment from file" >&2
	exit 243
fi
noheader=0
if [ "${1:-}" = -n ]; then
	noheader=1
	shift
fi
for name in "$@"; do
	if [ -e "$STUB_ENV/.fail-$name" ] ||
		{ [ -e "$STUB_ENV/.fail-after-write-$name" ] && [ -e "$STUB_ENV/.written" ]; }; then
		echo "Cannot read environment" >&2
		exit 1
	fi
	value=
	[ -f "$STUB_ENV/$name" ] && value=$(cat "$STUB_ENV/$name")
	if [ "$noheader" = 1 ]; then
		printf '%s\n' "$value"
	else
		printf '%s=%s\n' "$name" "$value"
	fi
done
exit 0
STUB

cat > "$WORK/bin/fw_setenv" <<'STUB'
#!/bin/sh
echo "fw_setenv $*" >> "$STUB_LOG"
touch "$STUB_ENV/.written"
input=
if [ "${1:-}" = -s ] && [ "${2:-}" = - ]; then
	input=$(cat; echo x)
	input=${input%x}
	printf '%s' "$input" > "$STUB_STDIN"
fi
if [ -n "${STUB_SETENV_RC:-}" ] && [ "${STUB_SETENV_APPLY:-0}" != 1 ]; then
	echo "Error storing the env" >&2
	exit "$STUB_SETENV_RC"
fi
[ "${STUB_SETENV_NOAPPLY:-0}" = 1 ] && exit 0
[ -n "${STUB_SETENV_INPUT:-}" ] && input=$STUB_SETENV_INPUT
printf '%s\n' "$input" | while IFS= read -r line; do
	case $line in
	'#'*|'') continue ;;
	*=*) ;;
	*) continue ;;
	esac
	name=${line%%=*}
	value=${line#*=}
	if [ -n "$value" ]; then
		printf '%s\n' "$value" > "$STUB_ENV/$name"
	else
		rm -f "$STUB_ENV/$name"
	fi
done
if [ -n "${STUB_SETENV_RC:-}" ]; then
	echo "Error storing the env" >&2
	exit "$STUB_SETENV_RC"
fi
exit 0
STUB

cat > "$WORK/bin/devctl-slot" <<'STUB'
#!/bin/sh
echo "devctl-slot $*" >> "$STUB_LOG"
case "${1:-}" in
running)
	[ -n "${STUB_SLOT_RUNNING:-}" ] || { echo "devctl-slot: ${STUB_SLOT_ERROR:-no devctl.slot= on the kernel command line}" >&2; exit 1; }
	echo "$STUB_SLOT_RUNNING"
	;;
*)
	echo "devctl-slot: usage" >&2
	exit 1
	;;
esac
STUB
cat > "$WORK/bin/systemctl" <<'STUB'
#!/bin/sh
echo "systemctl $*" >> "$STUB_LOG"
cat "$DEVCTL_CONSOLE" > "$STUB_STATE/console-at-restart" 2>/dev/null || true
cat "$STUB_STATE/out" > "$STUB_STATE/out-at-restart" 2>/dev/null || true
if [ "${STUB_SYSTEMCTL_RC:-0}" != 0 ]; then
	echo "Failed to reboot system via logind: Access denied" >&2
	exit "$STUB_SYSTEMCTL_RC"
fi
exit 0
STUB
chmod +x "$WORK/bin/fw_printenv" "$WORK/bin/fw_setenv" "$WORK/bin/devctl-slot" "$WORK/bin/systemctl"

# --- Helpers --------------------------------------------------------------------

env_set() { printf '%s\n' "$2" > "$STUB_ENV/$1"; }
env_unset() { rm -f "$STUB_ENV/$1"; }
env_get() { cat "$STUB_ENV/$1" 2>/dev/null || echo "(unset)"; }

# fresh_env: slot B running on trial, devctl_slot=B, bootcount 2, data
# mounted: the good trial.
fresh_env() {
	rm -rf "$WORK/state"
	mkdir -p "$WORK/state/env"
	export STUB_STATE="$WORK/state"
	export STUB_ENV="$WORK/state/env"
	export STUB_LOG="$WORK/state/calls"
	export STUB_STDIN="$WORK/state/setenv-stdin"
	export DEVCTL_SYSTEMCTL="$WORK/bin/systemctl"
	export DEVCTL_CONSOLE="$WORK/state/console"
	unset STUB_SYSTEMCTL_RC
	: > "$STUB_LOG"
	env_set bootcmd "run devctl_boot"
	env_set devctl_slot B
	env_set upgrade_available 1
	env_set bootcount 2
	env_set bootlimit 3
	export DEVCTL_SLOT_BIN="$WORK/bin/devctl-slot"
	export DEVCTL_DATA_MOUNT=/proc
	export STUB_SLOT_RUNNING=B
	unset STUB_SETENV_RC STUB_SETENV_NOAPPLY STUB_SLOT_ERROR
	PATH="$WORK/bin:$ORIG_PATH"
	export PATH
}

run_confirm() {
	RC=0
	"$SCRIPT" > "$WORK/state/out" 2>&1 || RC=$?
	OUT=$(cat "$WORK/state/out")
}

setenv_calls() { grep -c '^fw_setenv' "$STUB_LOG" || true; }
restart_calls() { grep -c '^systemctl' "$STUB_LOG" || true; }
console_text() { cat "$DEVCTL_CONSOLE" 2>/dev/null || true; }

# no_restart <description>: no restart requested, nothing on the console. The
# restart belongs only to a degraded boot of the slot on trial: in any other
# branch it could repeat without end (nothing there ends a trial).
no_restart() {
	check "$1: no restart" 0 "$(restart_calls)"
	check "$1: nothing on the console" "" "$(console_text)"
}

# not_written <description>: exit 0, fw_setenv never called, the trial
# variables as they were, one line saying why, and no restart.
not_written() {
	check "$1: exit 0" 0 "$RC"
	check "$1: fw_setenv not called" 0 "$(setenv_calls)"
	check "$1: one line of output" 1 "$(printf '%s\n' "$OUT" | grep -c 'confirm-boot:' || true)"
	check_lacks "$1: does not say confirmed" "$OUT" "confirmed:"
	no_restart "$1"
}

# --- The good trial ---------------------------------------------------------------

fresh_env
run_confirm
check "good trial: exit 0" 0 "$RC"
check "good trial: fw_setenv called once" 1 "$(setenv_calls)"
check "good trial: in script mode, reading standard input" "fw_setenv -s -" "$(grep '^fw_setenv' "$STUB_LOG")"
check "good trial: input sets upgrade_available 0 and bootcount 0, nothing else" \
	"$(printf 'upgrade_available=0\nbootcount=0\n' | od -c)" "$(od -c < "$STUB_STDIN")"
check "good trial: upgrade_available is 0 afterwards" 0 "$(env_get upgrade_available)"
check "good trial: bootcount is 0 afterwards" 0 "$(env_get bootcount)"
check "good trial: devctl_slot unchanged" B "$(env_get devctl_slot)"
check "good trial: says so" "confirm-boot: slot B confirmed: upgrade_available=0, bootcount=0" "$OUT"
no_restart "good trial (confirmed)"

fresh_env
STUB_SLOT_RUNNING=A
env_set devctl_slot A
run_confirm
check "good trial of slot A: fw_setenv called once" 1 "$(setenv_calls)"
check "good trial of slot A: says so" "confirm-boot: slot A confirmed: upgrade_available=0, bootcount=0" "$OUT"

# U-Boot boots slot A for any devctl_slot other than "B", an unset one
# included (devctl_try_part_of_slot), so an unset devctl_slot with A running
# is a trial of A.
fresh_env
STUB_SLOT_RUNNING=A
env_unset devctl_slot
run_confirm
check "devctl_slot unset, A running: confirmed" 1 "$(setenv_calls)"
check "devctl_slot unset, A running: exit 0" 0 "$RC"

fresh_env
env_unset devctl_slot
run_confirm
not_written "devctl_slot unset, B running"

# --- Nothing to confirm -----------------------------------------------------------

fresh_env
env_set upgrade_available 0
env_set bootcount 0
run_confirm
not_written "no trial (upgrade_available=0)"
check_contains "no trial: says there is nothing to do" "$OUT" "nothing to do"

fresh_env
env_unset upgrade_available
run_confirm
not_written "upgrade_available unset"

# Any other value was not written by devctl-update. U-Boot reads
# upgrade_available as a number (env_get_ulong, drivers/bootcount/bootcount_env.c)
# and counts every start while it is not 0, then runs altbootcmd once bootcount
# passes bootlimit; its devctl_fallback tests for "1" only. The script writes
# nothing, says what U-Boot does with such a value, and fails the unit: the
# board must not count towards a return to the other slot in silence.
for value in 2 01 yes; do
	fresh_env
	env_set upgrade_available "$value"
	run_confirm
	check "upgrade_available=$value: exit 1 (the unit fails)" 1 "$RC"
	check "upgrade_available=$value: fw_setenv not called" 0 "$(setenv_calls)"
	check "upgrade_available=$value: one line of output" 1 "$(printf '%s\n' "$OUT" | grep -c 'confirm-boot:' || true)"
	check_lacks "upgrade_available=$value: does not say there is no trial" "$OUT" "no update on trial"
	check_lacks "upgrade_available=$value: does not say confirmed" "$OUT" "confirmed:"
	check_contains "upgrade_available=$value: names the value" "$OUT" "upgrade_available is '$value', neither 0 nor 1"
	check_contains "upgrade_available=$value: says U-Boot counts while it reads as a number other than 0" "$OUT" \
		"while upgrade_available reads as a number other than 0, U-Boot counts every start in bootcount"
	check_contains "upgrade_available=$value: says what U-Boot then starts, with the values" "$OUT" \
		"starts the slot devctl_slot does not name (bootcount=2, bootlimit=3, devctl_slot=B)"
	check "upgrade_available=$value: left as it was" "$value" "$(env_get upgrade_available)"
	no_restart "upgrade_available=$value"
done
# Neither when /data is not mounted as well: the script does not know what
# such a value means, so it does not know that a restart ends anywhere.
fresh_env
env_set upgrade_available 2
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
run_confirm
check "upgrade_available=2, data not mounted: exit 1" 1 "$RC"
no_restart "upgrade_available=2, data not mounted"

# The values in that line come from the environment as it is.
fresh_env
env_set upgrade_available 7
env_unset bootcount
env_unset devctl_slot
touch "$STUB_ENV/.fail-bootlimit"
run_confirm
check_contains "upgrade_available=7, bootcount unset, bootlimit unreadable: says so" "$OUT" \
	"(bootcount=unset, bootlimit=(unreadable), devctl_slot=unset)"
check "upgrade_available=7: exit 1" 1 "$RC"

# --- A trial that stays open ------------------------------------------------------

fresh_env
STUB_SLOT_RUNNING=A
run_confirm
not_written "wrong slot (A running, devctl_slot=B)"
check_contains "wrong slot: says the trial stays open" "$OUT" "left open"
check "wrong slot: upgrade_available still 1" 1 "$(env_get upgrade_available)"

# --- A degraded trial: the board restarts by itself ---------------------------
# The slot on trial is running and /data is not a mount point. SSH is off in a
# degraded boot, so nobody may be there to restart the board: the script
# restarts it, once, after saying why in the journal and on the console. It
# writes nothing: U-Boot counts the start and, once bootcount passes
# bootlimit, returns to the other slot (altbootcmd), which ends the trial.

# degraded_restarts <description> <message>: exit 0, nothing written, the
# message once in the output and on the console (both there before the
# restart was asked for), and exactly one "systemctl --no-block reboot".
degraded_restarts() {
	check "$1: exit 0" 0 "$RC"
	check "$1: fw_setenv not called" 0 "$(setenv_calls)"
	check "$1: upgrade_available still 1" 1 "$(env_get upgrade_available)"
	check "$1: bootcount as it was" 2 "$(env_get bootcount)"
	check "$1: says what happens and why" "$2" "$OUT"
	check "$1: the same line on the console" "$2" "$(console_text)"
	check "$1: restart requested once, without waiting for it" \
		"systemctl --no-block reboot" "$(grep '^systemctl' "$STUB_LOG")"
	check "$1: the console line was written before the restart" "$2" \
		"$(cat "$WORK/state/console-at-restart" 2>/dev/null || true)"
	check "$1: the output line was written before the restart" "$2" \
		"$(cat "$WORK/state/out-at-restart" 2>/dev/null || true)"
	check_lacks "$1: does not say confirmed" "$OUT" "confirmed:"
}

fresh_env
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
run_confirm
# It knows only that the directory is not a mount point; it gives the values
# U-Boot decides with, and a later start may still confirm the slot.
degraded_restarts "degraded boot (data not a mount point)" \
	"confirm-boot: $WORK/not-mounted is not a mount point: trial of slot B left open; restarting the board: U-Boot counts every start while a slot is on trial and starts slot A once bootcount passes bootlimit (bootcount=2, bootlimit=3), unless a start before that confirms slot B"

fresh_env
STUB_SLOT_RUNNING=A
env_set devctl_slot A
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
run_confirm
degraded_restarts "degraded trial of slot A" \
	"confirm-boot: $WORK/not-mounted is not a mount point: trial of slot A left open; restarting the board: U-Boot counts every start while a slot is on trial and starts slot B once bootcount passes bootlimit (bootcount=2, bootlimit=3), unless a start before that confirms slot A"

fresh_env
DEVCTL_DATA_MOUNT="$WORK/does-not-exist"
run_confirm
degraded_restarts "data mount point missing" \
	"confirm-boot: $WORK/does-not-exist is not a mount point: trial of slot B left open; restarting the board: U-Boot counts every start while a slot is on trial and starts slot A once bootcount passes bootlimit (bootcount=2, bootlimit=3), unless a start before that confirms slot B"

# A console that cannot be written does not stop the restart.
fresh_env
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
DEVCTL_CONSOLE="$WORK/state/no-such-dir/console"
run_confirm
check "console cannot be written: exit 0" 0 "$RC"
check "console cannot be written: restart requested once" \
	"systemctl --no-block reboot" "$(grep '^systemctl' "$STUB_LOG")"
check_contains "console cannot be written: the line is in the output" "$OUT" "restarting the board"
check "console cannot be written: fw_setenv not called" 0 "$(setenv_calls)"

# A restart that cannot be requested is reported, and the unit fails.
fresh_env
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
STUB_SYSTEMCTL_RC=1
export STUB_SYSTEMCTL_RC
run_confirm
check "restart fails: exit 1" 1 "$RC"
check "restart fails: asked once" 1 "$(restart_calls)"
check "restart fails: fw_setenv not called" 0 "$(setenv_calls)"
check "restart fails: says so" \
	"confirm-boot: the restart could not be requested (systemctl --no-block reboot failed with exit status 1: Failed to reboot system via logind: Access denied): slot B keeps running with $WORK/not-mounted not mounted, its trial still open" \
	"$(printf '%s\n' "$OUT" | grep '^confirm-boot:' | tail -n 1)"
check_contains "restart fails: the console is told as well" "$(console_text)" \
	"confirm-boot: the restart could not be requested"
unset STUB_SYSTEMCTL_RC

# U-Boot compares bootcount with bootlimit only when bootlimit is a number
# above 0 (bootcount_error: "if (bootlimit && bootcount > bootlimit)"). With
# any other value it never returns to the other slot, and every restart would
# start the slot on trial again: no restart then; the reason goes to the
# journal and the console, and the unit fails.
for limit in 0 00 unset abc 3x '(unreadable)'; do
	fresh_env
	DEVCTL_DATA_MOUNT="$WORK/not-mounted"
	case $limit in
	unset) env_unset bootlimit ;;
	'(unreadable)') touch "$STUB_ENV/.fail-bootlimit" ;;
	*) env_set bootlimit "$limit" ;;
	esac
	run_confirm
	check "degraded, bootlimit $limit: exit 1" 1 "$RC"
	check "degraded, bootlimit $limit: fw_setenv not called" 0 "$(setenv_calls)"
	check "degraded, bootlimit $limit: no restart" 0 "$(restart_calls)"
	line="confirm-boot: $WORK/not-mounted is not a mount point: trial of slot B left open; not restarting the board: U-Boot returns to the other slot only once bootcount passes bootlimit, and bootlimit is not a decimal number above 0 (bootlimit=$limit)"
	check "degraded, bootlimit $limit: says why" "$line" "$OUT"
	check "degraded, bootlimit $limit: on the console as well" "$line" "$(console_text)"
done

# --- Degraded boots that are not a trial of the running slot: no restart ------
# In each of these nothing ends a trial, or there is none: a restart could
# repeat without end.
for case in no-trial unset-trial wrong-slot unset-slot-B-running slot-unknown slot-other-answer env-unreadable slot-unreadable; do
	fresh_env
	DEVCTL_DATA_MOUNT="$WORK/not-mounted"
	case $case in
	no-trial) env_set upgrade_available 0 ;;
	unset-trial) env_unset upgrade_available ;;
	wrong-slot) STUB_SLOT_RUNNING=A ;;
	unset-slot-B-running) env_unset devctl_slot ;;
	slot-unknown) unset STUB_SLOT_RUNNING ;;
	slot-other-answer) STUB_SLOT_RUNNING=C ;;
	env-unreadable) touch "$STUB_ENV/.unreadable" ;;
	slot-unreadable) touch "$STUB_ENV/.fail-devctl_slot" ;;
	esac
	run_confirm
	not_written "data not mounted, $case"
done

fresh_env
unset STUB_SLOT_RUNNING
run_confirm
not_written "running slot unknown"
check_contains "running slot unknown: passes devctl-slot's own message on" "$OUT" \
	"(devctl-slot running failed with exit status 1: devctl-slot: no devctl.slot= on the kernel command line)"

# The reason is devctl-slot's, not a guess.
fresh_env
unset STUB_SLOT_RUNNING
STUB_SLOT_ERROR="cannot read /proc/cmdline"
export STUB_SLOT_ERROR
run_confirm
not_written "running slot unknown, /proc/cmdline unreadable"
check_contains "running slot unknown, other reason: passes that reason on" "$OUT" "cannot read /proc/cmdline"
check_lacks "running slot unknown, other reason: names no other cause" "$OUT" "devctl.slot="

# --- Environment that cannot be read ------------------------------------------------

fresh_env
touch "$STUB_ENV/.unreadable"
run_confirm
not_written "environment unreadable"
check_contains "environment unreadable: gives fw_printenv's exit status" "$OUT" \
	"fw_printenv -n upgrade_available failed with exit status 243"

fresh_env
touch "$STUB_ENV/.fail-devctl_slot"
run_confirm
not_written "devctl_slot cannot be read"
check_contains "devctl_slot cannot be read: gives fw_printenv's exit status" "$OUT" \
	"fw_printenv -n devctl_slot failed with exit status 1"

# --- A write that fails is reported, never claimed --------------------------------

fresh_env
STUB_SETENV_RC=1
export STUB_SETENV_RC
run_confirm
check "write fails: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "write fails: fw_setenv called once" 1 "$(setenv_calls)"
check_lacks "write fails: does not say confirmed" "$OUT" "confirmed:"
check_contains "write fails: says NOT confirmed" "$OUT" "NOT confirmed"
no_restart "write fails"

fresh_env
STUB_SETENV_RC=243
export STUB_SETENV_RC
run_confirm
check "write fails with 243: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
no_restart "write fails with 243"

# fw_setenv reports a failure although the new values read back: the script
# believes the failure, and says what reads back.
fresh_env
STUB_SETENV_RC=1
STUB_SETENV_APPLY=1
export STUB_SETENV_RC STUB_SETENV_APPLY
run_confirm
unset STUB_SETENV_APPLY
check "write fails after storing: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check_lacks "write fails after storing: does not say confirmed" "$OUT" "confirmed:"
check_contains "write fails after storing: says fw_setenv failed" "$OUT" "fw_setenv failed (exit 1)"
check_contains "write fails after storing: says what reads back" "$OUT" "reads back as '0'"
no_restart "write fails after storing"

# fw_setenv exits 0, but upgrade_available reads back as 1.
fresh_env
STUB_SETENV_NOAPPLY=1
export STUB_SETENV_NOAPPLY
run_confirm
check "write not visible afterwards: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check_lacks "write not visible afterwards: does not say confirmed" "$OUT" "confirmed:"
check_contains "write not visible afterwards: says NOT confirmed" "$OUT" "NOT confirmed"
no_restart "write not visible afterwards"
unset STUB_SETENV_NOAPPLY

# fw_setenv exits 0, but upgrade_available cannot be read back: whether the
# trial is closed is not known, so it says neither "confirmed" nor "NOT
# confirmed".
fresh_env
touch "$STUB_ENV/.fail-after-write-upgrade_available"
run_confirm
check "read-back fails after the write: exit 1" 1 "$RC"
check "read-back fails after the write: fw_setenv called once" 1 "$(setenv_calls)"
check "read-back fails after the write: says so" \
	"confirm-boot: fw_setenv succeeded but upgrade_available cannot be read back: the confirmation of slot B is uncertain" \
	"$OUT"
no_restart "read-back fails after the write"

# The same when fw_setenv failed as well.
fresh_env
touch "$STUB_ENV/.fail-after-write-upgrade_available"
STUB_SETENV_RC=1
export STUB_SETENV_RC
run_confirm
check "write and read-back fail: exit 1" 1 "$RC"
check "write and read-back fail: says so (after fw_setenv's own message)" \
	"confirm-boot: fw_setenv failed (exit 1) and upgrade_available cannot be read back: the confirmation of slot B is uncertain" \
	"$(printf '%s\n' "$OUT" | grep '^confirm-boot:')"
no_restart "write and read-back fail"
unset STUB_SETENV_RC

# fw_setenv exits 0 and upgrade_available reads back as 1: still on trial.
fresh_env
STUB_SETENV_NOAPPLY=1
export STUB_SETENV_NOAPPLY
run_confirm
unset STUB_SETENV_NOAPPLY
check "write not visible, reads back 1: says so" \
	"confirm-boot: fw_setenv succeeded but upgrade_available reads back as '1': slot B NOT confirmed, still on trial" \
	"$OUT"
no_restart "write not visible, reads back 1"

# fw_setenv exits 0 and upgrade_available reads back as something else than 0
# or 1: the script does not know what U-Boot will make of it.
fresh_env
STUB_SETENV_INPUT='upgrade_available=5'
export STUB_SETENV_INPUT
run_confirm
unset STUB_SETENV_INPUT
check "write stores another value: exit 1" 1 "$RC"
check "write stores another value: says what reads back" \
	"confirm-boot: fw_setenv succeeded but upgrade_available reads back as '5' instead of 0: the confirmation of slot B is uncertain" \
	"$OUT"
no_restart "write stores another value"

# --- The unit -------------------------------------------------------------------

unit_line() { grep -c "^$1\$" "$UNIT" || true; }
check "unit: runs the script" 1 "$(unit_line 'ExecStart=/usr/libexec/devctl/confirm-boot')"
check "unit: Type=oneshot" 1 "$(unit_line 'Type=oneshot')"
check "unit: After=multi-user.target" 1 "$(unit_line 'After=multi-user.target')"
check "unit: WantedBy=multi-user.target" 1 "$(unit_line 'WantedBy=multi-user.target')"
check "unit: no Before= (it runs after the system is up)" 0 "$(grep -c '^Before=' "$UNIT" || true)"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
