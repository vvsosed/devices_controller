#!/bin/sh
# Host tests for devctl-term.sh, the /etc/profile.d file that gives a login
# shell TERM=xterm-256color when the terminal database has no entry for the
# terminal's own name. No board and no Yocto build needed: the database's
# system directories are faked through DEVCTL_TERMINFO_DIRS, ~/.terminfo
# through HOME. The file is sourced, as /etc/profile does, by a shell started
# with only the variables a test gives it.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/devctl-term.sh"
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

# A fake database: $WORK/etc and $WORK/share stand for /etc/terminfo and
# /usr/share/terminfo, $WORK/home for root's home.
fresh_env() {
	rm -rf "$WORK"
	mkdir -p "$WORK/etc" "$WORK/share" "$WORK/home"
}

# entry <directory> <name>: a compiled entry, in the directory of the name's
# first letter.
entry() {
	first=$(printf '%s' "$2" | cut -c1)
	mkdir -p "$1/$first"
	printf 'compiled %s\n' "$2" > "$1/$first/$2"
}

# term_after <TERM value>: TERM as the login shell has it after sourcing the
# file: its value, or "(not exported)" when the shell has a value that the
# programs it starts do not get. (No TERM at all is not tested: /etc/profile
# sets vt100 before it reads the file, and bash, unlike BusyBox ash, sets
# TERM=dumb when it starts without one.)
term_after() {
	env -i PATH="$PATH" HOME="$WORK/home" DEVCTL_TERMINFO_DIRS="$WORK/etc $WORK/share" TERM="$1" sh -c '
		. "$1"
		if [ "$(sh -c "printf %s \"\${TERM-}\"")" != "$TERM" ]; then
			echo "(not exported)"
		else
			printf "%s\n" "$TERM"
		fi' sh "$SCRIPT"
}

# --- a terminal the database knows keeps its name -----------------------------
fresh_env; entry "$WORK/etc" vt220; entry "$WORK/etc" xterm-256color
check "known name (serial console's vt220)" "vt220" "$(term_after vt220)"
check "the fallback name itself" "xterm-256color" "$(term_after xterm-256color)"

# --- an unknown name gets xterm-256color, exported to the programs started -----
fresh_env; entry "$WORK/etc" xterm-256color
check "unknown name (kitty's xterm-kitty)" "xterm-256color" "$(term_after xterm-kitty)"

# --- every directory of the database counts ------------------------------------
fresh_env; entry "$WORK/etc" xterm-256color; entry "$WORK/share" foot
check "entry in the second system directory" "foot" "$(term_after foot)"

# /usr/share/terminfo holds links to the entries ncurses moves to /etc/terminfo.
fresh_env; entry "$WORK/etc" xterm-256color; entry "$WORK/etc" vt220
mkdir -p "$WORK/share/v"; ln -s "$WORK/etc/v/vt220" "$WORK/share/v/vt220"
rm "$WORK/etc/v/vt220"
check "dangling link is no entry" "xterm-256color" "$(term_after vt220)"
fresh_env; entry "$WORK/etc" xterm-256color; entry "$WORK/etc" vt220
mkdir -p "$WORK/share/w"; ln -s "$WORK/etc/v/vt220" "$WORK/share/w/wterm"
check "entry reached through a link" "wterm" "$(term_after wterm)"

# kitty's "kitten ssh" puts its entry in ~/.terminfo (/root is on /data).
fresh_env; entry "$WORK/etc" xterm-256color; entry "$WORK/home/.terminfo" xterm-kitty
check "entry in ~/.terminfo" "xterm-kitty" "$(term_after xterm-kitty)"

# --- only the directory of the name's first letter counts ----------------------
fresh_env; entry "$WORK/etc" xterm-256color
mkdir -p "$WORK/etc/k"; printf 'compiled\n' > "$WORK/etc/k/xterm-kitty"
check "entry under another letter is no entry" "xterm-256color" "$(term_after xterm-kitty)"

# --- a directory of that name is no entry ---------------------------------------
fresh_env; entry "$WORK/etc" xterm-256color; mkdir -p "$WORK/etc/x/xterm-odd"
check "a directory is no entry" "xterm-256color" "$(term_after xterm-odd)"

# --- ncurses refuses a name with a slash; the fallback is used, even when the
# path the name makes leads to a file ----------------------------------------
fresh_env; entry "$WORK/etc" xterm-256color
mkdir -p "$WORK/etc/v/v"; printf 'compiled\n' > "$WORK/etc/v/v/vt220"
check "name with a slash" "xterm-256color" "$(term_after v/vt220)"

# --- an empty TERM (no terminal): left as it is ---------------------------------
fresh_env; entry "$WORK/etc" xterm-256color
check "empty TERM" "" "$(term_after '')"

# --- no fallback entry either: the name is left as it is ------------------------
fresh_env
check "unknown name, no fallback entry" "xterm-kitty" "$(term_after xterm-kitty)"

# --- the login shell keeps none of the file's variables or functions ------------
fresh_env; entry "$WORK/etc" xterm-256color
left=$(env -i PATH="$PATH" HOME="$WORK/home" DEVCTL_TERMINFO_DIRS="$WORK/etc $WORK/share" TERM=xterm-kitty sh -c '
	before=$(set | sed -n "s/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p" | sort)
	. "$1"
	after=$(set | sed -n "s/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p" | sort)
	# PIPESTATUS: bash sets it after any pipeline ("!" makes one).
	new=$(printf "%s\n" "$after" | grep -v -x -F "$before" | grep -v -x -e before -e after -e PIPESTATUS || true)
	for f in devctl_term_known; do
		if command -v "$f" >/dev/null 2>&1; then new="$new function:$f"; fi
	done
	printf "%s" "$new"' sh "$SCRIPT")
check "no variable or function left behind" "" "$left"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
