#!/bin/sh
# Behavioural test of devctl-uboot.env: runs its commands (bootcmd,
# altbootcmd, provision_ssd, provision_ssd_net, devctl_flash_uboot) on a model
# of U-Boot and checks, scenario by scenario, what they load, boot and write.
#
# This is a model of the logic under POSIX sh, not U-Boot. The file's values
# are loaded as shell variables and run with eval; every U-Boot command they
# call is a shell function (a stub) that logs the call and answers as the
# scenario says. U-Boot's hush parser differs from sh. Where the difference
# matters here, the model covers it as follows:
# - An "if" without "else" whose condition fails returns that failure in hush
#   and 0 in sh. Not modelled: test-uboot-env.sh checks that every if has an
#   else.
# - hush expands a variable by rebuilding the command as text and parsing it
#   again. A value with an odd number of single quotes leaves one open: hush
#   prints "syntax error", does not run the command, and reports the status
#   of the command before it. Modelled (see "Re-parsing" below). Other
#   characters that mean something to the parser (", \, #) in a variable's
#   value, and an even number of single quotes, are not modelled.
# A passing model therefore does not prove that the board behaves the same;
# the bench runbook is the real check. Where U-Boot behaviour matters to the
# logic, the stubs follow the U-Boot v2026.01 source (the files are named at
# each stub).
#
# Inside the model PATH is an empty directory, so a U-Boot command without a
# stub fails as "not found"; every scenario checks that none did.
# DEVCTL_UBOOT_ENV overrides the file under test.
set -eu

ENV_FILE=${DEVCTL_UBOOT_ENV:-"$(cd "$(dirname "$0")/.." && pwd)/files/orange-pi-zero-plus/devctl-uboot.env"}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
LOG=$WORK/calls.log          # one line per U-Boot command call, in order
OUT=$WORK/console.out        # what the commands printed
MODEL_ERRORS=$WORK/model-errors
mkdir "$WORK/no-commands"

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

if [ ! -f "$ENV_FILE" ]; then
	echo "NOT OK - $ENV_FILE not found"
	exit 1
fi

# =============================================================================
# The model: everything up to "Scenarios" runs inside the model's subshell.
# The model's own names start with "_" or are in capitals; the environment's
# names are lower case.
# =============================================================================

# --- Helpers -----------------------------------------------------------------

leading() {
	# leading <text> <pattern>: the longest start of <text> whose characters
	# each match the case pattern <pattern>
	_l_rest=$1
	_l_out=
	while [ -n "$_l_rest" ]; do
		_l_c=${_l_rest%"${_l_rest#?}"}
		# shellcheck disable=SC2254 # $2 is a pattern on purpose
		case $_l_c in
			$2) _l_out=$_l_out$_l_c ;;
			*) break ;;
		esac
		_l_rest=${_l_rest#?}
	done
	printf '%s' "$_l_out"
}

first_chars() {
	# first_chars <text> <n>: the first <n> characters of <text>
	_f_rest=$1
	_f_out=
	_f_n=$2
	while [ "$_f_n" -gt 0 ] && [ -n "$_f_rest" ]; do
		_f_out=$_f_out${_f_rest%"${_f_rest#?}"}
		_f_rest=${_f_rest#?}
		_f_n=$((_f_n - 1))
	done
	printf '%s' "$_f_out"
}

hextoul() {
	# lib/strto.c hextoul(): an optional 0x, then hex digits up to the first
	# other character; no digits give 0. Prints the value in decimal.
	_h=$(leading "${1#0[xX]}" '[0-9A-Fa-f]')
	echo $((0x${_h:-0}))
}

dectoul() {
	# lib/strto.c dectoul(): decimal digits up to the first other character
	_h=$(leading "$1" '[0-9]')
	echo $((${_h:-0}))
}

strtol0() {
	# lib/strto.c simple_strtol(s, NULL, 0), as cmd/test.c compares numbers:
	# 0x means hex, a leading 0 octal, anything else decimal; "0x" alone is 0
	_s=$1
	_sign=
	case $_s in -*) _sign=- _s=${_s#-} ;; esac
	case $_s in
		0[xX]*) _h=$(leading "${_s#??}" '[0-9A-Fa-f]'); _v=$((0x${_h:-0})) ;;
		0*) _h=$(leading "$_s" '[0-7]'); _v=$((0$_h)) ;;
		*) _h=$(leading "$_s" '[0-9]'); _v=$((${_h:-0})) ;;
	esac
	echo "$_sign$_v"
}

ustrtoull() {
	# lib/strto.c ustrtoull(): a number as strtol0 reads it, then an optional
	# k, m or g (either case) for 1024, 1024^2 or 1024^3; "iB" may follow.
	# Prints the value in decimal.
	_u_num=${1%%[kKmMgG]*}
	_u_val=$(strtol0 "$_u_num")
	case ${1#"$_u_num"} in
		[gG]*) _u_val=$((_u_val * 1024 * 1024 * 1024)) ;;
		[mM]*) _u_val=$((_u_val * 1024 * 1024)) ;;
		[kK]*) _u_val=$((_u_val * 1024)) ;;
	esac
	echo "$_u_val"
}

mem_put() { eval "MEM_$1=\$2"; }              # mem_put <address> <32-bit value>, decimal
mem_get() { eval "echo \"\${MEM_$1:-0}\""; }  # mem_get <address>

model_error() {
	printf '%s\n' "$*" >> "$MODEL_ERRORS"
	return 2
}

log_call() {
	# log_call <line>: logs one U-Boot command call. Fails, so that the stub
	# fails, when the scenario makes this call fail: the STUB_FAIL_AT-th call,
	# or any call whose line starts with STUB_FAIL_CMD.
	CALL_NO=$((CALL_NO + 1))
	printf '%s\n' "$*" >> "$LOG"
	if [ "$CALL_NO" -eq "${STUB_FAIL_AT:-0}" ]; then
		echo "(model: call $CALL_NO fails)"
		return 1
	fi
	case "$*" in
		"${STUB_FAIL_CMD:-<none>}"*)
			echo "(model: $STUB_FAIL_CMD fails)"
			return 1
			;;
	esac
}

spell_sized_commands() {
	# U-Boot gives a command's data size as a suffix (setexpr.l, mw.b). A shell
	# function cannot have a dot in its name, so the model spells these
	# setexpr_l and mw_b. This is the only change made to the file's text.
	_t=$1
	for _cmd in setexpr mw; do
		for _w in b w l q; do
			while :; do
				case $_t in
					*"$_cmd.$_w "*) _t="${_t%%"$_cmd.$_w "*}${_cmd}_$_w ${_t#*"$_cmd.$_w "}" ;;
					*) break ;;
				esac
			done
		done
	done
	printf '%s' "$_t"
}

uboot_eval() {
	# uboot_eval <command line> [<status>]: runs it as U-Boot would (here: as
	# sh code). Its first command finds <status> (default 0) as the status of
	# the command before it: hush's last_return_code, which sh keeps in $?.
	_ue_text=$(spell_sized_commands "$1")
	_status_is "${2:-0}"
	eval "$_ue_text"
}

_status_is() { return "$1"; }

load_default_env() {
	# Every name=value line of the file. An empty value is dropped, as
	# env/common.c himport_r() treats "name=" as a delete.
	while IFS= read -r _line; do
		case $_line in '' | '#'*) continue ;; esac
		_n=${_line%%=*}
		_v=${_line#*=}
		case $_n in
			'' | *[!A-Za-z0-9_]*) model_error "line not modelled: $_line"; continue ;;
		esac
		[ -n "$_v" ] || continue
		eval "$_n=\$_v"
	done < "$ENV_FILE"
}

# --- The disks ---------------------------------------------------------------
# STUB_USB_DISKS USB storage devices; DISK_PARTS_<n> lists the GPT names on
# device <n> in partition order (empty: no partition table). DISK_STARTS_<n>
# lists their start blocks in the same order; "gpt write" sets both, so the
# model knows the starts only of a table it wrote itself.

disk_ok() {
	[ -n "$USB_STARTED" ] && [ "$1" -lt "$STUB_USB_DISKS" ]
}

part_index() {
	# part_index <device> <name>: the number of the partition named <name>
	_i=0
	eval "_parts=\${DISK_PARTS_$1-}"
	# shellcheck disable=SC2154 # _parts is set by the eval above
	for _p in $_parts; do
		_i=$((_i + 1))
		if [ "$_p" = "$2" ]; then
			echo "$_i"
			return 0
		fi
	done
	return 1
}

part_name() {
	# part_name <device> <number>: the name of partition <number>
	_i=0
	eval "_parts=\${DISK_PARTS_$1-}"
	# shellcheck disable=SC2154 # _parts is set by the eval above
	for _p in $_parts; do
		_i=$((_i + 1))
		if [ "$_i" -eq "$2" ]; then
			echo "$_p"
			return 0
		fi
	done
	return 1
}

part_start() {
	# part_start <device> <number>: the start block of partition <number>, in
	# hex without 0x
	_i=0
	eval "_starts=\${DISK_STARTS_$1-}"
	# shellcheck disable=SC2154 # _starts is set by the eval above
	for _s in $_starts; do
		_i=$((_i + 1))
		if [ "$_i" -eq "$2" ]; then
			printf '%x\n' "$_s"
			return 0
		fi
	done
	model_error "part start: no start block known for partition $2 of device $1"
}

put_bytes() {
	# put_bytes <address> <32-bit value> <n>: writes the first <n> bytes of
	# the value (little-endian: its low bytes) to the word at <address>; the
	# other bytes keep what the word held
	[ "$3" -gt 0 ] || return 0
	if [ "$3" -ge 4 ]; then
		mem_put "$1" "$2"
		return
	fi
	_mask=$(((1 << (8 * $3)) - 1))
	mem_put "$1" $((($(mem_get "$1") & ~_mask & 0xffffffff) | ($2 & _mask)))
}

receive_file() {
	# receive_file <address>: the scenario's file arrives at <address>: its
	# size in bytes is STUB_FILE_SIZE, its first two 32-bit words (as
	# little-endian values) STUB_FILE_W0 and STUB_FILE_W1. Only the file's
	# bytes are written (common/xyzModem.c cuts the last Y-modem block to the
	# size the sender announced; TFTP writes what it receives), so past the
	# end of a file shorter than 8 bytes memory keeps what it held.
	_at=$(hextoul "$1")
	put_bytes "$_at" "$STUB_FILE_W0" "$STUB_FILE_SIZE"
	put_bytes "$((_at + 4))" "$STUB_FILE_W1" "$((STUB_FILE_SIZE - 4))"
	LOADED_AT=$_at
	LOADED_SIZE=$STUB_FILE_SIZE
	setenv filesize "$(printf '%x' "$STUB_FILE_SIZE")"
}

clobber_loaded() {
	# clobber_loaded <address> <bytes>: a write over any part of the received
	# file means memory no longer holds that file
	if [ -n "$LOADED_AT" ] && [ "$1" -lt $((LOADED_AT + LOADED_SIZE)) ] &&
		[ "$LOADED_AT" -lt $(($1 + $2)) ]; then
		LOADED_AT=
	fi
}

# --- Stubs: shell-level commands ---------------------------------------------

# common/cli.c do_run(): runs each named variable in turn; stops at the first
# that fails and returns its status; a name that is not defined fails.
_stub_run() {
	# Each body starts with last_return_code as it was: the first with the
	# status of the command before "run", the next with 0 (the body before it
	# succeeded).
	_run_status=$PREV_STATUS
	[ $# -gt 0 ] || return 1
	for _run_name in "$@"; do
		case $_run_name in
			'' | *[!A-Za-z0-9_]*) model_error "run: not a name: '$_run_name'"; return 1 ;;
		esac
		if eval "[ -z \"\${$_run_name+set}\" ]"; then
			echo "## Error: \"$_run_name\" not defined"
			return 1
		fi
		eval "_run_body=\$$_run_name"
		# shellcheck disable=SC2154 # _run_body is set by the eval above
		uboot_eval "$_run_body" "$_run_status" || return $?
		_run_status=0
	done
}

# env/common.c env_do_env_set(): no value deletes the variable (no error if
# it did not exist); several values are joined with single spaces.
_stub_setenv() {
	[ $# -gt 0 ] || return 0
	_name=$1
	shift
	case $_name in
		'' | *[!A-Za-z0-9_]*) model_error "setenv: not a name: '$_name'"; return 1 ;;
	esac
	if [ $# -eq 0 ]; then
		unset "$_name"
	else
		eval "$_name=\$*"
	fi
}

# cmd/test.c do_test(), for the forms the file uses: fewer than two
# arguments is false; = and != compare strings; -eq and the other number
# tests compare simple_strtol(s, NULL, 0) values.
_stub_test() {
	if [ $# -lt 2 ]; then
		return 1
	fi
	if [ $# -eq 2 ]; then
		case $1 in
			-z) [ -z "$2" ]; return ;;
			-n) [ -n "$2" ]; return ;;
		esac
	elif [ $# -eq 3 ]; then
		case $2 in
			=) [ "$1" = "$3" ]; return ;;
			!=) [ "$1" != "$3" ]; return ;;
			-eq | -ne | -lt | -le | -gt | -ge)
				_a=$(strtol0 "$1")
				_b=$(strtol0 "$3")
				case $2 in
					-eq) [ "$_a" -eq "$_b" ] ;;
					-ne) [ "$_a" -ne "$_b" ] ;;
					-lt) [ "$_a" -lt "$_b" ] ;;
					-le) [ "$_a" -le "$_b" ] ;;
					-gt) [ "$_a" -gt "$_b" ] ;;
					-ge) [ "$_a" -ge "$_b" ] ;;
				esac
				return
				;;
		esac
	fi
	model_error "test: form not modelled: test $*"
}

# cmd/nvedit.c do_env_ask(): reads a line into the variable. A last argument
# made only of decimal digits is the input size, not part of the message
# (size 0 fails), and a longer line is cut to that size; an empty line
# deletes the variable. The line typed is STUB_ASK_INPUT.
_stub_askenv() {
	log_call "askenv $*" || return 1
	_name=$1
	eval "_last=\${$#}"
	_size=255
	# shellcheck disable=SC2154 # _last is set by the eval above
	case $_last in
		*[!0-9]*) ;;
		*) _size=$(dectoul "$_last") ;;
	esac
	[ "$_size" -gt 0 ] || return 1
	_in=$(first_chars "${STUB_ASK_INPUT-}" "$_size")
	if [ -z "$_in" ]; then
		unset "$_name"
	else
		eval "$_name=\$_in"
	fi
}

# cmd/setexpr.c do_setexpr(), get_arg(): "setexpr[.l] <name> <a> [<op> <b>]".
# Numbers are hex (hextoul); *<addr> reads memory, 32 bits for .l, which is
# also the default size; the result is stored in hex without 0x
# (env_set_hex, "%lx").
_stub_setexpr() {
	log_call "setexpr $*" || return 1
	expr_set "$@"
}

_stub_setexpr_l() {
	log_call "setexpr.l $*" || return 1
	expr_set "$@"
}

expr_arg() {
	case $1 in
		'*'*) mem_get "$(hextoul "${1#?}")" ;;
		*) hextoul "$1" ;;
	esac
}

expr_set() {
	case $# in
		2) _r=$(expr_arg "$2") ;;
		4)
			_x=$(expr_arg "$2")
			_y=$(expr_arg "$4")
			case $3 in
				+) _r=$((_x + _y)) ;;
				-) _r=$((_x - _y)) ;;
				'*') _r=$((_x * _y)) ;;
				/) _r=$((_x / _y)) ;;
				%) _r=$((_x % _y)) ;;
				'&') _r=$((_x & _y)) ;;
				'|') _r=$((_x | _y)) ;;
				^) _r=$((_x ^ _y)) ;;
				*) echo "invalid op"; return 1 ;;
			esac
			;;
		*) model_error "setexpr: form not modelled: setexpr $*"; return 1 ;;
	esac
	setenv "$1" "$(printf '%x' "$_r")"
}

# cmd/mem.c do_mem_mw(): "mw.b|mw.l <addr> <value> <count>" fills <count>
# bytes or 32-bit words; the count is hex. Only a zero fill is modelled. It
# overwrites any received file it overlaps; mw.l also clears the words in the
# model's memory, which mw.b, used only far from the image, does not.
_stub_mw_b() {
	log_call "mw.b $*" || return 1
	if [ $# -ne 3 ] || [ "$(hextoul "$2")" -ne 0 ]; then
		model_error "mw.b: only a zero fill with a count is modelled: mw.b $*"
		return 1
	fi
	ZEROED_AT=$(hextoul "$1")
	ZEROED_LEN=$(hextoul "$3")
	clobber_loaded "$ZEROED_AT" "$ZEROED_LEN"
}

_stub_mw_l() {
	log_call "mw.l $*" || return 1
	if [ $# -ne 3 ] || [ "$(hextoul "$2")" -ne 0 ] || [ "$(hextoul "$3")" -gt 16 ]; then
		model_error "mw.l: only a zero fill of at most 16 words is modelled: mw.l $*"
		return 1
	fi
	_ma=$(hextoul "$1")
	_mn=$(hextoul "$3")
	clobber_loaded "$_ma" $((_mn * 4))
	while [ "$_mn" -gt 0 ]; do
		mem_put "$_ma" 0
		_ma=$((_ma + 4))
		_mn=$((_mn - 1))
	done
}

# --- Stubs: disks and boot ---------------------------------------------------

# cmd/usb.c do_usb(), cmd/blk_common.c blk_common_cmd(): "usb start" scans
# once and does nothing while USB runs; "usb reset" scans again. A scan makes
# device 0 current when there is one. "usb dev N" fails for a missing device
# and then leaves the current device as it was. "usb write <addr> <blk>
# <cnt>" writes <cnt> 512-byte blocks to the current device; its log line
# says which device and what data: the received file (image), the
# zero-filled buffer (zeros) or anything else (memory).
_stub_usb() {
	case $1 in
		start | reset)
			log_call "usb $*" || return 1
			if [ "$1" = reset ] || [ -z "$USB_STARTED" ]; then
				USB_STARTED=yes
				USB_CUR=-1
				[ "$STUB_USB_DISKS" -eq 0 ] || USB_CUR=0
			fi
			return 0
			;;
		dev)
			log_call "usb $*" || return 1
			_n=$(dectoul "$2")
			if disk_ok "$_n"; then
				USB_CUR=$_n
				return 0
			fi
			echo "Device $_n: unknown device"
			return 1
			;;
		write)
			_a=$(hextoul "$2")
			_bytes=$(($(hextoul "$4") * 512))
			_data=memory
			if [ -n "$LOADED_AT" ] && [ "$_a" -eq "$LOADED_AT" ] &&
				[ "$_bytes" -ge "$LOADED_SIZE" ] && [ "$_bytes" -lt $((LOADED_SIZE + 512)) ]; then
				_data=image
			elif [ -n "$ZEROED_AT" ] && [ "$_a" -ge "$ZEROED_AT" ] &&
				[ $((_a + _bytes)) -le $((ZEROED_AT + ZEROED_LEN)) ]; then
				_data=zeros
			fi
			log_call "usb write $2 $3 $4 dev=$USB_CUR data=$_data" || return 1
			[ "$USB_CUR" -ge 0 ]
			return
			;;
	esac
	model_error "usb: not modelled: usb $*"
}

# cmd/part.c do_part_info(), do_part_uuid(): "part number" sets 0x<n>,
# "part start" the start block in hex without 0x (LBAF), "part uuid" the
# partition's UUID; a missing device or partition fails and sets nothing.
_stub_part() {
	log_call "part $*" || return 1
	case $1 in
		number | start)
			_dev=$(hextoul "$3")
			disk_ok "$_dev" || return 1
			_k=$(part_index "$_dev" "$4") || return 1
			if [ "$1" = number ]; then
				setenv "$5" "0x$_k"
			else
				setenv "$5" "$(part_start "$_dev" "$_k")"
			fi
			;;
		uuid)
			_dev=$(hextoul "${3%%:*}")
			_k=$(hextoul "${3#*:}")
			disk_ok "$_dev" || return 1
			part_name "$_dev" "$_k" > /dev/null || return 1
			setenv "$4" "$(printf '%08x-0000-4000-8000-%012x' "$_dev" "$_k")"
			;;
		*) model_error "part: not modelled: part $*" ;;
	esac
}

# cmd/gpt.c do_gpt(), gpt_default(): "gpt write <if> <dev> <list>" writes the
# table and re-reads it (part_init), so the new partitions are found at once.
# cmd/gpt.c set_gpt_info(), disk/part_efi.c gpt_fill_pte(): start and size are
# read by ustrtoull() and divided by the block size (512); "size=-" is the
# rest of the disk. A partition without "start=" begins where the one before
# it ends, and the first one at the first usable block: 34, after the header
# and the 128 table entries.
_stub_gpt() {
	log_call "gpt $*" || return 1
	if [ "$1" != write ] || [ "$2" != usb ] || [ $# -ne 4 ]; then
		model_error "gpt: not modelled: gpt $*"
		return 1
	fi
	_dev=$(dectoul "$3")
	disk_ok "$_dev" || return 1
	_names=
	_starts=
	_next=34
	_rest="$4;"
	while [ -n "$_rest" ]; do
		_entry=${_rest%%;*}
		_rest=${_rest#*;}
		case $_entry in *name=*) ;; *) continue ;; esac
		_nm=${_entry#*name=}
		_st=0
		_sz=0
		_fields="$_entry,"
		while [ -n "$_fields" ]; do
			_field=${_fields%%,*}
			_fields=${_fields#*,}
			case $_field in
				start=*) _st=$(($(ustrtoull "${_field#start=}") / 512)) ;;
				size=-) ;;
				size=*) _sz=$(($(ustrtoull "${_field#size=}") / 512)) ;;
			esac
		done
		[ "$_st" -ne 0 ] || _st=$_next
		_next=$((_st + _sz))
		_names="$_names ${_nm%%,*}"
		_starts="$_starts $_st"
	done
	eval "DISK_PARTS_$_dev=\$_names; DISK_STARTS_$_dev=\$_starts"
}

# sqfsload usb <dev>:<part> <addr> <file>: reads the file out of a SquashFS
# partition. Here it succeeds when STUB_LOADABLE lists "<dev>:<name>".
_stub_sqfsload() {
	log_call "sqfsload $*" || return 1
	_dev=$(hextoul "${2%%:*}")
	_k=$(hextoul "${2#*:}")
	disk_ok "$_dev" || return 1
	_pn=$(part_name "$_dev" "$_k") || return 1
	case " ${STUB_LOADABLE-} " in
		*" $_dev:$_pn "*) return 0 ;;
	esac
	return 1
}

# bootm: a kernel that starts never returns, so the model ends the scenario
# there. STUB_BOOTM_FAILS lists slot letters whose kernel does not start;
# bootm then returns 1.
_stub_bootm() {
	log_call "bootm $* bootargs=${bootargs-}" || return 1
	_slot=${bootargs-}
	_slot=${_slot#*devctl.slot=}
	_slot=${_slot%% *}
	case " ${STUB_BOOTM_FAILS-} " in
		*" $_slot "*) return 1 ;;
	esac
	exit 0
}

# saveenv: logged with the slot state it saves.
_stub_saveenv() {
	log_call "saveenv devctl_slot=${devctl_slot-} upgrade_available=${upgrade_available-} bootcount=${bootcount-}"
}

# --- Stubs: receiving a file, the SPI flash ----------------------------------

# cmd/load.c do_load_serial_bin(), load_serial_ymodem(): on success the file
# is at <addr> and filesize is its size in hex; an aborted transfer returns 1
# and leaves filesize as it was.
_stub_loady() {
	log_call "loady $*" || {
		echo "## Binary (ymodem) download aborted"
		return 1
	}
	[ $# -ge 1 ] || model_error "loady: no address"
	receive_file "$1"
}

# cmd/net.c netboot_common(), net/bootp.c store_bootp_params(), net/net.c
# net_auto_load(): a reply that names a TFTP server (STUB_DHCP_NEXT_SERVER)
# replaces serverip. Then, unless autoload is set to a value that does not
# start with 1, y, Y, t or T, dhcp fetches a boot file by TFTP, which in this
# model fails, as it does when the server has no such file.
_stub_dhcp() {
	log_call "dhcp $*" || return 1
	[ -z "${STUB_DHCP_NEXT_SERVER-}" ] || serverip=$STUB_DHCP_NEXT_SERVER
	if [ -n "${autoload+set}" ]; then
		case $autoload in
			[1yYtT]*) ;;
			*) return 0 ;;
		esac
	fi
	echo "(model: dhcp fetches a boot file by TFTP and that fails)"
	return 1
}

# cmd/net.c, net/net.c net_loop(): needs serverip; on success the file is at
# <addr> and filesize is its size. Only STUB_TFTP_SERVER has STUB_TFTP_FILE.
_stub_tftpboot() {
	log_call "tftpboot $* server=${serverip-}" || return 1
	if [ -z "${serverip-}" ]; then
		echo "*** ERROR: serverip not set"
		return 1
	fi
	if [ "$serverip" != "${STUB_TFTP_SERVER-}" ] || [ "$2" != "${STUB_TFTP_FILE-}" ]; then
		echo "TFTP error: no such file"
		return 1
	fi
	receive_file "$1"
}

# cmd/sf.c: "sf probe" selects the flash; update, write and erase need it.
_stub_sf() {
	log_call "sf $*" || return 1
	case $1 in
		probe) SF_PROBED=yes ;;
		update | write | erase) [ -n "$SF_PROBED" ] ;;
		*) model_error "sf: not modelled: sf $*" ;;
	esac
}

# --- Re-parsing --------------------------------------------------------------
# common/cli_hush.c run_pipe_real(), make_string(), parse_stream(),
# parse_stream_outer(): a command whose words expanded a variable is rebuilt
# as text, each quoted word put in '...' and each value inserted as it is,
# and parsed again. If that text leaves a single quote open, the parser
# prints "syntax error" and runs nothing, run_pipe_real() ignores that, and
# the command reports last_return_code: the status of the command before it.
# The file's text has no single quote (test-uboot-env.sh checks that), so any
# single quote in a command's words came from a variable, and the rebuilt
# text leaves one open exactly when the words hold an odd number of them.
# Each U-Boot command below is a wrapper that does this, then calls its stub.
# An even number (other than none) is a model error: hush would then run the
# command with different words, which the model does not follow.
STUBS="run setenv test askenv setexpr setexpr_l mw_b mw_l usb part gpt sqfsload bootm saveenv loady dhcp tftpboot sf"

reparse_fails() {
	# reparse_fails <word>...: true, after printing what hush prints, when
	# hush cannot parse the rebuilt command
	_rq=$*
	_rn=0
	while :; do
		case $_rq in
			*"'"*) _rq=${_rq#*"'"}; _rn=$((_rn + 1)) ;;
			*) break ;;
		esac
	done
	[ "$_rn" -gt 0 ] || return 1
	if [ $((_rn % 2)) -eq 0 ]; then
		model_error "an even number of single quotes from a variable is not modelled: $*"
		return 1
	fi
	echo "syntax error"
}

for _c in $STUBS; do
	# PREV_STATUS: $? on entry, which sh, like hush, leaves as the status of
	# the command before
	eval "$_c() {
		PREV_STATUS=\$?
		if reparse_fails \"\$@\"; then return \"\$PREV_STATUS\"; fi
		_stub_$_c \"\$@\"
	}"
done

# =============================================================================
# Running a scenario
# =============================================================================

model() {
	# model <U-Boot command line>: runs it on a fresh model with the file's
	# default environment, changed by ENV_SET (name=value words: a saved
	# environment that differs from the defaults). Sets rc to its status.
	: > "$LOG"
	: > "$MODEL_ERRORS"
	rc=0
	(
		set +eu
		set -f
		CALL_NO=0
		USB_STARTED=''
		USB_CUR=-1
		SF_PROBED=''
		LOADED_AT=''
		LOADED_SIZE=0
		ZEROED_AT=''
		ZEROED_LEN=0
		load_default_env
		for _kv in $ENV_SET; do
			_stub_setenv "${_kv%%=*}" "${_kv#*=}"
		done
		# shellcheck disable=SC2123 # on purpose: no host command may run
		PATH=$WORK/no-commands
		uboot_eval "$1"
	) > "$OUT" 2>&1 || rc=$?
}

calls() {
	# calls <start>...: the logged calls whose line starts with one of the
	# arguments, in order, one per line
	awk 'BEGIN { for (i = 1; i < ARGC; i++) p[i] = ARGV[i]; n = ARGC - 1; ARGC = 1 }
		{ for (i = 1; i <= n; i++) if (index($0, p[i]) == 1) { print; next } }' "$@" < "$LOG"
}

writes() {
	# the calls that write a disk, the flash or the environment
	calls 'gpt write' 'usb write' 'sf write' 'sf erase' 'sf update' saveenv
}

count() {
	# count <start>: how many calls start with <start>
	calls "$1" | awk 'END { print NR }'
}

in_order_calls() {
	# in_order_calls <start>...: yes if calls starting with each argument
	# were made, each after the one before; otherwise names the first missing
	awk 'BEGIN { for (i = 1; i < ARGC; i++) p[i] = ARGV[i]; n = ARGC - 1; ARGC = 1; i = 1 }
		i <= n && index($0, p[i]) == 1 { i++ }
		END { if (i > n) print "yes"; else print "no: no \"" p[i] "\" where expected" }' "$@" < "$LOG"
}

failed() {
	[ "$rc" -ne 0 ] && echo yes || echo no
}

model_ok() {
	# model_ok <scenario>: the model ran every command the scenario reached
	check "$1: the model ran every command" "" \
		"$({ cat "$MODEL_ERRORS"; grep 'not found' "$OUT" || true; } | tr '\n' ' ' | sed 's/ $//')"
}

shows() {
	# shows <text>: yes if the console output contains <text>
	grep -qF "$1" "$OUT" && echo yes || echo no
}

# =============================================================================
# Scenarios
# =============================================================================

IMG=0x42000000
FIT=0x4B000000
SQUASHFS_MAGIC=$((0x73717368))   # "hsqs"
SWU_MAGIC=$((0x37303730))        # "0707", the start of a cpio archive
EGON=$((0x4E4F4765))             # "eGON", at offset 4 of an Allwinner boot image
GPT_LIST="name=rootfs_a,start=1MiB,size=3GiB;name=rootfs_b,size=3GiB;name=data,size=-"
IMAGE_FILE=devices-controller-image-orange-pi-zero-plus.squashfs
SERVER=192.0.2.10                # a documentation address (RFC 5737)
ROUTER=192.0.2.1

uuid() {
	# uuid <device> <partition>: the model's PARTUUID
	printf '%08x-0000-4000-8000-%012x' "$1" "$2"
}

load_line() {
	# load_line <device> <partition>
	echo "sqfsload usb $1:0x$2 $FIT /boot/fitImage"
}

boot_line() {
	# boot_line <device> <partition> <slot>
	echo "bootm $FIT bootargs=console=ttyS0,115200 root=PARTUUID=$(uuid "$1" "$2") rootfstype=squashfs ro rootwait devctl.slot=$3"
}

lines() {
	printf '%s\n' "$@"
}

# shellcheck disable=SC2034 # DISK_PARTS_<n>, DISK_STARTS_<n> are read through eval
reset_scenario() {
	ENV_SET=
	STUB_USB_DISKS=1
	DISK_PARTS_0="rootfs_a rootfs_b data"
	DISK_PARTS_1=
	DISK_PARTS_2=
	DISK_PARTS_3=
	DISK_STARTS_0=
	DISK_STARTS_1=
	DISK_STARTS_2=
	DISK_STARTS_3=
	STUB_LOADABLE="0:rootfs_a 0:rootfs_b"
	STUB_BOOTM_FAILS=
	STUB_FAIL_AT=0
	STUB_FAIL_CMD=
	STUB_ASK_INPUT=ERASE
	STUB_FILE_W0=$SQUASHFS_MAGIC
	STUB_FILE_W1=$((0x412))
	STUB_FILE_SIZE=$((0x2800000))
	STUB_DHCP_NEXT_SERVER=
	STUB_TFTP_SERVER=$SERVER
	STUB_TFTP_FILE=$IMAGE_FILE
	unset "MEM_$((IMG))" "MEM_$((IMG + 4))"
}

buffer_holds() {
	# buffer_holds <w0> <w1>: the download buffer still holds the first two
	# 32-bit words of a file received earlier in the same session
	eval "MEM_$((IMG))=\$1; MEM_$((IMG + 4))=\$2"
}

# --- Boot: bootcmd and altbootcmd --------------------------------------------
SAVE_A="saveenv devctl_slot=A upgrade_available=0 bootcount=0"

boot_is() {
	# boot_is <scenario: what must happen> <the sqfsload, bootm and saveenv
	# calls expected, in order>: checks those calls, and that nothing wrote a
	# disk or the flash
	model_ok "${1%%:*}"
	check "$1" "$2" "$(calls sqfsload bootm saveenv)"
	check "${1%%:*}: no disk or flash write" "" "$(calls 'gpt write' 'usb write' 'sf ')"
}

reset_scenario
model 'run bootcmd'
boot_is "normal boot: slot A is loaded and booted, nothing saved" \
	"$(lines "$(load_line 0 1)" "$(boot_line 0 1 A)")"

reset_scenario
ENV_SET="devctl_extra_args=usb-storage.quirks=152d:0578:u"
model 'run bootcmd'
boot_is "extra kernel arguments: appended to the command line" \
	"$(lines "$(load_line 0 1)" "$(boot_line 0 1 A) usb-storage.quirks=152d:0578:u")"

reset_scenario
STUB_LOADABLE="0:rootfs_b"
model 'run bootcmd'
boot_is "slot A unreadable, no trial: B is tried and booted, nothing saved" \
	"$(lines "$(load_line 0 1)" "$(load_line 0 2)" "$(boot_line 0 2 B)")"

reset_scenario
STUB_BOOTM_FAILS=A
model 'run bootcmd'
boot_is "kernel of slot A does not start, no trial: B is booted, nothing saved" \
	"$(lines "$(load_line 0 1)" "$(boot_line 0 1 A)" "$(load_line 0 2)" "$(boot_line 0 2 B)")"

reset_scenario
STUB_LOADABLE=
model 'run bootcmd'
boot_is "both slots unreadable, no trial: both tried, nothing booted or saved" \
	"$(lines "$(load_line 0 1)" "$(load_line 0 2)")"

reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1 bootcount=1"
model 'run bootcmd'
boot_is "slot B on trial boots: B is booted, nothing saved" \
	"$(lines "$(load_line 0 2)" "$(boot_line 0 2 B)")"

reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1 bootcount=2"
STUB_LOADABLE="0:rootfs_a"
model 'run bootcmd'
boot_is "slot B on trial fails: rolled back to A with one save, then A is booted" \
	"$(lines "$(load_line 0 2)" "$SAVE_A" "$(load_line 0 1)" "$(boot_line 0 1 A)")"

reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1 bootcount=2"
STUB_LOADABLE=
model 'run bootcmd'
boot_is "both slots fail during a trial: one save, nothing booted" \
	"$(lines "$(load_line 0 2)" "$SAVE_A" "$(load_line 0 1)")"

reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1 bootcount=4"
model 'run altbootcmd'
boot_is "altbootcmd: rolled back to A with one save, then A is booted" \
	"$(lines "$SAVE_A" "$(load_line 0 1)" "$(boot_line 0 1 A)")"

for disks in 0 1; do
	for trial in 0 1; do
		reset_scenario
		STUB_USB_DISKS=$disks
		DISK_PARTS_0=
		ENV_SET="devctl_slot=B upgrade_available=$trial"
		model 'run bootcmd'
		boot_is "no provisioned disk ($disks USB disks, upgrade_available=$trial): nothing loaded, booted or saved" ""
	done
done

reset_scenario
ENV_SET="devctl_slot=X"
model 'run bootcmd'
boot_is "garbage slot value: slot A is booted, nothing saved" \
	"$(lines "$(load_line 0 1)" "$(boot_line 0 1 A)")"

reset_scenario
STUB_USB_DISKS=2
DISK_PARTS_0=
# shellcheck disable=SC2034 # read through eval
DISK_PARTS_1="rootfs_a rootfs_b data"
STUB_LOADABLE="1:rootfs_a 1:rootfs_b"
model 'run bootcmd'
boot_is "the SSD is USB disk 1: slot A of disk 1 is booted" \
	"$(lines "$(load_line 1 1)" "$(boot_line 1 1 A)")"

# A single quote in a slot variable: these are set by U-Boot and by the
# update tooling, but can be typed. hush cannot parse the command that uses
# it; the boot still picks a slot and writes no disk or flash.
reset_scenario
ENV_SET="devctl_slot=B'"
model 'run bootcmd'
boot_is "a single quote in devctl_slot: slot A is booted, nothing saved" \
	"$(lines "$(load_line 0 1)" "$(boot_line 0 1 A)")"
check "a single quote in devctl_slot: hush could not parse a command" "yes" "$(shows 'syntax error')"

reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1' bootcount=1"
STUB_LOADABLE="0:rootfs_a"
model 'run bootcmd'
boot_is "a single quote in upgrade_available, slot B fails: A is booted, nothing saved" \
	"$(lines "$(load_line 0 2)" "$(load_line 0 1)" "$(boot_line 0 1 A)")"
check "a single quote in upgrade_available: hush could not parse a command" "yes" "$(shows 'syntax error')"

# --- Provisioning ------------------------------------------------------------
unaligned_writes() {
	# the start blocks of the "usb write" calls that are not on a 1 MiB
	# boundary (0x800 blocks of 512 bytes)
	calls 'usb write' | while read -r _cmd _sub _addr _blk _more; do
		[ $((0x$_blk % 0x800)) -eq 0 ] || printf '%s ' "$_blk"
	done | sed 's/ $//'
}

SSD_WRITES=$(lines \
	"gpt write usb 0 $GPT_LIST" \
	"usb write $IMG 800 14000 dev=0 data=image" \
	"usb write $IMG 600800 14000 dev=0 data=image" \
	"usb write 0x40000000 c00800 8000 dev=0 data=zeros" \
	"saveenv devctl_slot=A upgrade_available=0 bootcount=0")

# A disk that ran slot B on trial before is provisioned afresh.
reset_scenario
ENV_SET="devctl_slot=B upgrade_available=1 bootcount=2"
DISK_PARTS_0=
model 'run provision_ssd'
model_ok "provision_ssd"
check "provision_ssd: succeeds" "0" "$rc"
check "provision_ssd: one USB disk checked, ERASE asked, file received, then written" "yes" \
	"$(in_order_calls 'usb reset' 'usb dev 0' 'usb dev 1' askenv "loady $IMG 1500000" 'gpt write')"
check "provision_ssd: GPT, image to rootfs_a and rootfs_b, 16 MiB of zeros to data, save" \
	"$SSD_WRITES" "$(writes)"
check "provision_ssd: rootfs_a, rootfs_b and data each start on a 1 MiB boundary" \
	"" "$(unaligned_writes)"
cp "$LOG" "$WORK/provision_ssd.log"

reset_scenario
ENV_SET="serverip=$SERVER"
STUB_DHCP_NEXT_SERVER=$ROUTER
# shellcheck disable=SC2034 # read through eval
DISK_PARTS_0=
model 'run provision_ssd_net'
model_ok "provision_ssd_net"
check "provision_ssd_net: succeeds (dhcp did not try to load a boot file)" "0" "$rc"
check "provision_ssd_net: fetched from serverip, not the server DHCP named" \
	"tftpboot $IMG $IMAGE_FILE server=$SERVER" "$(calls tftpboot)"
check "provision_ssd_net: one USB disk checked, ERASE asked, file fetched, then written" "yes" \
	"$(in_order_calls 'usb reset' 'usb dev 0' 'usb dev 1' askenv dhcp tftpboot 'gpt write')"
check "provision_ssd_net: same writes as provision_ssd" "$SSD_WRITES" "$(writes)"
cp "$LOG" "$WORK/provision_ssd_net.log"

reset_scenario
STUB_FILE_SIZE=$((0xC0000000))
model 'run provision_ssd'
model_ok "image of exactly 3 GiB"
check "image of exactly 3 GiB: written to both slots" \
	"$(lines "usb write $IMG 800 600000 dev=0 data=image" "usb write $IMG 600800 600000 dev=0 data=image")" \
	"$(calls "usb write $IMG")"

reset_scenario
STUB_FILE_SIZE=$((0x2800001))
model 'run provision_ssd'
model_ok "image size not a multiple of 512"
check "image size not a multiple of 512: the last block is written too" \
	"$(lines "usb write $IMG 800 14001 dev=0 data=image" "usb write $IMG 600800 14001 dev=0 data=image")" \
	"$(calls "usb write $IMG")"

refused() {
	# refused <scenario> <command> <text the console must show>: the command
	# failed, and wrote, flashed and saved nothing
	model_ok "$1"
	check "$1: $2 fails" "yes" "$(failed)"
	check "$1: nothing written, flashed or saved" "" "$(writes)"
	check "$1: says why" "yes" "$(shows "$3")"
}

for word in erase ERASED ERAS "ERASE now" " ERASE" ""; do
	reset_scenario
	STUB_ASK_INPUT=$word
	model 'run provision_ssd'
	refused "provision_ssd, '$word' typed" provision_ssd "Not confirmed"
	check "provision_ssd, '$word' typed: no transfer started" "0" "$(count loady)"
done

# An ERASE left in the saved environment does not count when askenv fails.
reset_scenario
ENV_SET="devctl_confirm=ERASE"
STUB_FAIL_CMD=askenv
model 'run provision_ssd'
refused "provision_ssd, ERASE left from before, askenv fails" provision_ssd "Not confirmed"

# hush re-parses the test with the answer in it. "don't" leaves a single
# quote open: "syntax error", the test does not run, and the if sees the
# status of the command before it.
for cmd in provision_ssd provision_ssd_net; do
	reset_scenario
	ENV_SET="serverip=$SERVER"
	STUB_ASK_INPUT="don't"
	model "run $cmd"
	refused "$cmd, \"don't\" typed" "$cmd" "Not confirmed"
	check "$cmd, \"don't\" typed: hush could not parse the test" "yes" "$(shows 'syntax error')"
	check "$cmd, \"don't\" typed: nothing received" "" "$(calls loady dhcp tftpboot)"
done

reset_scenario
STUB_USB_DISKS=0
model 'run provision_ssd'
refused "provision_ssd, no USB disk" provision_ssd "No USB storage device"
check "provision_ssd, no USB disk: not asked to confirm" "0" "$(count askenv)"

reset_scenario
STUB_USB_DISKS=2
model 'run provision_ssd'
refused "provision_ssd, two USB disks" provision_ssd "More than one USB storage device"
check "provision_ssd, two USB disks: not asked to confirm" "0" "$(count askenv)"

reset_scenario
STUB_FILE_W0=$SWU_MAGIC
model 'run provision_ssd'
refused "provision_ssd, .swu sent" provision_ssd "Not a SquashFS image"

reset_scenario
STUB_FILE_W0=$((0x73717369))
model 'run provision_ssd'
refused "provision_ssd, magic off by one" provision_ssd "Not a SquashFS image"

reset_scenario
STUB_FILE_SIZE=0
model 'run provision_ssd'
refused "provision_ssd, empty file" provision_ssd "Not a SquashFS image"

reset_scenario
STUB_FILE_SIZE=$((0xC0000001))
model 'run provision_ssd'
refused "provision_ssd, image larger than a slot" provision_ssd "larger than a 3 GiB slot"

# A complete image from an earlier transfer is still in memory and filesize
# still names it; the new transfer is aborted.
reset_scenario
ENV_SET="filesize=2800000"
STUB_FAIL_CMD=loady
buffer_holds "$SQUASHFS_MAGIC" $((0x412))
model 'run provision_ssd'
refused "provision_ssd, transfer aborted" provision_ssd "download aborted"

# The first 3 bytes of a SquashFS image arrive where an earlier transfer left
# a whole one: unless the buffer is cleared first, the earlier 4th byte
# completes the magic.
for cmd in provision_ssd provision_ssd_net; do
	reset_scenario
	ENV_SET="serverip=$SERVER"
	buffer_holds "$SQUASHFS_MAGIC" $((0x412))
	STUB_FILE_SIZE=3
	model "run $cmd"
	refused "$cmd, 3-byte file over an earlier image" "$cmd" "Not a SquashFS image"
done

# devctl_baud is typed when 1.5 Mbaud fails, devctl_image to fetch another
# file. With a single quote in it hush cannot parse the receive: nothing
# arrives, the receive reports the status before it (0), and filesize still
# names the earlier file. Only a cleared buffer stops the write.
reset_scenario
ENV_SET="filesize=2800000 devctl_baud=115200'"
buffer_holds "$SQUASHFS_MAGIC" $((0x412))
model 'run provision_ssd'
refused "provision_ssd, a single quote in devctl_baud, earlier image in memory" provision_ssd \
	"Not a SquashFS image"
check "provision_ssd, a single quote in devctl_baud: hush could not parse loady" "yes" \
	"$(shows 'syntax error')"

reset_scenario
ENV_SET="serverip=$SERVER filesize=2800000 devctl_image=other'.squashfs"
buffer_holds "$SQUASHFS_MAGIC" $((0x412))
model 'run provision_ssd_net'
refused "provision_ssd_net, a single quote in devctl_image, earlier image in memory" provision_ssd_net \
	"Not a SquashFS image"
check "provision_ssd_net, a single quote in devctl_image: hush could not parse tftpboot" "yes" \
	"$(shows 'syntax error')"

reset_scenario
model 'run provision_ssd_net'
refused "provision_ssd_net, serverip not set" provision_ssd_net "serverip"
check "provision_ssd_net, serverip not set: not asked to confirm" "0" "$(count askenv)"

reset_scenario
ENV_SET="serverip=$SERVER'"
model 'run provision_ssd_net'
refused "provision_ssd_net, a single quote in serverip" provision_ssd_net "Set serverip"
check "provision_ssd_net, a single quote in serverip: not asked to confirm" "0" "$(count askenv)"

reset_scenario
ENV_SET="serverip=$SERVER"
STUB_FAIL_CMD=dhcp
model 'run provision_ssd_net'
refused "provision_ssd_net, dhcp fails" provision_ssd_net "dhcp fails"
check "provision_ssd_net, dhcp fails: nothing fetched" "0" "$(count tftpboot)"

reset_scenario
ENV_SET="serverip=$SERVER"
STUB_TFTP_FILE=other.squashfs
model 'run provision_ssd_net'
refused "provision_ssd_net, file not on the server" provision_ssd_net "TFTP error"

reset_scenario
ENV_SET="serverip=$SERVER"
STUB_FILE_W0=$SWU_MAGIC
model 'run provision_ssd_net'
refused "provision_ssd_net, .swu fetched" provision_ssd_net "Not a SquashFS image"

fail_each_call() {
	# fail_each_call <command> <log of its successful run> <setup>: makes
	# each call of the successful run fail in turn (after running <setup>)
	# and checks that the command then fails and that the failing call is the
	# last call made. Two calls are left out: "usb reset", which U-Boot never
	# fails, and "usb dev 1", which fails in the successful run already.
	k=0
	# shellcheck disable=SC2094 # $2 is a saved copy; model writes $LOG
	while IFS= read -r line; do
		k=$((k + 1))
		case $line in
			'usb reset'* | 'usb dev 1'*) continue ;;
		esac
		reset_scenario
		eval "$3"
		STUB_FAIL_AT=$k
		model "run $1"
		model_ok "$1, call $k fails"
		check "$1, call $k ($line) fails: $1 fails and makes no call after it" \
			"$(head -n "$k" "$2")|yes" "$(cat "$LOG")|$(failed)"
	done < "$2"
}

fail_each_call provision_ssd "$WORK/provision_ssd.log" 'DISK_PARTS_0='
# shellcheck disable=SC2016 # expanded when fail_each_call evaluates it
fail_each_call provision_ssd_net "$WORK/provision_ssd_net.log" \
	'DISK_PARTS_0=; ENV_SET="serverip=$SERVER"; STUB_DHCP_NEXT_SERVER=$ROUTER'

# --- Updating U-Boot in the SPI flash ----------------------------------------
uboot_file() {
	STUB_FILE_W0=$((0xea000016))
	STUB_FILE_W1=$EGON
	STUB_FILE_SIZE=849797
}

reset_scenario
uboot_file
model 'run devctl_flash_uboot'
model_ok "devctl_flash_uboot"
check "devctl_flash_uboot: succeeds" "0" "$rc"
check "devctl_flash_uboot: receives the file, probes, then updates the U-Boot area only" \
	"$(lines "loady $IMG 1500000" "sf probe" "sf update $IMG 0 cf785")" "$(calls loady sf saveenv)"
cp "$LOG" "$WORK/devctl_flash_uboot.log"

reset_scenario
uboot_file
STUB_FILE_SIZE=$((0x180000))
model 'run devctl_flash_uboot'
model_ok "devctl_flash_uboot, file of exactly 0x180000 bytes"
check "devctl_flash_uboot, file of exactly 0x180000 bytes: written" \
	"sf update $IMG 0 180000" "$(calls 'sf update')"

reset_scenario
model 'run devctl_flash_uboot'
refused "devctl_flash_uboot, .squashfs sent" devctl_flash_uboot "No Allwinner boot header"
check "devctl_flash_uboot, .squashfs sent: no sf command" "0" "$(count sf)"

reset_scenario
uboot_file
STUB_FILE_SIZE=$((0x180001))
model 'run devctl_flash_uboot'
refused "devctl_flash_uboot, file larger than the U-Boot area" devctl_flash_uboot "Larger than the 1.5 MiB"
check "devctl_flash_uboot, file larger than the U-Boot area: no sf command" "0" "$(count sf)"

reset_scenario
uboot_file
STUB_FAIL_CMD=loady
model 'run devctl_flash_uboot'
refused "devctl_flash_uboot, transfer aborted" devctl_flash_uboot "download aborted"

# The first 7 bytes of a U-Boot image arrive where an earlier transfer left a
# whole one: unless the buffer is cleared first, the earlier 8th byte
# completes "eGON".
reset_scenario
uboot_file
buffer_holds $((0xea000016)) "$EGON"
STUB_FILE_SIZE=7
model 'run devctl_flash_uboot'
refused "devctl_flash_uboot, 7-byte file over an earlier U-Boot" devctl_flash_uboot \
	"No Allwinner boot header"
check "devctl_flash_uboot, 7-byte file over an earlier U-Boot: no sf command" "0" "$(count sf)"

reset_scenario
uboot_file
ENV_SET="filesize=cf785 devctl_baud=115200'"
buffer_holds $((0xea000016)) "$EGON"
model 'run devctl_flash_uboot'
refused "devctl_flash_uboot, a single quote in devctl_baud, earlier U-Boot in memory" \
	devctl_flash_uboot "No Allwinner boot header"
check "devctl_flash_uboot, a single quote in devctl_baud: no sf command" "0" "$(count sf)"

fail_each_call devctl_flash_uboot "$WORK/devctl_flash_uboot.log" uboot_file

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
