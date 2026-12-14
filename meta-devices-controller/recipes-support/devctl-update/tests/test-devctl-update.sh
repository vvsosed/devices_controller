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
#                it runs, the mode of the run directory and the lock; sources
#                $STUB_HOOKS/swupdate if present; exits with $STUB_SWU_RC
#                (default 0) and, when that is 0, writes the three bootenv
#                variables of the selection it was given into the stub
#                environment, as SWUpdate does (not when STUB_SWU_NO_ENV=1).
# devctl-slot is a stub as well (DEVCTL_SLOT_BIN), answering from STUB_SLOT_*.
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
	echo "lock=$(readlink "$DEVCTL_RUN_DIR.lock" 2>/dev/null || echo none)"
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
	[ -n "${STUB_SLOT_RUNNING:-}" ] || { echo "devctl-slot: no devctl.slot= on the kernel command line" >&2; exit 1; }
	echo "$STUB_SLOT_RUNNING"
	;;
rootdev)
	[ -n "${STUB_SLOT_ROOTDEV:-}" ] || { echo "devctl-slot: no root filesystem" >&2; exit 1; }
	echo "$STUB_SLOT_ROOTDEV"
	;;
partition)
	eval "value=\${STUB_SLOT_PART_${2:-none}:-}"
	[ -n "$value" ] || { echo "devctl-slot: no partition named ${2:-} on the root disk" >&2; exit 1; }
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
	unset STUB_SWU_RC STUB_SWU_NO_ENV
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
leftovers() { ls -A "$WORK/run"; }
lines() { printf '%s' "$1" | grep -c '' || true; }

# refused <description>: the run was refused before anything was installed:
# exit 2, swupdate not called, one line on stderr, nothing on stdout, and
# nothing left next to the run directory.
refused() {
	check "$1: exit status 2" 2 "$RC"
	check "$1: swupdate not called" 0 "$(swu_calls)"
	check "$1: one line on stderr" 1 "$(lines "$ERR")"
	check "$1: nothing on stdout" "" "$OUT"
	check "$1: no run directory, link or lock left" "" "$(leftovers)"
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
check "A to B: the lock named this run while swupdate ran" "lock=$(cat "$WORK/state/pid")" "$(swu_log lock)"
check "A to B: link, run directory and lock gone afterwards" "" "$(leftovers)"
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

fresh_env
env_set upgrade_available 2
run_update "$UPDATE"
refused "upgrade_available neither 0 nor 1"
check_contains "upgrade_available=2: message names the value" "$ERR" "'2'"

fresh_env
touch "$STUB_ENV/.fail-bootcmd"
run_update "$UPDATE"
refused "fw_printenv -n bootcmd fails"

fresh_env
touch "$STUB_ENV/.unreadable"
run_update "$UPDATE"
refused "no saved environment and no default file"

fresh_env
env_unset bootcmd
run_update "$UPDATE"
refused "environment without bootcmd"
check_contains "environment without bootcmd: message names bootcmd" "$ERR" "bootcmd"

fresh_env
env_set bootcmd ""
run_update "$UPDATE"
refused "empty bootcmd"

fresh_env
touch "$STUB_ENV/.fail-upgrade_available"
run_update "$UPDATE"
refused "upgrade_available cannot be read"

fresh_env
unset STUB_SLOT_RUNNING
run_update "$UPDATE"
refused "running slot unknown"

fresh_env
unset STUB_SLOT_PART_rootfs_b
run_update "$UPDATE"
refused "rootfs_b not found on the boot disk"
check_contains "rootfs_b not found: message names it" "$ERR" "rootfs_b"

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

# Device numbers decide, not names: a second node of the root's numbers is
# refused. Making a device node needs root.
if [ "$(id -u)" = 0 ]; then
	fresh_env
	set -- $("$REAL_STAT" -c '%t %T' /dev/zero)
	mknod "$WORK/extra/root-copy" c "$((0x$1))" "$((0x$2))"
	STUB_SLOT_PART_rootfs_b="$WORK/extra/root-copy"
	run_update "$UPDATE"
	refused "a second node with the root's device numbers"
else
	echo "SKIP - a second node with the root's device numbers: needs root for mknod"
fi

# --- swupdate's result ------------------------------------------------------------

fresh_env
STUB_SWU_RC=1
export STUB_SWU_RC
run_update "$UPDATE"
check "swupdate fails: its status is passed through" 1 "$RC"
check "swupdate fails: swupdate called once" 1 "$(swu_calls)"
check "swupdate fails: link, run directory and lock removed" "" "$(leftovers)"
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

# A lock naming a running devctl-update (a stand-in whose command line names
# it). The lock is a symbolic link whose target is the holder's process ID.
fresh_env
sh -c 'trap "kill \$! 2>/dev/null; exit 0" TERM; sleep 30 & wait' devctl-update > /dev/null 2>&1 &
HOLDER=$!
ln -s "$HOLDER" "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock held: exit 2" 2 "$RC"
check "lock held: swupdate not called" 0 "$(swu_calls)"
check_contains "lock held: says another run is going on" "$ERR" "another devctl-update is running (process $HOLDER)"
check "lock held: lock untouched" "$HOLDER" "$(readlink "$DEVCTL_RUN_DIR.lock")"
check "lock held: nothing read from the environment" 0 "$(grep -c '^fw_printenv' "$STUB_LOG" || true)"
check "lock held: devctl-slot not called" 0 "$(grep -c '^devctl-slot' "$STUB_LOG" || true)"
check "lock held: one line on stderr" 1 "$(lines "$ERR")"
kill "$HOLDER" 2>/dev/null || true
wait "$HOLDER" 2>/dev/null || true

# A lock left by a run that was killed: its process is gone.
fresh_env
sh -c 'exit 0' &
DEAD=$!
wait "$DEAD" || true
ln -s "$DEAD" "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "stale lock: exit 2" 2 "$RC"
check "stale lock: swupdate not called" 0 "$(swu_calls)"
check_contains "stale lock: says it is left from an interrupted run" "$ERR" "interrupted"
check_contains "stale lock: says how to clear it" "$ERR" "remove $DEVCTL_RUN_DIR.lock"
check "stale lock: lock untouched" "$DEAD" "$(readlink "$DEVCTL_RUN_DIR.lock")"

# A lock left by a run that was killed, its process number since reused by a
# process that is not devctl-update.
fresh_env
sleep 30 > /dev/null 2>&1 &
OTHER=$!
ln -s "$OTHER" "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock of a reused process number: exit 2" 2 "$RC"
check_contains "lock of a reused process number: says it is left from an interrupted run" "$ERR" "interrupted"
check "lock of a reused process number: lock untouched" "$OTHER" "$(readlink "$DEVCTL_RUN_DIR.lock")"
kill "$OTHER" 2>/dev/null || true
wait "$OTHER" 2>/dev/null || true

# Something else under the lock's name: a directory (ln would make the link
# inside it unless told otherwise) and a regular file.
fresh_env
mkdir "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock name is a directory: exit 2" 2 "$RC"
check "lock name is a directory: swupdate not called" 0 "$(swu_calls)"
check "lock name is a directory: nothing made inside it" "" "$(ls -A "$DEVCTL_RUN_DIR.lock")"
check_contains "lock name is a directory: says so" "$ERR" "not a devctl-update lock"

fresh_env
echo 1 > "$DEVCTL_RUN_DIR.lock"
run_update "$UPDATE"
check "lock name is a file: exit 2" 2 "$RC"
check "lock name is a file: kept" 1 "$(cat "$DEVCTL_RUN_DIR.lock")"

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
i=0
while [ ! -e "$WORK/state/in-swupdate" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
run_update "$UPDATE"
check "second run: exit 2" 2 "$RC"
check_contains "second run: says another run is going on" "$ERR" "another devctl-update is running"
check "second run: swupdate called once, by the first" 1 "$(swu_calls)"
check "second run: the first run's link is still there" "/dev/null" "$(readlink "$DEVCTL_RUN_DIR/target" 2>/dev/null || echo none)"
check "second run: the first run's lock is still there" "$(cat "$WORK/state/pid1")" "$(readlink "$DEVCTL_RUN_DIR.lock" 2>/dev/null || echo none)"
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

# A run directory left by a run that was killed (no lock): replaced.
fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
ln -s /dev/zero "$DEVCTL_RUN_DIR/target"
run_update "$UPDATE"
check "stale run directory: installs" 0 "$RC"
check "stale run directory: the link named rootfs_b's node" "link=/dev/null" "$(swu_log link)"
check "stale run directory: nothing left" "" "$(leftovers)"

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
check "run directory is a link: lock released" "" "$(ls -A "$WORK/run" | grep lock || true)"

fresh_env
mkdir -m 0700 "$DEVCTL_RUN_DIR"
echo keep > "$DEVCTL_RUN_DIR/other"
run_update "$UPDATE"
check "run directory holds another file: exit 2" 2 "$RC"
check "run directory holds another file: swupdate not called" 0 "$(swu_calls)"
check "run directory holds another file: the file is kept" keep "$(cat "$DEVCTL_RUN_DIR/other")"
check "run directory holds another file: lock released" "" "$(ls -A "$WORK/run" | grep lock || true)"

# --- Signals: everything this run made is removed, and it says what is true ---

for sig in $SIGNALS; do
	# While swupdate runs; swupdate then completes and switches the environment.
	fresh_env
	echo "kill -$sig \$(cat \"$WORK/state/pid\")" > "$STUB_HOOKS/swupdate"
	run_update "$UPDATE"
	check "SIG$sig during swupdate: exit non-zero" 1 "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig during swupdate: link, run directory and lock removed" "" "$(leftovers)"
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
	check "SIG$sig while the link is checked: link, run directory and lock removed" "" "$(leftovers)"
done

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
check "two signals: lock removed once" 1 "$(grep -c "^rm .*$DEVCTL_RUN_DIR.lock" "$WORK/state/clean.log" || true)"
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
	check "SIG$sig during the clean-up of a good run: link, run directory and lock removed" "" "$(leftovers)"
done

# The lock is released last: when it is removed, the link and the run
# directory are gone already.
fresh_env
mkdir -p "$WORK/state/lastbin"
cat > "$WORK/state/lastbin/rm" <<STUB
#!/bin/sh
case "\$*" in
*"$DEVCTL_RUN_DIR.lock"*)
	d=0; [ -e "$DEVCTL_RUN_DIR" ] && d=1
	l=0; [ -L "$DEVCTL_RUN_DIR/target" ] && l=1
	echo "dir=\$d link=\$l" >> "$WORK/state/last.log"
	;;
esac
exec "$REAL_RM" "\$@"
STUB
chmod +x "$WORK/state/lastbin/rm"
PATH="$WORK/state/lastbin:$PATH"
run_update "$UPDATE"
PATH="$WORK/bin:$ORIG_PATH"
check "lock released last: run directory and link gone first" "dir=0 link=0" "$(cat "$WORK/state/last.log" 2>/dev/null || echo "lock not removed")"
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
