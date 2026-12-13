#!/bin/sh
# Static checks on devctl-uboot.env, the text file U-Boot builds its whole
# default environment from. Its scripts run only on the board, so this test
# pins what other tasks rely on: the variable names and defaults, the kernel
# command line, and which variables may write the environment to SPI flash.
# It also catches structural slips the board would otherwise find: a value
# that does not parse as shell syntax (hush follows sh for if/for/&&), and a
# "run <name>" whose target is not defined in the file.
# DEVCTL_UBOOT_ENV overrides the file under test.
set -eu

ENV_FILE=${DEVCTL_UBOOT_ENV:-"$(cd "$(dirname "$0")/.." && pwd)/files/orange-pi-zero-plus/devctl-uboot.env"}

# Every name of the environment contract (variables and commands).
CONTRACT_NAMES="devctl_slot upgrade_available bootcount bootlimit
	devctl_fit_addr devctl_img_addr devctl_baud devctl_extra_args
	bootm_size baudrate bootdelay stdin stdout stderr
	devctl_find_disk devctl_try devctl_rollback bootcmd altbootcmd"

# The only variables whose value may save the environment to flash.
SAVEENV_ALLOWED="devctl_rollback"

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

contains() {
	# contains <text> <part>: prints yes or no
	case "$1" in
		*"$2"*) echo yes ;;
		*) echo no ;;
	esac
}

value_of() {
	# value_of <name>: the value of the first line "<name>=..."
	awk -v n="$1" 'index($0, n "=") == 1 { print substr($0, length(n) + 2); exit }' "$ENV_FILE"
}

count_of() {
	# count_of <name>: how many lines define <name>
	awk -v n="$1" 'index($0, n "=") == 1 { c++ } END { print c + 0 }' "$ENV_FILE"
}

words() {
	# words: stdin words, sorted, on one line separated by single spaces
	tr -s ' \t' '\n\n' | sed '/^$/d' | sort | tr '\n' ' ' | sed 's/ $//'
}

names_containing() {
	# names_containing <text>: the names whose value contains <text>, sorted
	awk -v t="$1" '/^[A-Za-z_][A-Za-z0-9_]*=/ {
		i = index($0, "=")
		if (index(substr($0, i + 1), t)) print substr($0, 1, i - 1)
	}' "$ENV_FILE" | words
}

run_targets() {
	# run_targets: every name that a value runs with "run <name>"
	awk '/^[A-Za-z_][A-Za-z0-9_]*=/ {
		v = substr($0, index($0, "=") + 1)
		while (match(v, /(^|[^A-Za-z0-9_])run +[A-Za-z_][A-Za-z0-9_]*/)) {
			m = substr(v, RSTART, RLENGTH)
			sub(/.*run +/, "", m)
			print m
			v = substr(v, RSTART + RLENGTH)
		}
	}' "$ENV_FILE"
}

if [ ! -f "$ENV_FILE" ]; then
	echo "NOT OK - $ENV_FILE not found"
	exit 1
fi

# --- Format: what U-Boot's text environment accepts --------------------------
bad=$(grep -nvE '^$|^#|^[A-Za-z_][A-Za-z0-9_]*=' "$ENV_FILE" || true)
check "every line is blank, a # comment or name=value" "" "$bad"

# --- Every contract name is defined exactly once -----------------------------
for name in $CONTRACT_NAMES; do
	check "$name is defined exactly once" "1" "$(count_of "$name")"
done

# --- Default values ----------------------------------------------------------
check "devctl_slot defaults to A" "A" "$(value_of devctl_slot)"
check "upgrade_available defaults to 0" "0" "$(value_of upgrade_available)"
check "bootcount defaults to 0" "0" "$(value_of bootcount)"
check "bootlimit is 3" "3" "$(value_of bootlimit)"
check "devctl_fit_addr is 0x4B000000" "0x4B000000" "$(value_of devctl_fit_addr)"
check "devctl_img_addr is 0x42000000" "0x42000000" "$(value_of devctl_img_addr)"
check "devctl_baud is 1500000" "1500000" "$(value_of devctl_baud)"
check "devctl_extra_args is empty" "" "$(value_of devctl_extra_args)"
check "bootm_size is 0xa000000" "0xa000000" "$(value_of bootm_size)"
check "baudrate is 115200" "115200" "$(value_of baudrate)"
check "bootdelay is 2" "2" "$(value_of bootdelay)"
for name in stdin stdout stderr; do
	check "$name is serial" "serial" "$(value_of "$name")"
done

# --- No device nodes, no SD card ---------------------------------------------
check "no /dev/ anywhere in the file" "0" "$(grep -c '/dev/' "$ENV_FILE" || true)"
check "no mmc command anywhere in the file" "0" "$(grep -c 'mmc ' "$ENV_FILE" || true)"

# --- Kernel command line and kernel file -------------------------------------
try=$(value_of devctl_try)
for part in 'root=PARTUUID=' 'rootfstype=squashfs' ' ro ' 'rootwait' 'devctl.slot=' '/boot/fitImage'; do
	check "devctl_try contains '$part'" "yes" "$(contains "$try" "$part")"
done

# --- Flash writes of the environment -----------------------------------------
check "saveenv appears only in: $SAVEENV_ALLOWED" \
	"$(echo "$SAVEENV_ALLOWED" | words)" "$(names_containing saveenv)"
check "no variable uses 'env save'" "" "$(names_containing 'env save')"

# --- Rollback after too many trial boots --------------------------------------
check "altbootcmd runs devctl_rollback" "run devctl_rollback" "$(value_of altbootcmd)"

# --- Structure ---------------------------------------------------------------
undefined=""
for target in $(run_targets | words); do
	if [ "$(count_of "$target")" -eq 0 ]; then
		undefined="$undefined $target"
	fi
done
check "every 'run <name>' names a variable defined in the file" "" "${undefined# }"

unparsed=""
while IFS= read -r line; do
	case "$line" in
		'' | '#'*) continue ;;
	esac
	if ! printf '%s\n' "${line#*=}" | sh -n 2>/dev/null; then
		unparsed="$unparsed ${line%%=*}"
	fi
done < "$ENV_FILE"
check "every value parses as shell syntax (sh -n)" "" "${unparsed# }"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
