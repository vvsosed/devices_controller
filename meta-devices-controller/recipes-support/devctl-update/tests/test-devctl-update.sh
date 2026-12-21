#!/bin/sh
# Host tests for devctl-update, the update command. No board and no Yocto
# build needed.
#
# Stubs on PATH, each logging its call to $STUB_LOG:
#   fw_printenv  answers from a stub U-Boot environment, a directory with one
#                file per variable ($STUB_ENV). As libubootenv 0.3.7's tool
#                does (src/fw_printenv.c), a name that is not set prints an
#                empty value and is not an error. Two marker files model
#                failures: .unreadable (no environment in flash and no default
#                file: every read fails) and .fail-<name> (reading <name>
#                fails).
#   swupdate     logs its arguments, what $DEVCTL_RUN_DIR/target names while
#                it runs, the mode of the run directory, whether the lock is
#                held, the TMPDIR it was given with that folder's mode, owner
#                and what it holds when swupdate starts, and the
#                RUNTIME_DIRECTORY it was given ("unset" when it is not set);
#                sources $STUB_HOOKS/swupdate if present; exits with
#                $STUB_SWU_RC (default 0) and, when that is 0, writes the
#                three bootenv variables of the selection it was given into
#                the stub environment, as SWUpdate does (not when
#                STUB_SWU_NO_ENV=1). Its process name (/proc/<pid>/comm) is
#                "swupdate", as the real one's.
# devctl-slot is a stub as well (DEVCTL_SLOT_BIN), answering from STUB_SLOT_*;
# when it fails it prints STUB_SLOT_ERROR, if set, instead of its own message.
#
# Processes: the script looks for running swupdate processes in /proc (the
# real one unless a test sets DEVCTL_PROC). A test that starts a process named
# swupdate waits for it to end before the next test.
#
# Fake partitions. SWUpdate writes whatever the link names, so the tests give
# the script nothing it could harm: the partitions are the character devices
# /dev/null (rootfs_b while A runs), /dev/zero (the running root) and
# /dev/urandom (data). The test seam DEVCTL_TEST_ACCEPT_CHARDEV=1 lets a
# character device stand where the script requires a block device; every other
# check (device numbers, the mount table) runs on them unchanged. The script
# only looks at them (stat); nothing opens them.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../files/devctl-update"
SWDESC="$HERE/../../../recipes-core/images/devices-controller-update/sw-description"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ORIG_PATH=$PATH
REAL_STAT=$(command -v stat)
REAL_RM=$(command -v rm)
REAL_RMDIR=$(command -v rmdir)
REAL_MKDIR=$(command -v mkdir)
SIGNALS="HUP INT TERM QUIT PIPE ALRM"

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

# majmin <device>: "major:minor" in decimal, as /proc/self/mountinfo writes it.
majmin() {
	set -- $("$REAL_STAT" -L -c '%t %T' "$1")
	echo "$((0x$1)):$((0x$2))"
}
NULL_MM=$(majmin /dev/null)
ZERO_MM=$(majmin /dev/zero)
URANDOM_MM=$(majmin /dev/urandom)

# --- Stubs ----------------------------------------------------------------------

mkdir -p "$WORK/bin"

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
	if [ -e "$STUB_ENV/.fail-$name" ]; then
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

cat > "$WORK/bin/swupdate" <<'STUB'
#!/bin/sh
echo "swupdate $*" >> "$STUB_LOG"
{
	echo "args=$*"
	echo "link=$(readlink "$DEVCTL_RUN_DIR/target" 2>/dev/null || echo none)"
	echo "dirmode=$(stat -c %a "$DEVCTL_RUN_DIR" 2>/dev/null || echo none)"
	if flock -n "$DEVCTL_RUN_DIR.lock" true; then echo "lock=free"; else echo "lock=held"; fi
	echo "tmpdir=${TMPDIR:-unset}"
	echo "tmpmode=$(stat -c %a "${TMPDIR:-/nonexistent}" 2>/dev/null || echo none)"
	echo "tmpowner=$(stat -c %u "${TMPDIR:-/nonexistent}" 2>/dev/null || echo none)"
	if [ -d "${TMPDIR:-/nonexistent}" ]; then
		echo "tmpcontent=$(ls -A "$TMPDIR" | tr '\n' ' ')"
	else
		echo "tmpcontent=none"
	fi
	echo "runtimedir=${RUNTIME_DIRECTORY-unset}"
} >> "$STUB_SWU_LOG"
if [ -f "$STUB_HOOKS/swupdate" ]; then
	. "$STUB_HOOKS/swupdate"
fi
rc=${STUB_SWU_RC:-0}
selection=
while [ $# -gt 0 ]; do
	[ "$1" = -e ] && selection=${2:-}
	shift
done
if [ "$rc" = 0 ] && [ "${STUB_SWU_NO_ENV:-0}" != 1 ]; then
	case $selection in
	stable,slot-a) slot=A ;;
	stable,slot-b) slot=B ;;
	*) slot= ;;
	esac
	if [ -n "$slot" ]; then
		echo "$slot" > "$STUB_ENV/devctl_slot"
		echo 1 > "$STUB_ENV/upgrade_available"
		echo 0 > "$STUB_ENV/bootcount"
	fi
fi
exit "$rc"
STUB

cat > "$WORK/bin/devctl-slot" <<'STUB'
#!/bin/sh
echo "devctl-slot $*" >> "$STUB_LOG"
if [ -f "$STUB_HOOKS/devctl-slot" ]; then
	. "$STUB_HOOKS/devctl-slot"
fi
case "${1:-}" in
running)
	[ -n "${STUB_SLOT_RUNNING:-}" ] || { echo "devctl-slot: ${STUB_SLOT_ERROR:-no devctl.slot= on the kernel command line}" >&2; exit 1; }
	echo "$STUB_SLOT_RUNNING"
	;;
rootdev)
	[ -n "${STUB_SLOT_ROOTDEV:-}" ] || { echo "devctl-slot: ${STUB_SLOT_ERROR:-no root filesystem in /proc/self/mountinfo}" >&2; exit 1; }
	echo "$STUB_SLOT_ROOTDEV"
	;;
partition)
	eval "value=\${STUB_SLOT_PART_${2:-none}:-}"
	[ -n "$value" ] || { echo "devctl-slot: ${STUB_SLOT_ERROR:-no partition named ${2:-} on the root disk}" >&2; exit 1; }
	echo "$value"
	;;
*)
	echo "devctl-slot: usage" >&2
	exit 1
	;;
esac
STUB
chmod +x "$WORK/bin/fw_printenv" "$WORK/bin/swupdate" "$WORK/bin/devctl-slot"

UPDATE="$WORK/devices-controller-update-orange-pi-zero-plus.swu"
echo "not a real update file" > "$UPDATE"
PUBKEY="$WORK/swupdate-public.pem"
echo "not a real key" > "$PUBKEY"
BOOTCMD='if run devctl_find_disk; then setenv devctl_try_slot ${devctl_slot}; run devctl_try; run devctl_fallback; else true; fi'

# --- Helpers --------------------------------------------------------------------

env_set() { printf '%s\n' "$2" > "$STUB_ENV/$1"; }
env_unset() { rm -f "$STUB_ENV/$1"; }
env_get() { cat "$STUB_ENV/$1" 2>/dev/null || echo "(unset)"; }

# mountinfo <major:minor of the root>: a mount table with the root on that
# device, /data on /dev/urandom's numbers and the /etc overlay.
mountinfo() {
	printf '%s\n' \
		"22 1 $1 / / ro,relatime - squashfs /dev/root ro" \
		"23 22 0:22 / /proc rw,nosuid,nodev,noexec,relatime - proc proc rw" \
		"30 22 $URANDOM_MM / /data rw,relatime - ext4 /dev/data rw" \
		"31 22 0:30 / /etc rw,relatime - overlay /data/overlay-etc/upper rw" > "$DEVCTL_MOUNTINFO"
}

# fresh_env: slot A running, no update on trial, the environment readable.
fresh_env() {
	rm -rf "$WORK/state" "$WORK/run" "$WORK/extra"
	mkdir -p "$WORK/state/env" "$WORK/state/hooks" "$WORK/run" "$WORK/extra"
	export STUB_ENV="$WORK/state/env"
	export STUB_HOOKS="$WORK/state/hooks"
	export STUB_LOG="$WORK/state/calls"
	export STUB_SWU_LOG="$WORK/state/swupdate.log"
	: > "$STUB_LOG"
	: > "$STUB_SWU_LOG"
	env_set bootcmd "$BOOTCMD"
	env_set devctl_slot A
	env_set upgrade_available 0
	env_set bootcount 0
	export DEVCTL_SLOT_BIN="$WORK/bin/devctl-slot"
	export DEVCTL_RUN_DIR="$WORK/run/devctl-update"
	export DEVCTL_PUBKEY="$PUBKEY"
	export DEVCTL_MOUNTINFO="$WORK/state/mountinfo"
	export DEVCTL_TEST_ACCEPT_CHARDEV=1
	export STUB_SLOT_RUNNING=A
	export STUB_SLOT_ROOTDEV=/dev/zero
	export STUB_SLOT_PART_rootfs_a=/dev/zero
	export STUB_SLOT_PART_rootfs_b=/dev/null
	unset STUB_SWU_RC STUB_SWU_NO_ENV STUB_SLOT_ERROR DEVCTL_PROC
	mountinfo "$ZERO_MM"
	PATH="$WORK/bin:$ORIG_PATH"
	export PATH
}

# running_b: slot B running instead (root on /dev/null, rootfs_a is /dev/zero).
running_b() {
	STUB_SLOT_RUNNING=B
	STUB_SLOT_ROOTDEV=/dev/null
	STUB_SLOT_PART_rootfs_a=/dev/zero
	STUB_SLOT_PART_rootfs_b=/dev/null
	env_set devctl_slot B
	mountinfo "$NULL_MM"
}

# run_update [arguments...]: runs devctl-update, its PID written to
# $WORK/state/pid first (hooks signal it through that file). Sets RC, OUT
# (standard output) and ERR (standard error).
run_update() {
	RC=0
	sh -c 'echo $$ > "$1"; shift; exec "$@"' sh "$WORK/state/pid" "$SCRIPT" "$@" \
		> "$WORK/state/out" 2> "$WORK/state/err" || RC=$?
	OUT=$(cat "$WORK/state/out")
	ERR=$(cat "$WORK/state/err")
}

swu_calls() { grep -c '^swupdate ' "$STUB_LOG" || true; }
swu_log() { grep "^$1=" "$STUB_SWU_LOG" || echo "$1=(not logged)"; }
# leftovers: what is next to the run directory, the lock file excepted (it is
# never removed: see "One run at a time").
leftovers() { ls -A "$WORK/run" | grep -vx 'devctl-update\.lock' || true; }
# lock_state: "free" when a new lock on the lock file can be taken, else "held".
lock_state() { if flock -n "$DEVCTL_RUN_DIR.lock" true; then echo free; else echo held; fi; }
# wait_for <file>: waits up to 10 seconds for the file to exist.
wait_for() {
	i=0
	while [ ! -e "$1" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
}
lines() { printf '%s' "$1" | grep -c '' || true; }

# refused <description>: the run was refused before anything was installed:
# exit 2, swupdate not called, one line on stderr, nothing on stdout, and
# nothing left next to the run directory but the lock file.
refused() {
	check "$1: exit status 2" 2 "$RC"
	check "$1: swupdate not called" 0 "$(swu_calls)"
	check "$1: one line on stderr" 1 "$(lines "$ERR")"
	check "$1: nothing on stdout" "" "$OUT"
	check "$1: no run directory or link left (the lock file is kept)" "" "$(leftovers)"
}

# --- Installs into the other slot -------------------------------------------

fresh_env
run_update "$UPDATE"
check "A to B: exit 0" 0 "$RC"
check "A to B: swupdate called once" 1 "$(swu_calls)"
check "A to B: swupdate arguments (no markers, public key, slot-b, the file)" \
	"args=-v -M -m -k $PUBKEY -e stable,slot-b -i $UPDATE" "$(swu_log args)"
check "A to B: the link named rootfs_b's node while swupdate ran" "link=/dev/null" "$(swu_log link)"
check "A to B: the run directory was owner-only while swupdate ran" "dirmode=700" "$(swu_log dirmode)"
check "A to B: the lock was held while swupdate ran" "lock=held" "$(swu_log lock)"
# SWUpdate unpacks sw-description into TMPDIR and reads it again after it has
# checked the signature: only root may write there (SWUpdate's check_tmpdir
# warns about /tmp). The folder is the run directory's own.
check "A to B: swupdate's TMPDIR is the run directory's tmp" "tmpdir=$DEVCTL_RUN_DIR/tmp" "$(swu_log tmpdir)"
check "A to B: TMPDIR was owner-only while swupdate ran" "tmpmode=700" "$(swu_log tmpmode)"
check "A to B: TMPDIR belonged to the user running the script" "tmpowner=$(id -u)" "$(swu_log tmpowner)"
check "A to B: TMPDIR was empty when swupdate started" "tmpcontent=" "$(swu_log tmpcontent)"
check "A to B: link and run directory gone afterwards" "" "$(leftovers)"
check "A to B: the lock file is kept, a regular file, owner-only" "600" \
	"$([ -f "$DEVCTL_RUN_DIR.lock" ] && ! [ -L "$DEVCTL_RUN_DIR.lock" ] && "$REAL_STAT" -c %a "$DEVCTL_RUN_DIR.lock")"
check "A to B: the lock is free afterwards" free "$(lock_state)"
check "A to B: says so" "Installed to slot B. Reboot to try it." "$OUT"
check "A to B: nothing on stderr" "" "$ERR"

fresh_env
running_b
run_update "$UPDATE"
check "B to A: exit 0" 0 "$RC"
check "B to A: selection slot-a" "args=-v -M -m -k $PUBKEY -e stable,slot-a -i $UPDATE" "$(swu_log args)"
check "B to A: the link named rootfs_a's node while swupdate ran" "link=/dev/zero" "$(swu_log link)"
check "B to A: says so" "Installed to slot A. Reboot to try it." "$OUT"
check "B to A: nothing left" "" "$(leftovers)"

# What SWUpdate leaves in its working folder (its scripts/ and datadst/
# folders, sw-description when it is stopped) goes with the run directory.
fresh_env
cat > "$STUB_HOOKS/swupdate" <<HOOK
case "\${TMPDIR:-}" in
"$DEVCTL_RUN_DIR"/*)
	echo desc > "\$TMPDIR/sw-description"
	mkdir -p "\$TMPDIR/scripts" "\$TMPDIR/datadst"
	echo x > "\$TMPDIR/scripts/s"
	;;
esac
HOOK
run_update "$UPDATE"
check "files left in TMPDIR: installs" 0 "$RC"
check "files left in TMPDIR: removed with the run directory" "" "$(leftovers)"
check "files left in TMPDIR: nothing on stderr" "" "$ERR"

# A TMPDIR the caller set is not passed on: swupdate gets the run's own.
fresh_env
mkdir -p "$WORK/extra/caller-tmp"
tmpdir_was_set=${TMPDIR+set}
tmpdir_was=${TMPDIR-}
TMPDIR="$WORK/extra/caller-tmp"
export TMPDIR
run_update "$UPDATE"
if [ "$tmpdir_was_set" = set ]; then TMPDIR=$tmpdir_was; export TMPDIR; else unset TMPDIR; fi
check "TMPDIR set by the caller: swupdate gets the run's own" "tmpdir=$DEVCTL_RUN_DIR/tmp" "$(swu_log tmpdir)"
check "TMPDIR set by the caller: installs" 0 "$RC"

# SWUpdate makes its sockets in RUNTIME_DIRECTORY rather than in TMPDIR when it
# is set, even when it is empty (then at /sockinstctrl): one the caller set (a
# unit with RuntimeDirectory=, systemd-run) is not passed on.
fresh_env
mkdir -p "$WORK/extra/caller-runtime"
runtime_was_set=${RUNTIME_DIRECTORY+set}
runtime_was=${RUNTIME_DIRECTORY-}
RUNTIME_DIRECTORY="$WORK/extra/caller-runtime"
export RUNTIME_DIRECTORY
run_update "$UPDATE"
if [ "$runtime_was_set" = set ]; then
	RUNTIME_DIRECTORY=$runtime_was
	export RUNTIME_DIRECTORY
else
	unset RUNTIME_DIRECTORY
fi
check "RUNTIME_DIRECTORY set by the caller: swupdate runs without it" "runtimedir=unset" "$(swu_log runtimedir)"
check "RUNTIME_DIRECTORY set by the caller: installs" 0 "$RC"

# An unset upgrade_available is no trial: U-Boot reads it as 0
# (env_get_ulong(..., 0) in drivers/bootcount/bootcount_env.c) and its
# devctl_fallback tests for "1".
fresh_env
env_unset upgrade_available
run_update "$UPDATE"
check "upgrade_available unset: installs" 0 "$RC"
check "upgrade_available unset: swupdate called once" 1 "$(swu_calls)"

# devctl_slot plays no part in choosing the target: the running slot does.
fresh_env
env_unset devctl_slot
run_update "$UPDATE"
check "devctl_slot unset: installs into B from A" "args=-v -M -m -k $PUBKEY -e stable,slot-b -i $UPDATE" "$(swu_log args)"
check "devctl_slot unset: exit 0" 0 "$RC"

# A running slot that devctl_slot does not name (U-Boot fell back to it):
# the other slot, the one that did not boot, is overwritten.
fresh_env
env_set devctl_slot B
run_update "$UPDATE"
check "A running, devctl_slot=B, no trial: installs into B" "link=/dev/null" "$(swu_log link)"
check "A running, devctl_slot=B, no trial: exit 0" 0 "$RC"

# A file name that starts with "-": SWUpdate refuses an option value that
# starts with "-", so the script passes it as ./-name.
fresh_env
mkdir -p "$WORK/extra/cwd"
cp "$UPDATE" "$WORK/extra/cwd/-update.swu"
RC=0
(cd "$WORK/extra/cwd" && "$SCRIPT" -update.swu > "$WORK/state/out" 2> "$WORK/state/err") || RC=$?
check "file named -update.swu: exit 0" 0 "$RC"
check "file named -update.swu: passed to swupdate as ./-update.swu" \
	"args=-v -M -m -k $PUBKEY -e stable,slot-b -i ./-update.swu" "$(swu_log args)"

# --- Refusals ---------------------------------------------------------------------

fresh_env
env_set upgrade_available 1
run_update "$UPDATE"
refused "running slot A on trial, not confirmed"
check_contains "running slot A on trial: message mentions the trial" "$ERR" "trial"
check_contains "running slot A on trial: message says slot B is not overwritten" "$ERR" "slot B"

fresh_env
env_set upgrade_available 1
env_set devctl_slot B
run_update "$UPDATE"
refused "slot B installed, waiting for a reboot"
check_contains "slot B waiting: message mentions the trial" "$ERR" "trial"
check_contains "slot B waiting: message says to reboot" "$ERR" "reboot"
check_contains "slot B waiting: says what the environment names, not what slot B holds" "$ERR" \
	"the U-Boot environment names slot B on trial from the next boot"

fresh_env
env_set upgrade_available 1
touch "$STUB_ENV/.fail-devctl_slot"
run_update "$UPDATE"
refused "on trial, devctl_slot unreadable"
check_contains "on trial, devctl_slot unreadable: gives fw_printenv's exit status" "$ERR" \
	"fw_printenv -n devctl_slot failed with exit status 1"

fresh_env
env_set upgrade_available 2
run_update "$UPDATE"
refused "upgrade_available neither 0 nor 1"
check_contains "upgrade_available=2: message names the value" "$ERR" "'2'"

fresh_env
touch "$STUB_ENV/.fail-bootcmd"
run_update "$UPDATE"
refused "fw_printenv -n bootcmd fails"
check_contains "fw_printenv -n bootcmd fails: gives its exit status" "$ERR" \
	"fw_printenv -n bootcmd failed with exit status 1"

# The script does not know why fw_printenv failed (the image has a default
# environment file; a broken /etc/fw_env.config fails as well): it gives the
# exit status, not a cause.
fresh_env
touch "$STUB_ENV/.unreadable"
run_update "$UPDATE"
refused "environment unreadable"
check_contains "environment unreadable: gives fw_printenv's exit status" "$ERR" \
	"fw_printenv -n bootcmd failed with exit status 243"
check_lacks "environment unreadable: names no cause" "$ERR" "no saved environment"
check_lacks "environment unreadable: names no default" "$ERR" "default"

fresh_env
env_unset bootcmd
run_update "$UPDATE"
refused "environment without bootcmd"
check_contains "environment without bootcmd: message names bootcmd" "$ERR" "bootcmd"
check_lacks "environment without bootcmd: predicts nothing" "$ERR" "does not boot"

fresh_env
env_set bootcmd ""
run_update "$UPDATE"
refused "empty bootcmd"

fresh_env
touch "$STUB_ENV/.fail-upgrade_available"
run_update "$UPDATE"
refused "upgrade_available cannot be read"
check_contains "upgrade_available cannot be read: gives fw_printenv's exit status" "$ERR" \
	"fw_printenv -n upgrade_available failed with exit status 1"

fresh_env
unset STUB_SLOT_RUNNING
run_update "$UPDATE"
refused "running slot unknown"
check_contains "running slot unknown: passes devctl-slot's message on" "$ERR" \
	"(devctl-slot running failed with exit status 1: devctl-slot: no devctl.slot= on the kernel command line)"

# The cause is devctl-slot's, whatever it is.
fresh_env
unset STUB_SLOT_RUNNING
STUB_SLOT_ERROR="cannot read /proc/cmdline"
export STUB_SLOT_ERROR
run_update "$UPDATE"
refused "running slot unknown, another cause"
check_contains "running slot unknown, another cause: passes it on" "$ERR" "cannot read /proc/cmdline"
check_lacks "running slot unknown, another cause: names no other cause" "$ERR" "devctl.slot="

fresh_env
unset STUB_SLOT_PART_rootfs_b
run_update "$UPDATE"
refused "rootfs_b not found on the boot disk"
check_contains "rootfs_b not found: message names it" "$ERR" "rootfs_b"
check_contains "rootfs_b not found: passes devctl-slot's message on" "$ERR" \
	"devctl-slot: no partition named rootfs_b on the root disk"

fresh_env
unset STUB_SLOT_PART_rootfs_b
STUB_SLOT_ERROR="the root device is not a partition"
export STUB_SLOT_ERROR
run_update "$UPDATE"
refused "rootfs_b cannot be looked up"
check_contains "rootfs_b cannot be looked up: passes devctl-slot's message on" "$ERR" \
	"the root device is not a partition"
check_lacks "rootfs_b cannot be looked up: does not claim it is missing" "$ERR" "on the boot disk"

fresh_env
STUB_SLOT_PART_rootfs_b=/dev/zero
run_update "$UPDATE"
refused "rootfs_b is the running root"

# The same device under another name.
fresh_env
ln -s /dev/zero "$WORK/extra/alias"
STUB_SLOT_PART_rootfs_b="$WORK/extra/alias"
run_update "$UPDATE"
refused "rootfs_b is the running root under another name"

# The root comparison itself, without the mount table's help: the table does
# not list the root on that device.
fresh_env
STUB_SLOT_PART_rootfs_b=/dev/zero
mountinfo "0:99"
run_update "$UPDATE"
refused "rootfs_b is the device devctl-slot rootdev names"
check_contains "rootfs_b is rootdev: message says it is the root" "$ERR" "root file system"

fresh_env
unset STUB_SLOT_ROOTDEV
run_update "$UPDATE"
refused "the root device cannot be found"
check_contains "the root device cannot be found: passes devctl-slot's message on" "$ERR" \
	"devctl-slot: no root filesystem in /proc/self/mountinfo"

fresh_env
mountinfo "$ZERO_MM"
echo "40 22 $NULL_MM / /mnt rw,relatime - ext4 /dev/other rw" >> "$DEVCTL_MOUNTINFO"
run_update "$UPDATE"
refused "rootfs_b is mounted elsewhere"
check_contains "rootfs_b mounted: message names the mount point" "$ERR" "/mnt"

fresh_env
DEVCTL_MOUNTINFO="$WORK/state/no-such-mountinfo"
run_update "$UPDATE"
refused "mount table cannot be read"

fresh_env
unset DEVCTL_TEST_ACCEPT_CHARDEV
run_update "$UPDATE"
refused "a character device without the test seam"
check_contains "character device: message says it is not a block device" "$ERR" "not a block device"

fresh_env
echo data > "$WORK/extra/regular"
STUB_SLOT_PART_rootfs_b="$WORK/extra/regular"
run_update "$UPDATE"
refused "a regular file, even with the test seam"

fresh_env
STUB_SLOT_PART_rootfs_b="$WORK/extra/does-not-exist"
run_update "$UPDATE"
refused "a partition node that does not exist"

fresh_env
run_update
refused "no argument"
check_contains "no argument: usage" "$ERR" "usage"

fresh_env
run_update "$WORK/does-not-exist.swu"
refused "file does not exist"

fresh_env
run_update "$WORK/extra"
refused "argument is a directory"

fresh_env
run_update "$UPDATE" "$UPDATE"
refused "two arguments"

# Device numbers decide, not names: a second node with the root's numbers, at
# another path, is refused. As root the test makes one with mknod. Without
# root it uses /dev/ptmx and /dev/pts/ptmx where they are two nodes (not one
# a link to the other) with the same numbers, as on most Linux systems: the
# first stands for the root, the second for rootfs_b. The mount table does not
# list the root's numbers, so only the comparison of device numbers can
# refuse.
same_root=
same_copy=
if [ "$(id -u)" = 0 ]; then
	set -- $("$REAL_STAT" -c '%t %T' /dev/zero)
	mknod "$WORK/root-copy" c "$((0x$1))" "$((0x$2))"
	same_root=/dev/zero
	same_copy="$WORK/root-copy"
elif [ -c /dev/ptmx ] && [ -c /dev/pts/ptmx ] &&
	[ "$(readlink -f /dev/ptmx)" != "$(readlink -f /dev/pts/ptmx)" ] &&
	[ "$(majmin /dev/ptmx)" = "$(majmin /dev/pts/ptmx)" ]; then
	same_root=/dev/ptmx
	same_copy=/dev/pts/ptmx
fi
if [ -n "$same_root" ]; then
	fresh_env
	STUB_SLOT_ROOTDEV=$same_root
	STUB_SLOT_PART_rootfs_a=$same_root
	STUB_SLOT_PART_rootfs_b=$same_copy
	mountinfo "0:99"
	run_update "$UPDATE"
	refused "a second node with the root's device numbers ($same_copy for $same_root)"
	check_contains "a second node with the root's device numbers: says it is the running root" "$ERR" \
		"is the device of the running root file system"
else
	echo "SKIP - a second node with the root's device numbers: needs root for mknod, or /dev/ptmx and /dev/pts/ptmx as two nodes"
fi

# --- swupdate's result ------------------------------------------------------------

fresh_env
STUB_SWU_RC=1
export STUB_SWU_RC
run_update "$UPDATE"
check "swupdate fails: its status is passed through" 1 "$RC"
check "swupdate fails: swupdate called once" 1 "$(swu_calls)"
check "swupdate fails: link and run directory removed (the lock file is kept)" "" "$(leftovers)"
check_lacks "swupdate fails: no Installed line" "$OUT$ERR" "Installed"
check_contains "swupdate fails: says so" "$ERR" "swupdate failed (exit 1)"
check_contains "swupdate fails: says the environment still boots A" "$ERR" "still boots slot A"

fresh_env
STUB_SWU_RC=3
export STUB_SWU_RC
run_update "$UPDATE"
check "swupdate exits 3: exit 3" 3 "$RC"

# swupdate says it succeeded, but the environment does not name the new slot:
# a reboot would not try it, so it must not say "Reboot to try it".
fresh_env
STUB_SWU_NO_ENV=1
export STUB_SWU_NO_ENV
run_update "$UPDATE"
check "success without the switch: exit 1" 1 "$RC"
check_lacks "success without the switch: no Installed line" "$OUT$ERR" "Installed"
check_contains "success without the switch: says the environment still boots A" "$ERR" "still boots slot A"
check "success without the switch: nothing left" "" "$(leftovers)"

# --- One run at a time --------------------------------------------------------------

# The lock is flock(2) on the file $DEVCTL_RUN_DIR.lock, held on a descriptor
# that every command the script starts inherits. A process that holds it is
# refused before anything is read or made, whatever its name: here a
# stand-in that is not devctl-update at all.
fresh_env
sh -c 'exec 9>> "$1"; flock -n 9 || exit 1; : > "$2"; while [ ! -e "$3" ]; do sleep 0.1; done' \
	sh "$DEVCTL_RUN_DIR.lock" "$WORK/state/holding" "$WORK/state/release-holder" > /dev/null 2>&1 &
HOLDER=$!
wait_for "$WORK/state/holding"
run_update "$UPDATE"
refused "lock held"
check_contains "lock held: says the lock is held" "$ERR" "holds the lock $DEVCTL_RUN_DIR.lock"
check_lacks "lock held: tells nobody to remove anything" "$ERR" "remove"
check "lock held: nothing read from the environment" 0 "$(grep -c '^fw_printenv' "$STUB_LOG" || true)"
check "lock held: devctl-slot not called" 0 "$(grep -c '^devctl-slot' "$STUB_LOG" || true)"
check "lock held: still held by the holder" held "$(lock_state)"
touch "$WORK/state/release-holder"
wait "$HOLDER" 2>/dev/null || true

# The lock file stays after every run (see the A to B test); left over and not
# held, it stops nothing.
fresh_env
: > "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock file left over, not held: installs" 0 "$RC"
check "lock file left over, not held: swupdate called once" 1 "$(swu_calls)"

# Something else under the lock's name: a directory, and a symbolic link (to a
# file that does not exist: following it would create that file).
fresh_env
mkdir "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
refused "lock name is a directory"
check "lock name is a directory: nothing made inside it" "" "$(ls -A "$DEVCTL_RUN_DIR.lock")"
check_contains "lock name is a directory: says so" "$ERR" "$DEVCTL_RUN_DIR.lock is not a regular file"

fresh_env
ln -s "$WORK/extra/lock-target" "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock name is a symbolic link: exit 2" 2 "$RC"
check "lock name is a symbolic link: swupdate not called" 0 "$(swu_calls)"
check "lock name is a symbolic link: its target is not created" no \
	"$([ -e "$WORK/extra/lock-target" ] && echo yes || echo no)"
check "lock name is a symbolic link: kept" "$WORK/extra/lock-target" "$(readlink "$DEVCTL_RUN_DIR.lock")"
check_contains "lock name is a symbolic link: says so" "$ERR" "$DEVCTL_RUN_DIR.lock is not a regular file"

# Two runs at once: the second refuses while the first is in swupdate, and
# leaves the first one's link and lock alone.
fresh_env
cat > "$STUB_HOOKS/swupdate" <<HOOK
touch "$WORK/state/in-swupdate"
i=0
while [ ! -e "$WORK/state/release" ] && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i + 1)); done
HOOK
sh -c 'echo $$ > "$1"; shift; exec "$@"' sh "$WORK/state/pid1" "$SCRIPT" "$UPDATE" \
	> "$WORK/state/out1" 2> "$WORK/state/err1" &
FIRST=$!
wait_for "$WORK/state/in-swupdate"
run_update "$UPDATE"
check "second run: exit 2" 2 "$RC"
check_contains "second run: says the lock is held" "$ERR" "holds the lock"
check "second run: swupdate called once, by the first" 1 "$(swu_calls)"
check "second run: the first run's link is still there" "/dev/null" "$(readlink "$DEVCTL_RUN_DIR/target" 2>/dev/null || echo none)"
check "second run: the first run still holds the lock" held "$(lock_state)"
touch "$WORK/state/release"
RC1=0
wait "$FIRST" || RC1=$?
check "first run: exit 0" 0 "$RC1"
check "first run: says so" "Installed to slot B. Reboot to try it." "$(cat "$WORK/state/out1")"
check "first run: nothing left" "" "$(leftovers)"

# After the first run, a second one finds the new slot waiting for a reboot.
: > "$STUB_LOG"
run_update "$UPDATE"
refused "run again before a reboot"
check_contains "run again before a reboot: mentions the trial" "$ERR" "trial"

# A run of this script under a name without "devctl-update" holds the lock
# just the same.
fresh_env
mkdir -p "$WORK/extra/renamed"
cp "$SCRIPT" "$WORK/extra/renamed/install-it"
cat > "$STUB_HOOKS/swupdate" <<HOOK
touch "$WORK/state/in-swupdate"
i=0
while [ ! -e "$WORK/state/release" ] && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i + 1)); done
HOOK
"$WORK/extra/renamed/install-it" "$UPDATE" > "$WORK/state/out1" 2> "$WORK/state/err1" &
FIRST=$!
wait_for "$WORK/state/in-swupdate"
run_update "$UPDATE"
check "run under another name: a second run exits 2" 2 "$RC"
check "run under another name: swupdate called once, by the first" 1 "$(swu_calls)"
check_contains "run under another name: says the lock is held" "$ERR" "holds the lock"
touch "$WORK/state/release"
RC1=0
wait "$FIRST" || RC1=$?
check "run under another name: it installs" 0 "$RC1"

# A run stopped by SIGKILL while swupdate writes: swupdate goes on, an orphan,
# and holds the lock it inherited. Every new run is refused until it ends, and
# nothing tells anyone to remove the lock.
fresh_env
cat > "$STUB_HOOKS/swupdate" <<HOOK
touch "$WORK/state/in-swupdate"
i=0
while [ ! -e "$WORK/state/release" ] && [ \$i -lt 200 ]; do sleep 0.1; i=\$((i + 1)); done
HOOK
sh -c 'echo $$ > "$1"; shift; exec "$@"' sh "$WORK/state/pid1" "$SCRIPT" "$UPDATE" \
	> "$WORK/state/out1" 2> "$WORK/state/err1" &
FIRST=$!
wait_for "$WORK/state/in-swupdate"
kill -KILL "$FIRST"
wait "$FIRST" 2>/dev/null || true
check "SIGKILL during swupdate: the orphaned swupdate holds the lock" held "$(lock_state)"
run_update "$UPDATE"
check "orphaned swupdate writing: exit 2" 2 "$RC"
check "orphaned swupdate writing: swupdate not started again" 1 "$(swu_calls)"
check_contains "orphaned swupdate writing: says the lock is held" "$ERR" "holds the lock"
check_lacks "orphaned swupdate writing: tells nobody to remove anything" "$ERR" "remove"
check "orphaned swupdate writing: its link is left alone" "/dev/null" \
	"$(readlink "$DEVCTL_RUN_DIR/target" 2>/dev/null || echo none)"
run_update "$UPDATE"
check "orphaned swupdate writing, second try: exit 2" 2 "$RC"
check "orphaned swupdate writing, second try: swupdate not started again" 1 "$(swu_calls)"
touch "$WORK/state/release"
i=0
while [ "$(lock_state)" = held ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
check "orphaned swupdate ended: the lock is free" free "$(lock_state)"
# It completed and switched the environment: the next run is refused for that
# trial, not for a lock.
: > "$STUB_LOG"
run_update "$UPDATE"
check "after the orphan: exit 2" 2 "$RC"
check "after the orphan: swupdate not called" 0 "$(swu_calls)"
check_contains "after the orphan: refused for the trial it left" "$ERR" "names slot B on trial from the next boot"

# A swupdate that no devctl-update started (by hand, or its service): the lock
# is free, but swupdate is not started a second time. The stand-in is a script
# named swupdate, so its process name is "swupdate", as the real one's.
fresh_env
mkdir -p "$WORK/extra/foreign"
printf '#!/bin/sh\nwhile [ ! -e "$1" ]; do sleep 0.1; done\n' > "$WORK/extra/foreign/swupdate"
chmod +x "$WORK/extra/foreign/swupdate"
"$WORK/extra/foreign/swupdate" "$WORK/extra/foreign/release" > /dev/null 2>&1 &
FOREIGN=$!
i=0
while [ "$(cat "/proc/$FOREIGN/comm" 2>/dev/null)" != swupdate ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
run_update "$UPDATE"
refused "another swupdate running"
check_contains "another swupdate running: names it" "$ERR" "swupdate is already running (process $FOREIGN)"
touch "$WORK/extra/foreign/release"
wait "$FOREIGN" 2>/dev/null || true

# This run's own process is not another swupdate, even when the script runs
# under that name (its process name is then "swupdate"); nor is an argument
# that names swupdate.
fresh_env
mkdir -p "$WORK/extra/self"
cp "$SCRIPT" "$WORK/extra/self/swupdate"
cp "$UPDATE" "$WORK/extra/self/swupdate.swu"
RC=0
sh -c 'echo $$ > "$1"; shift; exec "$@"' sh "$WORK/state/pid" "$WORK/extra/self/swupdate" "$WORK/extra/self/swupdate.swu" \
	> "$WORK/state/out" 2> "$WORK/state/err" || RC=$?
check "script named swupdate: exit 0" 0 "$RC"
check "script named swupdate: swupdate called once" 1 "$(swu_calls)"
check "script named swupdate: nothing on stderr" "" "$(cat "$WORK/state/err")"

# When the process list cannot say whether a swupdate runs, swupdate is not
# started. DEVCTL_PROC stands for /proc.
fresh_env
DEVCTL_PROC="$WORK/extra/no-proc"
export DEVCTL_PROC
run_update "$UPDATE"
refused "no process list"
check_contains "no process list: says it cannot tell" "$ERR" "cannot tell whether swupdate is already running"

# A made-up process list. This run's own entry is added while the checks run,
# when its process ID is known (run_update writes it to $WORK/state/pid).
fake_proc() {
	mkdir -p "$WORK/extra/proc/1"
	echo systemd > "$WORK/extra/proc/1/comm"
	DEVCTL_PROC="$WORK/extra/proc"
	export DEVCTL_PROC
	cat > "$STUB_HOOKS/devctl-slot" <<HOOK
pid=\$(cat "$WORK/state/pid")
mkdir -p "$WORK/extra/proc/\$pid"
echo devctl-update > "$WORK/extra/proc/\$pid/comm"
HOOK
}

fresh_env
fake_proc
run_update "$UPDATE"
check "process list without swupdate: installs" 0 "$RC"
check "process list without swupdate: swupdate called once" 1 "$(swu_calls)"

fresh_env
fake_proc
mkdir -p "$WORK/extra/proc/4242" "$WORK/extra/proc/4243"
echo swupdate > "$WORK/extra/proc/4242/comm"
echo swupdate > "$WORK/extra/proc/4243/comm"
run_update "$UPDATE"
refused "process list with two swupdate processes"
check_contains "two swupdate processes: names both" "$ERR" "swupdate is already running (process 4242 4243)"

# Names that only resemble it are other programs.
fresh_env
fake_proc
mkdir -p "$WORK/extra/proc/4244" "$WORK/extra/proc/4245"
echo swupdate-progre > "$WORK/extra/proc/4244/comm"
echo "swupdate x" > "$WORK/extra/proc/4245/comm"
run_update "$UPDATE"
check "process names that only resemble swupdate: installs" 0 "$RC"

# This run's own entry is missing: the list is not the one of this system.
fresh_env
fake_proc
rm -f "$STUB_HOOKS/devctl-slot"
run_update "$UPDATE"
refused "process list without this run"
check_contains "process list without this run: says it cannot tell" "$ERR" "cannot tell whether swupdate is already running"

# A process whose name cannot be read while it is still listed.
if [ "$(id -u)" != 0 ]; then
	fresh_env
	fake_proc
	mkdir -p "$WORK/extra/proc/4246"
	echo swupdate > "$WORK/extra/proc/4246/comm"
	chmod 000 "$WORK/extra/proc/4246/comm"
	run_update "$UPDATE"
	chmod 644 "$WORK/extra/proc/4246/comm"
	refused "a process name that cannot be read"
	check_contains "a process name that cannot be read: says it cannot tell" "$ERR" \
		"cannot tell whether swupdate is already running ($WORK/extra/proc/4246/comm cannot be read)"
else
	echo "SKIP - a process name that cannot be read: root reads a file of mode 000"
fi

# A run directory left by a run that was killed by SIGKILL (and whose swupdate,
# if any, has ended: it would hold the lock): replaced.
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
ln -s /dev/zero "$DEVCTL_RUN_DIR/target"
run_update "$UPDATE"
check "stale run directory: installs" 0 "$RC"
check "stale run directory: the link named rootfs_b's node" "link=/dev/null" "$(swu_log link)"
check "stale run directory: nothing left" "" "$(leftovers)"

# Such a run can also leave SWUpdate's working folder, with what SWUpdate had
# unpacked into it: replaced as well.
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR" "$DEVCTL_RUN_DIR/tmp" "$DEVCTL_RUN_DIR/tmp/scripts"
ln -s /dev/zero "$DEVCTL_RUN_DIR/target"
echo old > "$DEVCTL_RUN_DIR/tmp/sw-description"
run_update "$UPDATE"
check "stale TMPDIR: installs" 0 "$RC"
check "stale TMPDIR: swupdate got an empty one" "tmpcontent=" "$(swu_log tmpcontent)"
check "stale TMPDIR: swupdate's is owner-only" "tmpmode=700" "$(swu_log tmpmode)"
check "stale TMPDIR: nothing left" "" "$(leftovers)"

# A run directory that is a symbolic link, or holds something else: refused,
# and what is there is left alone.
fresh_env
mkdir -p "$WORK/extra/elsewhere"
echo keep > "$WORK/extra/elsewhere/target"
ln -s "$WORK/extra/elsewhere" "$DEVCTL_RUN_DIR"
run_update "$UPDATE"
check "run directory is a link: exit 2" 2 "$RC"
check "run directory is a link: swupdate not called" 0 "$(swu_calls)"
check "run directory is a link: what it points to is kept" keep "$(cat "$WORK/extra/elsewhere/target")"
check "run directory is a link: lock released" free "$(lock_state)"

fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
echo keep > "$DEVCTL_RUN_DIR/other"
run_update "$UPDATE"
check "run directory holds another file: exit 2" 2 "$RC"
check "run directory holds another file: swupdate not called" 0 "$(swu_calls)"
check "run directory holds another file: the file is kept" keep "$(cat "$DEVCTL_RUN_DIR/other")"
check "run directory holds another file: lock released" free "$(lock_state)"
check_contains "run directory holds another file: says it holds more than a stopped run leaves" "$ERR" \
	"$DEVCTL_RUN_DIR exists and holds more than a stopped devctl-update leaves"
check_contains "run directory holds another file: says nothing was removed" "$ERR" "nothing in it was removed"
check_lacks "run directory holds another file: names no cause" "$ERR" "interrupted"

# names_in <directory>: every name under it, hidden ones included, sorted, on
# one line.
names_in() { (cd "$1" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'); }

# The same with a stopped run's link and SWUpdate's folder next to that file:
# the folder is not removed either, so what it holds can still be looked at. (A
# run directory such as / holds a tmp among much else: it is not removed.)
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR" "$DEVCTL_RUN_DIR/tmp"
echo old > "$DEVCTL_RUN_DIR/tmp/sw-description"
ln -s /dev/zero "$DEVCTL_RUN_DIR/target"
echo keep > "$DEVCTL_RUN_DIR/other"
run_update "$UPDATE"
check "run directory holds another file and tmp: exit 2" 2 "$RC"
check "run directory holds another file and tmp: swupdate not called" 0 "$(swu_calls)"
check "run directory holds another file and tmp: nothing in it removed" \
	"other target tmp tmp/sw-description" "$(names_in "$DEVCTL_RUN_DIR")"
check "run directory holds another file and tmp: the folder's file unchanged" old \
	"$(cat "$DEVCTL_RUN_DIR/tmp/sw-description")"
check "run directory holds another file and tmp: lock released" free "$(lock_state)"
check_contains "run directory holds another file and tmp: says nothing was removed" "$ERR" "nothing in it was removed"

# A hidden name counts as well.
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR" "$DEVCTL_RUN_DIR/tmp"
echo old > "$DEVCTL_RUN_DIR/tmp/sw-description"
echo keep > "$DEVCTL_RUN_DIR/.hidden"
run_update "$UPDATE"
check "run directory holds a hidden file: exit 2" 2 "$RC"
check "run directory holds a hidden file: nothing in it removed" \
	".hidden tmp tmp/sw-description" "$(names_in "$DEVCTL_RUN_DIR")"

# This script makes target only as a symbolic link and tmp only as a folder:
# anything else under those names was put there by something else.
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
mkdir -p "$WORK/extra/elsewhere-tmp"
echo keep > "$WORK/extra/elsewhere-tmp/sw-description"
ln -s "$WORK/extra/elsewhere-tmp" "$DEVCTL_RUN_DIR/tmp"
run_update "$UPDATE"
check "tmp is a symbolic link: exit 2" 2 "$RC"
check "tmp is a symbolic link: swupdate not called" 0 "$(swu_calls)"
check "tmp is a symbolic link: the link is kept" "$WORK/extra/elsewhere-tmp" "$(readlink "$DEVCTL_RUN_DIR/tmp")"
check "tmp is a symbolic link: what it points to is kept" keep "$(cat "$WORK/extra/elsewhere-tmp/sw-description")"

fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
echo keep > "$DEVCTL_RUN_DIR/target"
run_update "$UPDATE"
check "target is a regular file: exit 2" 2 "$RC"
check "target is a regular file: swupdate not called" 0 "$(swu_calls)"
check "target is a regular file: the file is kept" keep "$(cat "$DEVCTL_RUN_DIR/target")"

# SWUpdate's folder cannot be made: refused before swupdate starts, and the
# link and the run directory are removed.
fresh_env
mkdir -p "$WORK/state/mkdirbin"
cat > "$WORK/state/mkdirbin/mkdir" <<STUB
#!/bin/sh
case " \$* " in
*" $DEVCTL_RUN_DIR/tmp "*)
	echo "mkdir: cannot create directory" >&2
	exit 1
	;;
esac
exec "$REAL_MKDIR" "\$@"
STUB
chmod +x "$WORK/state/mkdirbin/mkdir"
PATH="$WORK/state/mkdirbin:$PATH"
run_update "$UPDATE"
PATH="$WORK/bin:$ORIG_PATH"
refused "TMPDIR cannot be created"
check_contains "TMPDIR cannot be created: says so" "$ERR" "cannot create $DEVCTL_RUN_DIR/tmp"

# --- Signals: everything this run made is removed, and it says what is true ---

for sig in $SIGNALS; do
	# While swupdate runs; swupdate then completes and switches the environment.
	fresh_env
	echo "kill -$sig \$(cat \"$WORK/state/pid\")" > "$STUB_HOOKS/swupdate"
	run_update "$UPDATE"
	check "SIG$sig during swupdate: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig during swupdate: link and run directory removed (the lock file is kept)" "" "$(leftovers)"
	check_lacks "SIG$sig during swupdate: no Installed line" "$OUT$ERR" "Installed"
	check_contains "SIG$sig during swupdate: says it was interrupted" "$ERR" "interrupted"
	check_contains "SIG$sig during swupdate, update complete: says the next boot tries B" "$ERR" "names slot B on trial"

	# While swupdate runs; swupdate then fails.
	fresh_env
	echo "kill -$sig \$(cat \"$WORK/state/pid\")" > "$STUB_HOOKS/swupdate"
	STUB_SWU_RC=1
	export STUB_SWU_RC
	run_update "$UPDATE"
	check "SIG$sig during a failing swupdate: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig during a failing swupdate: nothing left" "" "$(leftovers)"
	check_contains "SIG$sig during a failing swupdate: says the environment still boots A" "$ERR" "still boots slot A"

	# During the checks, before the link exists.
	fresh_env
	echo "[ \"\$1\" = partition ] && kill -$sig \$(cat \"$WORK/state/pid\")" > "$STUB_HOOKS/devctl-slot"
	run_update "$UPDATE"
	check "SIG$sig during the checks: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig during the checks: swupdate not called" 0 "$(swu_calls)"
	check "SIG$sig during the checks: nothing left" "" "$(leftovers)"
	check_contains "SIG$sig during the checks: says nothing was installed" "$ERR" "nothing was installed"

	# After the link was made, while the target is being checked.
	fresh_env
	mkdir -p "$WORK/state/sigbin"
	cat > "$WORK/state/sigbin/stat" <<STUB
#!/bin/sh
case "\$*" in
*"$DEVCTL_RUN_DIR/target"*) kill -$sig \$(cat "$WORK/state/pid") ;;
esac
exec "$REAL_STAT" "\$@"
STUB
	chmod +x "$WORK/state/sigbin/stat"
	PATH="$WORK/state/sigbin:$PATH"
	run_update "$UPDATE"
	PATH="$WORK/bin:$ORIG_PATH"
	check "SIG$sig while the link is checked: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig while the link is checked: swupdate not called" 0 "$(swu_calls)"
	check "SIG$sig while the link is checked: link and run directory removed (the lock file is kept)" "" "$(leftovers)"
done

# A signal while swupdate runs: what it unpacked into TMPDIR is removed too.
fresh_env
cat > "$STUB_HOOKS/swupdate" <<HOOK
case "\${TMPDIR:-}" in
"$DEVCTL_RUN_DIR"/*) echo desc > "\$TMPDIR/sw-description" ;;
esac
kill -TERM \$(cat "$WORK/state/pid")
HOOK
run_update "$UPDATE"
check "SIGTERM during swupdate, a file in TMPDIR: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "SIGTERM during swupdate, a file in TMPDIR: nothing left" "" "$(leftovers)"

# The clean-up runs once and a second signal does not interrupt it: SIGTERM
# while swupdate runs, then SIGHUP while the clean-up removes the link.
fresh_env
echo "kill -TERM \$(cat \"$WORK/state/pid\")" > "$STUB_HOOKS/swupdate"
mkdir -p "$WORK/state/cleanbin"
cat > "$WORK/state/cleanbin/rm" <<STUB
#!/bin/sh
echo "rm \$*" >> "$WORK/state/clean.log"
case "\$*" in
*"$DEVCTL_RUN_DIR/target"*) kill -HUP \$(cat "$WORK/state/pid") ;;
esac
exec "$REAL_RM" "\$@"
STUB
cat > "$WORK/state/cleanbin/rmdir" <<STUB
#!/bin/sh
echo "rmdir \$*" >> "$WORK/state/clean.log"
exec "$REAL_RMDIR" "\$@"
STUB
chmod +x "$WORK/state/cleanbin/rm" "$WORK/state/cleanbin/rmdir"
PATH="$WORK/state/cleanbin:$PATH"
run_update "$UPDATE"
PATH="$WORK/bin:$ORIG_PATH"
check "two signals: link removed once" 1 "$(grep -c "^rm .*$DEVCTL_RUN_DIR/target" "$WORK/state/clean.log" || true)"
check "two signals: the lock file is never removed" 0 "$(grep -c "^rm .*$DEVCTL_RUN_DIR.lock" "$WORK/state/clean.log" || true)"
check "two signals: run directory removed once" 1 "$(grep -c "^rmdir $DEVCTL_RUN_DIR\$" "$WORK/state/clean.log" || true)"
check "two signals: nothing left" "" "$(leftovers)"
check "two signals: one interrupted message" 1 "$(printf '%s\n' "$ERR" | grep -c interrupted || true)"

# A signal that arrives during the clean-up of a successful run is ignored:
# the clean-up completes and the run reports what it did.
for sig in $SIGNALS; do
	fresh_env
	mkdir -p "$WORK/state/cleanbin"
	cat > "$WORK/state/cleanbin/rm" <<STUB
#!/bin/sh
case "\$*" in
*"$DEVCTL_RUN_DIR/target"*) kill -$sig \$(cat "$WORK/state/pid") ;;
esac
exec "$REAL_RM" "\$@"
STUB
	chmod +x "$WORK/state/cleanbin/rm"
	PATH="$WORK/state/cleanbin:$PATH"
	run_update "$UPDATE"
	PATH="$WORK/bin:$ORIG_PATH"
	check "SIG$sig during the clean-up of a good run: exit 0" 0 "$RC"
	check "SIG$sig during the clean-up of a good run: says Installed" "Installed to slot B. Reboot to try it." "$OUT"
	check "SIG$sig during the clean-up of a good run: link and run directory removed (the lock file is kept)" "" "$(leftovers)"
done

# The lock is released last: it is still held while the clean-up removes the
# link and the run directory, and free once the run has ended.
fresh_env
mkdir -p "$WORK/state/lastbin"
cat > "$WORK/state/lastbin/rmdir" <<STUB
#!/bin/sh
if flock -n "$DEVCTL_RUN_DIR.lock" true; then echo free; else echo held; fi >> "$WORK/state/last.log"
exec "$REAL_RMDIR" "\$@"
STUB
chmod +x "$WORK/state/lastbin/rmdir"
PATH="$WORK/state/lastbin:$PATH"
run_update "$UPDATE"
PATH="$WORK/bin:$ORIG_PATH"
check "lock released last: held while the run directory is removed" held "$(cat "$WORK/state/last.log" 2>/dev/null || echo "rmdir not called")"
check "lock released last: free afterwards" free "$(lock_state)"
check "lock released last: installs" 0 "$RC"

# --- The file the update writes to is the link this script makes ------------

check "sw-description writes both slots to the script's default link" 2 \
	"$(grep -c 'device = "/run/devctl-update/target";' "$SWDESC" || true)"
check "the script's default run directory is /run/devctl-update" 1 \
	"$(grep -c '^RUN_DIR=\${DEVCTL_RUN_DIR:-/run/devctl-update}$' "$SCRIPT" || true)"
check "sw-description offers stable, slot-a and slot-b" "stable slot-a slot-b" \
	"$(grep -oE '^ *(stable|slot-a|slot-b) =' "$SWDESC" | tr -d ' =' | tr '\n' ' ' | sed 's/ $//')"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
