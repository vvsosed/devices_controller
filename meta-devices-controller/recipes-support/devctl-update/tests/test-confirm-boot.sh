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
chmod +x "$WORK/bin/fw_printenv" "$WORK/bin/fw_setenv" "$WORK/bin/devctl-slot"

# --- Helpers --------------------------------------------------------------------

env_set() { printf '%s\n' "$2" > "$STUB_ENV/$1"; }
env_unset() { rm -f "$STUB_ENV/$1"; }
env_get() { cat "$STUB_ENV/$1" 2>/dev/null || echo "(unset)"; }

# fresh_env: slot B running on trial, devctl_slot=B, bootcount 2, data
# mounted: the good trial.
fresh_env() {
	rm -rf "$WORK/state"
	mkdir -p "$WORK/state/env"
	export STUB_ENV="$WORK/state/env"
	export STUB_LOG="$WORK/state/calls"
	export STUB_STDIN="$WORK/state/setenv-stdin"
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

# not_written <description>: exit 0, fw_setenv never called, the trial
# variables as they were, and one line saying why.
not_written() {
	check "$1: exit 0" 0 "$RC"
	check "$1: fw_setenv not called" 0 "$(setenv_calls)"
	check "$1: one line of output" 1 "$(printf '%s\n' "$OUT" | grep -c 'confirm-boot:' || true)"
	check_lacks "$1: does not say confirmed" "$OUT" "confirmed:"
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
done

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

fresh_env
DEVCTL_DATA_MOUNT="$WORK/not-mounted"
run_confirm
not_written "degraded boot (data not a mount point)"
check_contains "degraded boot: says the trial stays open" "$OUT" "left open"
check "degraded boot: upgrade_available still 1" 1 "$(env_get upgrade_available)"
# It knows only that the directory is not a mount point, and U-Boot returns
# only if no later start confirms the slot.
check "degraded boot: says what it found and what U-Boot does" \
	"confirm-boot: $WORK/not-mounted is not a mount point: trial of slot B left open; U-Boot starts the other slot once bootcount passes bootlimit, unless a later start confirms this one" \
	"$OUT"

fresh_env
DEVCTL_DATA_MOUNT="$WORK/does-not-exist"
run_confirm
not_written "data mount point missing"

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

fresh_env
STUB_SETENV_RC=243
export STUB_SETENV_RC
run_confirm
check "write fails with 243: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"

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

# fw_setenv exits 0, but upgrade_available reads back as 1.
fresh_env
STUB_SETENV_NOAPPLY=1
export STUB_SETENV_NOAPPLY
run_confirm
check "write not visible afterwards: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check_lacks "write not visible afterwards: does not say confirmed" "$OUT" "confirmed:"
check_contains "write not visible afterwards: says NOT confirmed" "$OUT" "NOT confirmed"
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
