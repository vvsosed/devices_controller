#!/bin/sh
# Static checks on devctl-uboot.env, the text file U-Boot builds its whole
# default environment from. Its scripts run only on the board, so this test
# pins what other tasks rely on: the variable names and defaults, the kernel
# command line, which variables may write the environment or the SPI flash,
# that nothing the boot runs writes a disk or the flash, and that the
# provisioning commands check what they received before they write anything.
# It also catches structural slips the board would otherwise find: a value
# that does not parse as shell syntax (hush follows sh for if/for/&&), and a
# "run <name>" whose target is not defined in the file.
# What the commands do is tested by test-uboot-env-flow.sh.
# DEVCTL_UBOOT_ENV overrides the file under test.
set -eu

ENV_FILE=${DEVCTL_UBOOT_ENV:-"$(cd "$(dirname "$0")/.." && pwd)/files/orange-pi-zero-plus/devctl-uboot.env"}

# Every name of the environment contract (variables and commands).
CONTRACT_NAMES="devctl_slot upgrade_available bootcount bootlimit
	devctl_fit_addr devctl_img_addr devctl_baud devctl_extra_args
	bootm_size baudrate bootdelay stdin stdout stderr
	devctl_find_disk devctl_try devctl_rollback bootcmd altbootcmd
	devctl_gpt devctl_image devctl_zero_addr devctl_prov_check
	devctl_prov_confirm devctl_prov_write provision_ssd provision_ssd_net
	devctl_flash_uboot"

# The only variables whose value may save the environment to flash.
SAVEENV_ALLOWED="devctl_rollback devctl_prov_write"

# The only variable whose value may write the SPI flash (the U-Boot area).
SF_WRITE_ALLOWED="devctl_flash_uboot"

# Commands that write a disk or the flash. None of them may be reachable from
# bootcmd or altbootcmd; of the environment saves, only devctl_rollback is.
WRITE_COMMANDS="sf write|sf erase|sf update|env erase|gpt write|usb write"
SAVEENV_ON_BOOT="devctl_rollback"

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

run_targets_of() {
	# run_targets_of <name>: every name that the value of <name> runs, one per
	# line. "run a b && x" runs a and b; the list ends at a word that is not
	# a name, or after a name that ends in ";". With no argument: every name
	# that any value runs.
	awk -v only="${1-}" '/^[A-Za-z_][A-Za-z0-9_]*=/ {
		i = index($0, "=")
		if (only != "" && substr($0, 1, i - 1) != only) next
		n = split(substr($0, i + 1), w, /[ \t]+/)
		for (k = 1; k <= n; k++) {
			if (w[k] != "run") continue
			for (j = k + 1; j <= n; j++) {
				t = w[j]
				last = sub(/;$/, "", t)
				if (t !~ /^[A-Za-z_][A-Za-z0-9_]*$/) break
				print t
				if (last) break
			}
		}
	}' "$ENV_FILE"
}

run_targets() {
	# run_targets: every name that a value runs with "run <name>..."
	run_targets_of
}

reachable_from() {
	# reachable_from <name>...: the given names and every name they run,
	# directly or through others, sorted
	seen=" "
	todo="$*"
	while :; do
		# shellcheck disable=SC2086 # todo is a list of names
		set -- $todo
		[ $# -gt 0 ] || break
		cur=$1
		shift
		todo="$*"
		case "$seen" in
			*" $cur "*) continue ;;
		esac
		seen="$seen$cur "
		todo="$todo $(run_targets_of "$cur" | tr '\n' ' ')"
	done
	echo "$seen" | words
}

in_order() {
	# in_order <text> <part>...: prints yes if every part occurs in <text>,
	# each one after the one before it; otherwise says which part did not
	rest=$1
	shift
	for part in "$@"; do
		case "$rest" in
			*"$part"*) rest=${rest#*"$part"} ;;
			*)
				echo "no: '$part' missing or out of order"
				return
				;;
		esac
	done
	echo yes
}

only_in() {
	# only_in <allowed names> <names>: the names that are not allowed, sorted
	for name in $2; do
		case " $1 " in
			*" $name "*) ;;
			*) echo "$name" ;;
		esac
	done | words
}

if [ ! -f "$ENV_FILE" ]; then
	echo "NOT OK - $ENV_FILE not found"
	exit 1
fi

# --- Format: what U-Boot's text environment accepts --------------------------
bad=$(grep -nvE '^$|^#|^[A-Za-z_][A-Za-z0-9_]*=' "$ENV_FILE" || true)
check "every line is blank, a # comment or name=value" "" "$bad"
# The build joins a line that ends in a backslash with the next one.
bad=$(grep -n '\\$' "$ENV_FILE" || true)
check "no line ends in a backslash" "" "$bad"
# test-uboot-env-flow.sh takes any single quote in a command's words to have
# come from a variable, which holds only while the file's text has none.
bad=$(awk -v q="'" '!/^#/ && index($0, q) { print NR }' "$ENV_FILE" | tr '\n' ' ' | sed 's/ $//')
check "no value contains a single quote" "" "$bad"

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
check "devctl_gpt is the SSD layout" \
	"name=rootfs_a,start=1MiB,size=3GiB;name=rootfs_b,size=3GiB;name=data,size=-" "$(value_of devctl_gpt)"
check "devctl_image is the SquashFS file name" \
	"devices-controller-image-orange-pi-zero-plus.squashfs" "$(value_of devctl_image)"
check "devctl_zero_addr is 0x40000000" "0x40000000" "$(value_of devctl_zero_addr)"

# The 16 MiB that devctl_prov_write zero-fills must end at or below the
# address where the image is received, so it can never overlap the image.
# (That the buffer's own DRAM is free is not checked here: it holds because
# TF-A's sun50i_a64 platform keeps BL31 in SRAM A2; see the file's comment.)
zero_addr=$(value_of devctl_zero_addr)
img_addr=$(value_of devctl_img_addr)
below=no
if printf '%s\n%s\n' "$zero_addr" "$img_addr" | grep -qvE '^0x[0-9A-Fa-f]+$'; then
	below="no: not both 0x<hex>"
elif [ $((zero_addr + 0x1000000)) -le $((img_addr)) ]; then
	below=yes
fi
check "the 16 MiB zero buffer ends at or below devctl_img_addr" "yes" "$below"

# --- No device nodes, no SD card ---------------------------------------------
check "no /dev/ anywhere in the file" "0" "$(grep -c '/dev/' "$ENV_FILE" || true)"
check "no mmc command anywhere in the file" "0" "$(grep -c 'mmc ' "$ENV_FILE" || true)"

# --- Kernel command line and kernel file -------------------------------------
try=$(value_of devctl_try)
for part in 'root=PARTUUID=' 'rootfstype=squashfs' ' ro ' 'rootwait' 'devctl.slot=' '/boot/fitImage'; do
	check "devctl_try contains '$part'" "yes" "$(contains "$try" "$part")"
done

# --- Flash writes of the environment and of U-Boot ---------------------------
check "saveenv appears only in: $SAVEENV_ALLOWED" \
	"$(echo "$SAVEENV_ALLOWED" | words)" "$(names_containing saveenv)"
check "no variable uses 'env save'" "" "$(names_containing 'env save')"
for cmd in 'sf update' 'sf write' 'sf erase'; do
	check "'$cmd' appears in no variable but: $SF_WRITE_ALLOWED" "" \
		"$(only_in "$SF_WRITE_ALLOWED" "$(names_containing "$cmd")")"
done

# --- Nothing the boot runs writes a disk or the flash ------------------------
on_boot=$(reachable_from bootcmd altbootcmd)
writers=""
for name in $on_boot; do
	if value_of "$name" | grep -qE "$WRITE_COMMANDS"; then
		writers="$writers $name"
	fi
done
check "no variable reachable from bootcmd or altbootcmd uses $WRITE_COMMANDS" "" "${writers# }"
savers=""
for name in $on_boot; do
	case "$(value_of "$name")" in
		*saveenv*) savers="$savers $name" ;;
	esac
done
check "of the variables reachable from bootcmd or altbootcmd, only $SAVEENV_ON_BOOT saves" \
	"$SAVEENV_ON_BOOT" "${savers# }"

# --- Provisioning: verify what was received before writing anything ---------
prov_write=$(value_of devctl_prov_write)
check "devctl_prov_write: SquashFS magic 73717368, then gpt write, then usb write" "yes" \
	"$(in_order "$prov_write" 73717368 'gpt write' 'usb write')"
check "devctl_prov_write: the 3 GiB size check (0xc0000000) comes before gpt write" "yes" \
	"$(in_order "$prov_write" 0xc0000000 'gpt write')"
check "devctl_prov_write ends with '&& saveenv': it saves only after every step succeeded" "yes" \
	"$(case "$prov_write" in *'&& saveenv') echo yes ;; *) echo no ;; esac)"
check "provision_ssd: check, confirm, loady, write" "yes" \
	"$(in_order "$(value_of provision_ssd)" \
		devctl_prov_check devctl_prov_confirm loady devctl_prov_write)"
check "provision_ssd_net: check, confirm, tftpboot, write" "yes" \
	"$(in_order "$(value_of provision_ssd_net)" \
		devctl_prov_check devctl_prov_confirm tftpboot devctl_prov_write)"
flash_uboot=$(value_of devctl_flash_uboot)
check "devctl_flash_uboot: the eGON signature check (4E4F4765) comes before sf update" "yes" \
	"$(in_order "$flash_uboot" 4E4F4765 'sf update')"
check "devctl_flash_uboot: the size check (180000) comes before sf update" "yes" \
	"$(in_order "$flash_uboot" 180000 'sf update')"

# The checks read the first 8 bytes of the download buffer, and a transfer
# writes only the bytes it receives. So every receive directly follows a
# clear of those bytes: a short file, or a receive that did not run, is then
# judged on zeros and not on a file received earlier.
# shellcheck disable=SC2016 # U-Boot text, not expanded here
CLEAR='mw.l ${devctl_img_addr} 0 2 && '
uncleared=$(awk -v clear="$CLEAR" '
	function count(s, t,   c, p) {
		c = 0
		while ((p = index(s, t)) > 0) { c++; s = substr(s, p + length(t)) }
		return c
	}
	/^[A-Za-z_][A-Za-z0-9_]*=/ {
		i = index($0, "=")
		v = substr($0, i + 1)
		n = count(v, "loady ") + count(v, "tftpboot ")
		m = count(v, clear "loady ${devctl_img_addr} ") + count(v, clear "tftpboot ${devctl_img_addr} ")
		if (n != m) print substr($0, 1, i - 1)
	}' "$ENV_FILE" | words)
check "every loady and tftpboot directly follows '$CLEAR'" "" "$uncleared"
check "the receives are in provision_ssd, provision_ssd_net and devctl_flash_uboot" \
	"devctl_flash_uboot provision_ssd provision_ssd_net" \
	"$(echo "$(names_containing 'loady ') $(names_containing 'tftpboot ')" | words)"

# --- Values a person types: a test that cannot be parsed is a refusal --------
# hush runs a command that expands a variable by rebuilding it as text, each
# quoted word put in '...' and the value inserted as typed, and parsing that
# again (cli_hush.c run_pipe_real, make_string). A value with an odd number of
# single quotes, such as don't, leaves a quote open: "syntax error", the test
# does not run, and it reports the status of the command before it. So every
# test of a typed value directly follows a command that fails.
TYPED_VALUES="devctl_confirm serverip"
# shellcheck disable=SC2016 # U-Boot text, not expanded here
check "devctl_prov_confirm: false directly before the test of the answer" "yes" \
	"$(contains "$(value_of devctl_prov_confirm)" 'false; if test "${devctl_confirm}" = ERASE;')"
# shellcheck disable=SC2016 # U-Boot text, not expanded here
check "devctl_need_serverip: false directly before the test of serverip" "yes" \
	"$(contains "$(value_of devctl_need_serverip)" 'false; if test -n "${serverip}";')"
unguarded=$(awk -v vars="$TYPED_VALUES" '
	BEGIN { nv = split(vars, v, " ") }
	/^[A-Za-z_][A-Za-z0-9_]*=/ {
		i = index($0, "=")
		rest = substr($0, i + 1)
		before = ""
		while ((p = index(rest, "if ")) > 0) {
			before = before substr(rest, 1, p - 1)
			rest = substr(rest, p + 3)
			e = index(rest, "; then")
			cond = e ? substr(rest, 1, e - 1) : rest
			for (k = 1; k <= nv; k++)
				if (index(cond, "${" v[k] "}") && before !~ /false; $/) {
					print substr($0, 1, i - 1)
					break
				}
			before = before "if "
		}
	}' "$ENV_FILE" | words)
check "every if that tests $TYPED_VALUES directly follows 'false;'" "" "$unguarded"
# serverip is also expanded outside a test, unquoted, in provision_ssd_net.
# hush parses a quoted argument's value again inside single quotes and an
# unquoted one as it is, so the test refuses a value whose single quotes do
# not pair, and it must come first so that such a value is refused before
# serverip is used. It does not catch every value the unquoted use cannot
# parse (a single quote with a backslash before it): see the comment above
# provision_ssd_net in the environment file.
# shellcheck disable=SC2016 # U-Boot text, not expanded here
check "provision_ssd_net: devctl_need_serverip runs before serverip is used" "yes" \
	"$(in_order "$(value_of provision_ssd_net)" devctl_need_serverip '${serverip}')"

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

# In hush an if without else whose condition fails returns that failure, in
# sh it returns 0. test-uboot-env-flow.sh runs the values under sh, so it
# matches the board only while every if has an else.
no_else=$(awk '/^[A-Za-z_][A-Za-z0-9_]*=/ {
	i = index($0, "=")
	n = split(substr($0, i + 1), w, /[ \t;]+/)
	ifs = 0
	elses = 0
	for (k = 1; k <= n; k++) {
		if (w[k] == "if") ifs++
		if (w[k] == "else") elses++
	}
	if (ifs != elses) print substr($0, 1, i - 1)
}' "$ENV_FILE" | words)
check "every if has an else" "" "$no_else"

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
