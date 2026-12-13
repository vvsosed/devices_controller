#!/bin/sh
# Host tests for devctl-slot on a fake sysfs tree: disk sda (sda1 rootfs_a,
# sda2 rootfs_b, sda3 data, major:minor 8:1..8:3) and disk sdb with the same
# three names (8:17..8:19). No board needed; runs under the host /bin/sh.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/devctl-slot"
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

export DEVCTL_SYS="$WORK/sys"
export DEVCTL_DEV="$WORK/dev"
export DEVCTL_CMDLINE="$WORK/cmdline"
export DEVCTL_MOUNTINFO="$WORK/mountinfo"

# add_part <disk> <name> <major:minor> <gpt name>
add_part() {
	d="$DEVCTL_SYS/devices/usb/block/$1/$2"
	mkdir -p "$d"
	printf 'MAJOR=%s\nMINOR=%s\nDEVNAME=%s\nDEVTYPE=partition\nPARTN=1\nPARTNAME=%s\n' \
		"${3%:*}" "${3#*:}" "$2" "$4" > "$d/uevent"
	mkdir -p "$DEVCTL_SYS/dev/block"
	ln -s "../../devices/usb/block/$1/$2" "$DEVCTL_SYS/dev/block/$3"
}

for disk in sda:8:0 sdb:8:16; do
	name=${disk%%:*}
	base=${disk#*:}
	major=${base%:*}
	minor=${base#*:}
	mkdir -p "$DEVCTL_SYS/devices/usb/block/$name/power"
	printf 'DEVNAME=%s\nDEVTYPE=disk\n' "$name" > "$DEVCTL_SYS/devices/usb/block/$name/uevent"
	add_part "$name" "${name}1" "$major:$((minor + 1))" rootfs_a
	add_part "$name" "${name}2" "$major:$((minor + 2))" rootfs_b
	add_part "$name" "${name}3" "$major:$((minor + 3))" data
done

# sdd: a disk with rootfs_a and rootfs_b only; the name data exists only on
# the other disks.
mkdir -p "$DEVCTL_SYS/devices/usb/block/sdd"
printf 'DEVNAME=sdd\nDEVTYPE=disk\n' > "$DEVCTL_SYS/devices/usb/block/sdd/uevent"
add_part sdd sdd1 8:49 rootfs_a
add_part sdd sdd2 8:50 rootfs_b

# sdc: a disk node whose uevent carries a PARTNAME (not real, but it is what a
# walk from a whole-disk root would wrongly pick up from the block directory).
mkdir -p "$DEVCTL_SYS/devices/usb/block/sdc"
printf 'DEVNAME=sdc\nDEVTYPE=disk\nPARTNAME=data\n' > "$DEVCTL_SYS/devices/usb/block/sdc/uevent"
ln -s ../../devices/usb/block/sda "$DEVCTL_SYS/dev/block/8:0"

set_root() {
	# set_root <major:minor>: mountinfo with a bogus first / and the real one
	printf '1 0 0:1 / / rw - rootfs rootfs rw\n22 1 %s / / ro,relatime shared:1 - squashfs /dev/root ro\n30 22 0:6 / /dev rw - devtmpfs dev rw\n' "$1" > "$DEVCTL_MOUNTINFO"
}

run() {
	# run <args>: sets out, err-less rc
	rc=0
	out=$(sh "$SCRIPT" "$@" 2> /dev/null) || rc=$?
}

echo 'quiet root=PARTUUID=1234 ro rootwait devctl.slot=A console=ttyS0' > "$DEVCTL_CMDLINE"
run running
check "running A: output" "A" "$out"
check "running A: exit" "0" "$rc"

echo 'devctl.slot=B' > "$DEVCTL_CMDLINE"
run running
check "running B: output" "B" "$out"
check "running B: exit" "0" "$rc"

echo 'quiet ro rootwait' > "$DEVCTL_CMDLINE"
run running
check "running absent: output" "" "$out"
check "running absent: exit" "1" "$rc"

echo 'devctl.slot=C' > "$DEVCTL_CMDLINE"
run running
check "running invalid: output" "" "$out"
check "running invalid: exit" "1" "$rc"

echo 'xdevctl.slot=B' > "$DEVCTL_CMDLINE"
run running
check "running exact token: exit" "1" "$rc"
run other
check "other with a wrong token: exit" "1" "$rc"

echo 'devctl.slot=A' > "$DEVCTL_CMDLINE"
run other
check "other of A: output" "B" "$out"
echo 'devctl.slot=B' > "$DEVCTL_CMDLINE"
run other
check "other of B: output" "A" "$out"

set_root 8:17
run rootdev
check "rootdev on the second disk" "$DEVCTL_DEV/sdb1" "$out"

set_root 8:1
run partition data
check "partition, first disk: output" "$DEVCTL_DEV/sda3" "$out"
check "partition, first disk: exit" "0" "$rc"

set_root 8:18
run partition rootfs_a
check "partition, second disk: never the first disk" "$DEVCTL_DEV/sdb1" "$out"

run partition nosuch
check "partition missing: output" "" "$out"
check "partition missing: exit" "1" "$rc"

run partition
check "partition without a name: exit" "1" "$rc"

set_root 9:9
run rootdev
check "root not in sysfs, rootdev: exit" "1" "$rc"
run partition data
check "root not in sysfs, partition: output" "" "$out"
check "root not in sysfs, partition: exit" "1" "$rc"

set_root 8:50
run partition data
check "name only on the other disk: output" "" "$out"
check "name only on the other disk: exit" "1" "$rc"
run partition rootfs_a
check "root disk lacking data still finds its own rootfs_a" "$DEVCTL_DEV/sdd1" "$out"

set_root 8:0
run partition data
check "root is a whole disk: output" "" "$out"
check "root is a whole disk: exit" "1" "$rc"

run bogus
check "unknown command: exit" "1" "$rc"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
