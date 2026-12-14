#!/bin/sh
# Host tests for devctl-preinit.sh.in, the pre-init that runs as PID 1 before
# systemd. A PID 1 that exits panics the kernel, so every case checks that the
# script ends by starting the init, whatever failed before.
#
# The template is rendered as oe-core's overlayfs-etc class renders it, with
# Python str.format, here given only the two placeholders the template may
# use (any other placeholder fails the rendering). The init is a stub in the
# work directory. Then the lines that set PATH, LIBEXEC and CONSOLE are
# pointed at the work directory: mount, umount and mkdir are stubs on that
# PATH that log their arguments to STUB_LOG and fail when their arguments
# match the glob in STUB_<NAME>_FAIL; devctl-slot and data-prepare are stubs
# in the LIBEXEC directory; the console is a file. A command missing from
# that PATH is "not found", as on a board that lacks it.
# Runs under the host /bin/sh; the target shell is BusyBox ash. PREINIT_SHELL
# (default sh) is the command that runs the pre-init, for example a BusyBox
# under qemu user mode: PREINIT_SHELL="qemu-aarch64 -L <root> <root>/usr/bin/busybox sh".
set -eu

PREINIT_SHELL=${PREINIT_SHELL:-sh}

LAYER="$(cd "$(dirname "$0")/../.." && pwd)"
TEMPLATE="$LAYER/files/devctl-preinit.sh.in"
SERVICE="$LAYER/recipes-core/devctl-storage/files/devctl-data-degraded.service"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

MSG="DEVCTL: /data is not available - DEGRADED BOOT: nothing persists, SSH is off. Recover from this console."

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

# --- Render the template -------------------------------------------------------
PREINIT="$WORK/preinit"
if ! python3 -B - "$TEMPLATE" "$PREINIT" "$WORK/init.orig" /data << 'EOF'; then
import sys
template, out, init, mountpoint = sys.argv[1:5]
with open(template, encoding='utf-8') as f:
    text = f.read()
with open(out, 'w', encoding='utf-8') as f:
    f.write(text.format(SBIN_INIT_NAME=init, OVERLAYFS_ETC_MOUNT_POINT=mountpoint))
EOF
	echo "NOT OK - $TEMPLATE does not render with str.format and the two placeholders"
	exit 1
fi

check "second line is the marker" "# devctl-preinit" "$(sed -n 2p "$PREINIT")"
check "last command starts the init with the kernel's arguments" \
	"exec $WORK/init.orig \"\$@\"" \
	"$(grep -v '^[[:space:]]*#' "$PREINIT" | sed '/^[[:space:]]*$/d' | tail -n 1)"
check "no set -e or set -u" "" "$(grep -nE '^[[:space:]]*set[[:space:]]+-[a-z]*[eu]' "$PREINIT" || true)"

point() {
	# point <variable> <value>: replace the line that sets <variable>
	if ! grep -q "^$1=" "$PREINIT"; then
		echo "NOT OK - the pre-init has no line starting with $1="
		exit 1
	fi
	sed -i "s|^$1=.*|$1=$2|" "$PREINIT"
}
point PATH "$WORK/bin"
point LIBEXEC "$WORK/libexec"
point CONSOLE "$WORK/console"

# --- Stubs ---------------------------------------------------------------------
# They run with the pre-init's PATH, which holds only stubs: shell builtins only.
stub() {
	# stub <directory> <name> <body>
	mkdir -p "$1"
	upper=$(echo "$2" | tr 'a-z.-' 'A-Z__')
	cat > "$1/$2" << EOF
#!/bin/sh
echo "$2 \$*" >> "\$STUB_LOG"
$3
if [ -n "\${STUB_${upper}_FAIL-}" ]; then
	case "\$*" in
	\$STUB_${upper}_FAIL) exit 1 ;;
	esac
fi
exit 0
EOF
	chmod +x "$1/$2"
}

make_stubs() {
	rm -rf "$WORK/bin" "$WORK/libexec"
	for tool in mount umount mkdir; do
		stub "$WORK/bin" "$tool" ""
	done
	stub "$WORK/libexec" devctl-slot \
		'[ -n "${STUB_DEVCTL_SLOT_FAIL-}" ] || echo /dev/sdz3'
	stub "$WORK/libexec" data-prepare ""
	cat > "$WORK/init.orig" << 'EOF'
#!/bin/sh
echo "init $*" >> "$STUB_LOG"
exit 0
EOF
	chmod +x "$WORK/init.orig"
}

export STUB_LOG="$WORK/log"

run() {
	# run [argument...]: runs the pre-init; sets rc, log (all calls), calls
	# (command names), last (the last call) and console
	: > "$STUB_LOG"
	rm -f "$WORK/console"
	rc=0
	# shellcheck disable=SC2086 # PREINIT_SHELL may be a command with arguments
	$PREINIT_SHELL "$PREINIT" "$@" > "$WORK/output" 2>&1 || rc=$?
	log=$(cat "$STUB_LOG")
	calls=$(sed 's/ .*//' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//')
	last=$(tail -n 1 "$STUB_LOG")
	console=$(cat "$WORK/console" 2> /dev/null || true)
}

reset() {
	unset STUB_MOUNT_FAIL STUB_UMOUNT_FAIL STUB_MKDIR_FAIL \
		STUB_DEVCTL_SLOT_FAIL STUB_DATA_PREPARE_FAIL
	make_stubs
}

OVERLAY="mount -n -t overlay -o upperdir=/data/overlay-etc/upper -o lowerdir=/etc -o workdir=/data/overlay-etc/work -o index=off,xino=off,redirect_dir=off,metacopy=off /data/overlay-etc/upper /etc"

# --- /data works ---------------------------------------------------------------
reset
run
check "data works: every call, in order" "mount -t proc proc /proc
mount -t sysfs sysfs /sys
devctl-slot partition data
data-prepare /dev/sdz3 /data
mkdir -p /data/overlay-etc/upper /data/overlay-etc/work
$OVERLAY
umount /sys
umount /proc
init " "$log"
check "data works: no message on the console" "" "$console"
check "data works: exit status is the init's" "0" "$rc"

run splash single
check "kernel arguments reach the init" "init splash single" "$last"

# --- /data does not work: degraded, and the init still starts --------------------
degraded() {
	# degraded <case> <expected command names>
	check "$1: calls" "$2" "$calls"
	check "$1: degraded message on the console" "$MSG" "$console"
	check "$1: the init starts last" "init " "$last"
	check "$1: exit status is the init's" "0" "$rc"
}

reset
STUB_DEVCTL_SLOT_FAIL=1; export STUB_DEVCTL_SLOT_FAIL
STUB_DATA_PREPARE_FAIL=' /data'; export STUB_DATA_PREPARE_FAIL
run
degraded "no data partition found" \
	"mount mount devctl-slot data-prepare umount umount init"
check "no data partition found: data-prepare gets an empty device" \
	"data-prepare  /data" "$(grep '^data-prepare' "$STUB_LOG")"

reset
STUB_DATA_PREPARE_FAIL='*'; export STUB_DATA_PREPARE_FAIL
run
degraded "data-prepare fails" \
	"mount mount devctl-slot data-prepare umount umount init"

reset
STUB_MKDIR_FAIL='*'; export STUB_MKDIR_FAIL
run
degraded "overlay directories cannot be made: /data is unmounted" \
	"mount mount devctl-slot data-prepare mkdir umount umount umount init"
check "overlay directories cannot be made: unmount order" "umount /data
umount /sys
umount /proc" "$(grep '^umount' "$STUB_LOG")"

reset
STUB_MOUNT_FAIL='*overlay*'; export STUB_MOUNT_FAIL
run
degraded "overlay mount fails: /data is unmounted" \
	"mount mount devctl-slot data-prepare mkdir mount umount umount umount init"
check "overlay mount fails: unmount order" "umount /data
umount /sys
umount /proc" "$(grep '^umount' "$STUB_LOG")"

reset
STUB_MOUNT_FAIL='*overlay*'; export STUB_MOUNT_FAIL
STUB_UMOUNT_FAIL='/data'; export STUB_UMOUNT_FAIL
run
degraded "overlay mount fails, /data busy: lazy unmount" \
	"mount mount devctl-slot data-prepare mkdir mount umount umount umount umount init"
check "overlay mount fails, /data busy: unmount order" "umount /data
umount -l /data
umount /sys
umount /proc" "$(grep '^umount' "$STUB_LOG")"

# --- Failures that must not stop the init ----------------------------------------
reset
STUB_MOUNT_FAIL='-t proc *'; export STUB_MOUNT_FAIL
STUB_DATA_PREPARE_FAIL='*'; export STUB_DATA_PREPARE_FAIL
run
degraded "/proc cannot be mounted" \
	"mount mount devctl-slot data-prepare umount umount init"

reset
STUB_UMOUNT_FAIL='*'; export STUB_UMOUNT_FAIL
run
check "unmounts fail: the init starts last" "init " "$last"
check "unmounts fail: no degraded message (data works)" "" "$console"
check "unmounts fail: exit status is the init's" "0" "$rc"

reset
rm -f "$WORK/libexec/devctl-slot" "$WORK/libexec/data-prepare"
run
degraded "slot and data scripts missing" "mount mount umount umount init"

reset
rm -f "$WORK/bin/mount" "$WORK/bin/umount" "$WORK/bin/mkdir"
run
degraded "mount, umount and mkdir missing" "devctl-slot data-prepare init"

reset
rm -rf "$WORK/bin" "$WORK/libexec"
run
degraded "no commands at all" "init"

reset
point CONSOLE "$WORK/no-such-dir/console"
STUB_DATA_PREPARE_FAIL='*'; export STUB_DATA_PREPARE_FAIL
run
check "console cannot be opened: the init starts last" "init " "$last"
check "console cannot be opened: exit status is the init's" "0" "$rc"
point CONSOLE "$WORK/console"

# --- The service prints the same message -----------------------------------------
check "devctl-data-degraded.service prints the same message" "1" \
	"$(grep -cF "$MSG" "$SERVICE" 2> /dev/null || true)"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
