#!/bin/sh
# Host tests for data-prepare. mkfs.ext4, e2fsck and mount are stubs on PATH
# that log their arguments to STUB_LOG and return STUB_<NAME>_RC. The devices
# are regular files (or, for the unreadable case, a directory).
# Runs under the host /bin/sh; the target shell is BusyBox ash.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/data-prepare"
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

mkdir -p "$WORK/bin"
for tool in mkfs.ext4 e2fsck mount; do
	cat > "$WORK/bin/$tool" <<'EOF2'
#!/bin/sh
echo "$(basename "$0") $*" >> "$STUB_LOG"
name=$(basename "$0" | tr 'a-z.' 'A-Z_')
eval "exit \${STUB_${name}_RC:-0}"
EOF2
	chmod +x "$WORK/bin/$tool"
done
PATH="$WORK/bin:$PATH"
export STUB_LOG="$WORK/log"
MP="$WORK/mnt"

zeros() {
	# zeros <file> <bytes>
	: > "$1"
	dd if=/dev/zero of="$1" bs=1 count=0 seek="$2" 2> /dev/null
}

poke() {
	# poke <file> <offset>: one non-zero byte at that offset
	printf 'x' | dd of="$1" bs=1 seek="$2" conv=notrunc 2> /dev/null
}

run() {
	# run <device> [mountpoint]: sets rc and calls (the stub log, one line each)
	: > "$STUB_LOG"
	rc=0
	sh "$SCRIPT" "$@" > /dev/null 2>&1 || rc=$?
	calls=$(sed 's/ .*//' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//')
}

reset_rc() {
	unset STUB_MKFS_EXT4_RC STUB_E2FSCK_RC STUB_MOUNT_RC
}

DEV="$WORK/dev-file"

reset_rc
zeros "$DEV" 2097152
run "$DEV" "$MP"
check "blank: calls" "mkfs.ext4 mount" "$calls"
check "blank: mkfs arguments" "mkfs.ext4 -q -F -L data $DEV" "$(grep '^mkfs' "$STUB_LOG")"
check "blank: exit" "0" "$rc"

zeros "$DEV" 2097152
poke "$DEV" 1080
run "$DEV" "$MP"
check "existing filesystem: calls" "e2fsck mount" "$calls"
check "existing filesystem: e2fsck arguments" "e2fsck -p $DEV" "$(grep '^e2fsck' "$STUB_LOG")"
check "existing filesystem: exit" "0" "$rc"

STUB_MOUNT_RC=32; export STUB_MOUNT_RC
run "$DEV" "$MP"
unset STUB_MOUNT_RC
check "unmountable: no mkfs" "e2fsck mount" "$calls"
check "unmountable: exit" "1" "$rc"

STUB_E2FSCK_RC=4; export STUB_E2FSCK_RC
run "$DEV" "$MP"
unset STUB_E2FSCK_RC
check "check errors do not decide: exit" "0" "$rc"

zeros "$DEV" 2097152
poke "$DEV" 1048575
run "$DEV" "$MP"
check "late non-zero byte: no mkfs" "e2fsck mount" "$calls"

zeros "$DEV" 2097152
STUB_MKFS_EXT4_RC=1; export STUB_MKFS_EXT4_RC
run "$DEV" "$MP"
unset STUB_MKFS_EXT4_RC
check "format failure: mount not called" "mkfs.ext4" "$calls"
check "format failure: exit" "1" "$rc"

run "$WORK/nosuch" "$MP"
check "missing device: calls" "" "$calls"
check "missing device: exit" "1" "$rc"
run "" "$MP"
check "empty device argument: calls" "" "$calls"
check "empty device argument: exit" "1" "$rc"
run "$DEV" ""
check "empty mountpoint argument: calls" "" "$calls"
check "empty mountpoint argument: exit" "1" "$rc"

# A blank decision needs the whole window to have been read.
zeros "$DEV" 102400
run "$DEV" "$MP"
check "all-zero device shorter than the window: no mkfs" "e2fsck mount" "$calls"
: > "$DEV"
run "$DEV" "$MP"
check "empty file: no mkfs" "e2fsck mount" "$calls"
mkdir -p "$WORK/adir"
run "$WORK/adir" "$MP"
check "unreadable device: no mkfs" "e2fsck mount" "$calls"

# The window size is a seam.
zeros "$DEV" 8192
DEVCTL_BLANK_BYTES=4096; export DEVCTL_BLANK_BYTES
run "$DEV" "$MP"
unset DEVCTL_BLANK_BYTES
check "smaller window: blank is formatted" "mkfs.ext4 mount" "$calls"
poke "$DEV" 4095
DEVCTL_BLANK_BYTES=4096; export DEVCTL_BLANK_BYTES
run "$DEV" "$MP"
unset DEVCTL_BLANK_BYTES
check "smaller window: last byte of the window blocks format" "e2fsck mount" "$calls"
zeros "$DEV" 8192
poke "$DEV" 5000
DEVCTL_BLANK_BYTES=4096; export DEVCTL_BLANK_BYTES
run "$DEV" "$MP"
unset DEVCTL_BLANK_BYTES
check "byte beyond the window is not looked at" "mkfs.ext4 mount" "$calls"

# A read that comes up short partway, with all the bytes it did deliver zero,
# must not be taken for a blank device (the decision comes from one dd run, so
# the wrapper shortens the first and any later call). A dd wrapper on PATH
# halves count= from the STUB_DD_SHORT_FROM-th call on; the real dd then reports the short read
# honestly, as a failing USB transfer would.
REAL_DD=$(command -v dd)
cat > "$WORK/bin/dd" <<EOF2
#!/bin/sh
n=\$(cat "\$STUB_DD_COUNT" 2> /dev/null || echo 0)
n=\$((n + 1))
echo "\$n" > "\$STUB_DD_COUNT"
if [ "\$n" -ge "\$STUB_DD_SHORT_FROM" ]; then
	args=
	for a in "\$@"; do
		case "\$a" in
			count=*) a=count=\$((\${a#count=} / 2)) ;;
		esac
		args="\$args \$a"
	done
	# shellcheck disable=SC2086
	exec $REAL_DD \$args
fi
exec $REAL_DD "\$@"
EOF2
chmod +x "$WORK/bin/dd"
export STUB_DD_COUNT="$WORK/dd-count"

zeros "$DEV" 2097152
for from in 1; do
	: > "$STUB_DD_COUNT"
	STUB_DD_SHORT_FROM=$from; export STUB_DD_SHORT_FROM
	run "$DEV" "$MP"
	check "read short from the dd call number $from: no mkfs" "e2fsck mount" "$calls"
done
unset STUB_DD_SHORT_FROM
STUB_DD_SHORT_FROM=99; export STUB_DD_SHORT_FROM
run "$DEV" "$MP"
check "dd wrapper that never shortens: blank is formatted" "mkfs.ext4 mount" "$calls"
unset STUB_DD_SHORT_FROM

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
