#!/bin/sh
# Host-side smoke tests for claim. Fakes dropbearkey/dropbearconvert as stub
# executables on PATH (no real dropbear/crypto needed) and points the script
# at temp paths via its DEVCTL_SSH_* env seams -- no hardware or Yocto build
# required.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/claim"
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

check_contains() {
	# check_contains <description> <haystack> <needle>
	case "$2" in
	*"$3"*)
		pass=$((pass + 1))
		echo "ok - $1"
		;;
	*)
		fail=$((fail + 1))
		echo "NOT OK - $1: expected output to contain [$3]"
		;;
	esac
}

FAKEBIN="$WORK/fakebin"
mkdir -p "$FAKEBIN"

cat > "$FAKEBIN/dropbearkey" <<'FAKE'
#!/bin/sh
# Emulates: dropbearkey -t ed25519 -f <path>   (creates a stub keyfile)
#           dropbearkey -y -f <path>           (prints a stub public line,
#                                                with the same "preamble
#                                                line" shape real dropbearkey
#                                                uses, so the real script's
#                                                `grep '^ssh-'` filtering is
#                                                actually exercised)
if [ "$1" = "-t" ]; then
	touch "$4"
elif [ "$1" = "-y" ]; then
	echo "Public key portion is:"
	echo "ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap"
fi
FAKE
chmod +x "$FAKEBIN/dropbearkey"

cat > "$FAKEBIN/dropbearconvert" <<'FAKE'
#!/bin/sh
# Emulates: dropbearconvert dropbear openssh <in> <out>
cat > "$4" <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
c3R1YmtleQ==
-----END OPENSSH PRIVATE KEY-----
KEY
FAKE
chmod +x "$FAKEBIN/dropbearconvert"

cat > "$FAKEBIN/logger" <<'FAKE'
#!/bin/sh
# Captures logger invocations to a file instead of touching the real
# syslog, so tests can assert on what the script logged.
echo "$*" >> "$DEVCTL_SSH_TEST_LOGGER_CAPTURE"
FAKE
chmod +x "$FAKEBIN/logger"

cat > "$FAKEBIN/sync" <<'FAKE'
#!/bin/sh
# No real flush on the host; tests that care install their own sync stub.
exit 0
FAKE
chmod +x "$FAKEBIN/sync"

fresh_env() {
	rm -rf "$WORK/rootfs" "$WORK/run" "$WORK/etc"
	mkdir -p "$WORK/rootfs" "$WORK/run" "$WORK/etc"
	# DEVCTL_SSH_SSH_DIR deliberately does NOT exist yet after this -- the
	# script itself must create it (mode 0700), so the test can prove that.
	export DEVCTL_SSH_SSH_DIR="$WORK/rootfs/dotssh"
	export DEVCTL_SSH_AUTH_KEYS="$DEVCTL_SSH_SSH_DIR/authorized_keys"
	export DEVCTL_SSH_LOCK_DIR="$WORK/run/devctl-ssh-claim.lock"
	export DEVCTL_SSH_TMP_BASE="$WORK/run"
	export DEVCTL_SSH_DROPBEAR_DEFAULT="$WORK/etc/dropbear-default"
	printf 'DROPBEAR_EXTRA_ARGS=""\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
	# /data is a mount point in a normal boot (see the claim script's guard).
	export DEVCTL_SSH_DATA_DIR=/data
	export DEVCTL_SSH_MOUNTINFO="$WORK/mountinfo"
	printf '%s\n' \
		'22 1 179:2 / / ro,relatime - squashfs /dev/root ro' \
		'30 22 8:3 / /data rw,relatime - ext4 /dev/data rw' > "$DEVCTL_SSH_MOUNTINFO"
	export DEVCTL_SSH_TEST_LOGGER_CAPTURE="$WORK/logger.log"
	: > "$DEVCTL_SSH_TEST_LOGGER_CAPTURE"
	export PATH="$FAKEBIN:$PATH"
}

# --- Test 1: first login claims the device -----------------------------------
fresh_env
OUTPUT=$("$SCRIPT")
check "authorized_keys created with the pubkey line" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "authorized_keys mode is 600" "600" "$(stat -c %a "$DEVCTL_SSH_AUTH_KEYS")"
check "ssh dir mode is 700" "700" "$(stat -c %a "$DEVCTL_SSH_SSH_DIR")"
check "dropbear config gained -s" 'DROPBEAR_EXTRA_ARGS=" -s"' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check_contains "private key banner printed to the session" "$OUTPUT" "BEGIN OPENSSH PRIVATE KEY"
check_contains "one-time warning printed" "$OUTPUT" "ONLY time this key will be shown"
check "temp claim dir cleaned up" "0" \
	"$(find "$WORK/run" -maxdepth 1 -name 'devctl-ssh-claim.*' ! -name 'devctl-ssh-claim.lock' | wc -l)"

# --- Test 2: idempotent -- a second login does not re-claim ------------------
BEFORE_CONF="$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
"$SCRIPT"
check "second run leaves authorized_keys untouched" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "second run does not re-edit dropbear config" "$BEFORE_CONF" "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"

# --- Test 3: a concurrent claim in progress is not re-triggered --------------
# (What it says then is pinned by Test 28.)
fresh_env
mkdir "$DEVCTL_SSH_LOCK_DIR"
"$SCRIPT" 2>/dev/null
check "no authorized_keys created while locked" "0" \
	"$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"

# --- Test 4: does not duplicate -s if the config already has it -------------
# (e.g. a device reset by hand that left -s in place) -- authorized_keys is
# absent, so the guard lets this run through the full claim; the config-edit
# step's own grep -q -- '-s' check must still not double it up.
fresh_env
printf 'DROPBEAR_EXTRA_ARGS="-s"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
"$SCRIPT" >/dev/null
check "does not duplicate -s" 'DROPBEAR_EXTRA_ARGS="-s"' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"

# --- Test 5: the -s guard is anchored to the assignment, not comment noise --
# Regression test: a comment block that itself contains the substring "-s"
# (both literally, and inside "devctl-ssh-bootstrap"). An unanchored
# `grep -q -- '-s'` guard would find that comment text and conclude -s was
# "already present", so the sed that appends it to DROPBEAR_EXTRA_ARGS would
# never run -- password auth would never actually get disabled. This project's
# own file has no comments; the test keeps the guard honest if one is added.
# Confirm -s still lands on the DROPBEAR_EXTRA_ARGS line.
fresh_env
cat > "$DEVCTL_SSH_DROPBEAR_DEFAULT" <<'CONF'
# Root login allowed (this device's SSH access is meant to match serial
# console capability -- overrides upstream's default DROPBEAR_EXTRA_ARGS="-w",
# which disallows it entirely). Password auth stays enabled here until
# devctl-ssh-bootstrap's claim script appends "-s" on the first successful
# login. See docs/superpowers/specs/2026-12-13-base-firmware-design.md (8.7).
DROPBEAR_EXTRA_ARGS=""
CONF
"$SCRIPT" >/dev/null
check "anchored -s guard appends -s despite comment noise containing -s" \
	'DROPBEAR_EXTRA_ARGS=" -s"' "$(grep '^DROPBEAR_EXTRA_ARGS=' "$DEVCTL_SSH_DROPBEAR_DEFAULT")"

# --- Test 6: a keygen failure does not brick the device --------------------
# If `dropbearkey -t` fails outright (e.g. transient error, low entropy at
# first boot), the script must not leave behind an authorized_keys file --
# doing so would satisfy the idempotency guard forever with no valid key
# installed, permanently locking out every future login attempt. It must
# also release the lock (not just fail) so a later attempt can retry.
fresh_env
BROKENBIN="$WORK/brokenbin"
rm -rf "$BROKENBIN"
mkdir -p "$BROKENBIN"
cat > "$BROKENBIN/dropbearkey" <<'FAKE'
#!/bin/sh
# Simulates dropbearkey -t failing outright (e.g. low entropy at boot).
[ "$1" = "-t" ] && exit 1
FAKE
chmod +x "$BROKENBIN/dropbearkey"
RC=0
PATH="$BROKENBIN:$PATH" "$SCRIPT" >/dev/null 2>&1 || RC=$?
check "keygen failure: script exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "keygen failure: no authorized_keys left behind" "0" \
	"$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"
check "keygen failure: lock released for retry" "0" \
	"$([ -e "$DEVCTL_SSH_LOCK_DIR" ] && echo 1 || echo 0)"
check "keygen failure: tmp claim dir cleaned up" "0" \
	"$(find "$WORK/run" -maxdepth 1 -name 'devctl-ssh-claim.*' ! -name 'devctl-ssh-claim.lock' | wc -l)"
"$SCRIPT" >/dev/null
check "retry after keygen failure succeeds" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"

# --- Test 7: an empty extracted pubkey does not brick the device -----------
# If `dropbearkey -y` succeeds but produces no ssh-* line (e.g. corrupted
# key state), the extracted PUBKEY variable is empty. The script must
# refuse to write an empty/broken authorized_keys and must release the lock.
fresh_env
BROKENBIN="$WORK/brokenbin"
rm -rf "$BROKENBIN"
mkdir -p "$BROKENBIN"
cat > "$BROKENBIN/dropbearkey" <<'FAKE'
#!/bin/sh
# Simulates a working keygen but a -y step that yields no ssh-* line.
if [ "$1" = "-t" ]; then
	touch "$4"
elif [ "$1" = "-y" ]; then
	echo "Public key portion is:"
fi
FAKE
chmod +x "$BROKENBIN/dropbearkey"
RC=0
PATH="$BROKENBIN:$PATH" "$SCRIPT" >/dev/null 2>&1 || RC=$?
check "empty pubkey: script exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "empty pubkey: no authorized_keys left behind" "0" \
	"$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"
check "empty pubkey: lock released for retry" "0" \
	"$([ -e "$DEVCTL_SSH_LOCK_DIR" ] && echo 1 || echo 0)"
"$SCRIPT" >/dev/null
check "retry after empty pubkey succeeds" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"

# --- Test 8: a dropbearconvert failure does not brick the device -----------
# authorized_keys is now only written after dropbearconvert (the private-key
# conversion) succeeds, so a failure here (e.g. disk full) must never have
# let authorized_keys through, and must still release the lock for retry.
fresh_env
BROKENBIN="$WORK/brokenbin"
rm -rf "$BROKENBIN"
mkdir -p "$BROKENBIN"
cat > "$BROKENBIN/dropbearconvert" <<'FAKE'
#!/bin/sh
# Simulates dropbearconvert failing after a good keygen (e.g. disk full).
exit 1
FAKE
chmod +x "$BROKENBIN/dropbearconvert"
RC=0
PATH="$BROKENBIN:$PATH" "$SCRIPT" >/dev/null 2>&1 || RC=$?
check "convert failure: script exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "convert failure: no authorized_keys left behind" "0" \
	"$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"
check "convert failure: lock released for retry" "0" \
	"$([ -e "$DEVCTL_SSH_LOCK_DIR" ] && echo 1 || echo 0)"
"$SCRIPT" >/dev/null
check "retry after convert failure succeeds" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"

# --- Test 9: an unwritable ssh dir does not brick the device ---------------
# Mimics the real /root overlay mount (devctl-overlayfs-root) not yet
# being finished when a login races in at boot -- mkdir -p on
# DEVCTL_SSH_SSH_DIR fails, so authorized_keys must never get created and the
# device must not have password auth disabled out from under it. Force the
# failure by pre-creating a plain file at the ssh-dir path itself, so
# `mkdir -p` fails with ENOTDIR.
fresh_env
: > "$DEVCTL_SSH_SSH_DIR"
RC=0
"$SCRIPT" >/dev/null 2>&1 || RC=$?
check "unwritable ssh dir: script exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "unwritable ssh dir: no authorized_keys left behind" "0" \
	"$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"
check "unwritable ssh dir: lock released for retry" "0" \
	"$([ -e "$DEVCTL_SSH_LOCK_DIR" ] && echo 1 || echo 0)"
check "unwritable ssh dir: dropbear config not edited" \
	'DROPBEAR_EXTRA_ARGS=""' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "unwritable ssh dir: tmp claim dir cleaned up" "0" \
	"$(find "$WORK/run" -maxdepth 1 -name 'devctl-ssh-claim.*' ! -name 'devctl-ssh-claim.lock' | wc -l)"
rm -f "$DEVCTL_SSH_SSH_DIR"
"$SCRIPT" >/dev/null
check "retry after unwritable ssh dir succeeds" \
	"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"

# --- Helpers for the tests below -----------------------------------------
REAL_CAT=$(command -v cat)
REAL_SED=$(command -v sed)
REAL_MV=$(command -v mv)
SIGNALS="HUP INT TERM QUIT PIPE ALRM"

exists() { [ -e "$1" ] && echo 1 || echo 0; }

residue() {
	# Number of leftovers of a claim: lock, key temp dir, key temp file.
	n=$(find "$WORK/run" -maxdepth 1 -name 'devctl-ssh-claim.*' | wc -l)
	m=$(find "$WORK/rootfs" -name '.authorized_keys.*' 2>/dev/null | wc -l)
	echo $((n + m))
}

has_s() { grep -q -- '^DROPBEAR_EXTRA_ARGS=.*-s' "$DEVCTL_SSH_DROPBEAR_DEFAULT" && echo 1 || echo 0; }

# stubdir <name>: a fresh directory for stubs that goes first on PATH
stubdir() {
	rm -rf "$WORK/stub-$1"
	mkdir -p "$WORK/stub-$1"
	echo "$WORK/stub-$1"
}

# run_claim <stubdir>: run the claim with the stubs first on PATH; sets RC,
# OUT (stdout) and ERR (stderr)
run_claim() {
	RC=0
	OUT=$(PATH="$1:$PATH" "$SCRIPT" 2>"$WORK/stderr") || RC=$?
	ERR=$(cat "$WORK/stderr")
}

# --- Test 10: the -s edit cannot work: caught before anything is shown ------
# Pre-flight: the arguments file must be writable and its first line must be
# in the quoted form the edit matches. Otherwise nothing is generated, shown
# or installed, and the reason is on stderr.
preflight_fails() {
	# preflight_fails <description>; the arguments file is set up already
	NOSTUB=$(stubdir none)
	run_claim "$NOSTUB"
	check "$1: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "$1: a reason is on stderr" "1" "$([ -n "$ERR" ] && echo 1 || echo 0)"
	case "$OUT" in
	*"PRIVATE KEY"*) check "$1: no key shown" "none" "shown" ;;
	*) check "$1: no key shown" "none" "none" ;;
	esac
	check "$1: no authorized_keys" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	check "$1: nothing left behind" "0" "$(residue)"
}
fresh_env
export DEVCTL_SSH_DROPBEAR_DEFAULT="$WORK/etc/does-not-exist/dropbear-default"
preflight_fails "arguments file missing"
fresh_env
printf 'DROPBEAR_EXTRA_ARGS=-B\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
preflight_fails "unquoted first line"
check "unquoted first line: file untouched" 'DROPBEAR_EXTRA_ARGS=-B' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
fresh_env
printf 'DROPBEAR_EXTRA_ARGS="" # note\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
preflight_fails "trailing text after the closing quote"
# The pre-flight really writes a probe file: BusyBox test -w is always true for
# root, so only a directory that refuses the write can show it. The cases below
# need a non-root user and are skipped, visibly, when the tests run as root.
if [ "$(id -u)" != 0 ]; then
	# The reason printed is the script's own: a failed probe must not end the
	# shell with the shell's message instead (": > file" is a special
	# built-in, and a failed redirection ends a POSIX shell there).
	fresh_env
	chmod 0555 "$WORK/etc"
	preflight_fails "directory of the arguments file not writable"
	check_contains "directory of the arguments file not writable: the script's reason" "$ERR" \
		"cannot edit $DEVCTL_SSH_DROPBEAR_DEFAULT (missing, or its directory is not writable); not claimed"
	chmod 0755 "$WORK/etc"
	fresh_env
	mkdir -p "$DEVCTL_SSH_SSH_DIR"
	chmod 0500 "$DEVCTL_SSH_SSH_DIR"
	preflight_fails ".ssh directory not writable"
	check_contains ".ssh directory not writable: the script's reason" "$ERR" \
		"cannot write to $DEVCTL_SSH_SSH_DIR; not claimed"
	chmod 0700 "$DEVCTL_SSH_SSH_DIR"
else
	echo "SKIP - read-only directory pre-flight cases: running as root, the mode bits do not apply"
fi

# --- Test 13: the edit fails after the pre-flight passed: key rolled back --
fresh_env
S=$(stubdir noopsed)
cat > "$S/sed" <<'FAKE'
#!/bin/sh
# The edit silently does nothing.
exit 0
FAKE
chmod +x "$S/sed"
run_claim "$S"
check "no-op edit: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "no-op edit: the key is removed again" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
check "no-op edit: no -s" "0" "$(has_s)"
check_contains "no-op edit: stderr says the key is NOT valid" "$ERR" "NOT valid"
case "$OUT" in
*"now disabled"*) check "no-op edit: stdout does not claim password login is disabled" "ok" "claimed" ;;
*) check "no-op edit: stdout does not claim password login is disabled" "ok" "ok" ;;
esac
check "no-op edit: nothing left behind" "0" "$(residue)"
run_claim "$(stubdir none)"
check "no-op edit: the next login claims" "ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "no-op edit: the next login adds -s" "1" "$(has_s)"

# --- Test 14: a signal while the key is printed leaves the device unclaimed -
for sig in $SIGNALS; do
	fresh_env
	S=$(stubdir "print-$sig")
	cat > "$S/cat" <<FAKE
#!/bin/sh
# The session drops while the private key is being printed.
case "\$1" in
*.openssh) kill -$sig \$PPID; exit 0 ;;
esac
exec $REAL_CAT "\$@"
FAKE
	chmod +x "$S/cat"
	run_claim "$S"
	check "SIG$sig while printing: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
	check "SIG$sig while printing: no authorized_keys" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	check "SIG$sig while printing: no -s" "0" "$(has_s)"
	check "SIG$sig while printing: no lock or tmp dir left" "0" "$(residue)"
	run_claim "$(stubdir none)"
	check "SIG$sig while printing: the next run claims" \
		"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
	check "SIG$sig while printing: the next run adds -s" "1" "$(has_s)"
done

# --- Test 15: a failed print installs nothing --------------------------------
fresh_env
S=$(stubdir failcat)
cat > "$S/cat" <<FAKE
#!/bin/sh
case "\$1" in
*.openssh) exit 1 ;;
esac
exec $REAL_CAT "\$@"
FAKE
chmod +x "$S/cat"
run_claim "$S"
check "print fails: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "print fails: no authorized_keys" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
check "print fails: no -s" "0" "$(has_s)"
check "print fails: nothing left behind" "0" "$(residue)"

# --- Test 16: a signal after the edit keeps the key --------------------------
for sig in $SIGNALS; do
	fresh_env
	S=$(stubdir "after-$sig")
	cat > "$S/sed" <<FAKE
#!/bin/sh
# The edit is applied, then the session drops.
$REAL_SED "\$@" || exit 1
kill -$sig \$PPID
exit 0
FAKE
	chmod +x "$S/sed"
	run_claim "$S"
	check "SIG$sig after the edit: authorized_keys kept" \
		"ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
	check "SIG$sig after the edit: -s kept" "1" "$(has_s)"
	check "SIG$sig after the edit: no lock or tmp dir left" "0" "$(residue)"
done

# --- Test 17: roll-back decides by reading the arguments file ---------------
# A signal right after the key is installed. With -s absent the key goes;
# with -s already in the file the key must stay: removing it would lock SSH out.
for mode in absent present; do
	fresh_env
	[ "$mode" = present ] && printf 'DROPBEAR_EXTRA_ARGS=" -B -s"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
	S=$(stubdir "mv-$mode")
	cat > "$S/mv" <<FAKE
#!/bin/sh
$REAL_MV "\$@" || exit 1
kill -HUP \$PPID
exit 0
FAKE
	chmod +x "$S/mv"
	run_claim "$S"
	if [ "$mode" = absent ]; then
		check "signal after install, -s absent: key rolled back" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	else
		check "signal after install, -s present: key stays" "1" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	fi
	check "signal after install, -s $mode: nothing left behind" "0" "$(residue)"
done

# --- Test 18: the confirmation comes last, once ------------------------------
fresh_env
run_claim "$(stubdir none)"
check "success: exits zero" "0" "$RC"
check "success: 'now disabled' appears exactly once" "1" "$(printf '%s\n' "$OUT" | grep -c 'now disabled')"
case "${OUT%%END OPENSSH PRIVATE KEY*}" in
*"now disabled"*) check "success: confirmation only after the key block" "after" "before" ;;
*) check "success: confirmation only after the key block" "after" "after" ;;
esac
check "success: nothing on stderr" "" "$ERR"
check "success: nothing left behind" "0" "$(residue)"

# --- Test 19: a key installed with password login still on is reported ------
fresh_env
mkdir -p "$DEVCTL_SSH_SSH_DIR"
echo "ssh-ed25519 AAAAhandmade" > "$DEVCTL_SSH_AUTH_KEYS"
run_claim "$(stubdir none)"
check "key without -s: exits zero" "0" "$RC"
check_contains "key without -s: warning on stderr" "$ERR" "password login is still ON"
# The advice depends on whether the owner holds the private key (Test 27).
check_contains "key without -s: warning says how to turn it off" "$ERR" \
	"add -s to DROPBEAR_EXTRA_ARGS in $DEVCTL_SSH_DROPBEAR_DEFAULT to turn password login off"
check "key without -s: key file untouched" "ssh-ed25519 AAAAhandmade" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "key without -s: arguments file untouched" 'DROPBEAR_EXTRA_ARGS=""' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "key without -s: nothing on stdout" "" "$OUT"
printf 'DROPBEAR_EXTRA_ARGS=" -s"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
run_claim "$(stubdir none)"
check "key with -s: silent" "" "$OUT$ERR"
check "key with -s: exits zero" "0" "$RC"

# --- Test 20: a failure writing the key file leaves nothing -------------------
fresh_env
S=$(stubdir failchmod)
cat > "$S/chmod" <<'FAKE'
#!/bin/sh
exit 1
FAKE
chmod +x "$S/chmod"
run_claim "$S"
check "key file write fails: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "key file write fails: no authorized_keys" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
check "key file write fails: no temporary key file" "0" "$(residue)"
check "key file write fails: no -s" "0" "$(has_s)"

# --- Test 11: the image's argument line gains -s once; other lines stay ------
# The allow-empty-password feature puts -B into the arguments, and this
# project's file has a second line for the host key directory.
fresh_env
printf 'DROPBEAR_EXTRA_ARGS=" -B"\nDROPBEAR_RSAKEY_DIR=/etc/dropbear\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
"$SCRIPT" >/dev/null
check "args gain -s" 'DROPBEAR_EXTRA_ARGS=" -B -s"' "$(sed -n 1p "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "key dir line untouched" 'DROPBEAR_RSAKEY_DIR=/etc/dropbear' "$(sed -n 2p "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "file still has exactly two lines" "2" "$(wc -l < "$DEVCTL_SSH_DROPBEAR_DEFAULT")"

# --- Test 12: no claim unless /data is a mount point ------------------------
# In a degraded boot nothing is persistent: a claim there would be lost at the
# next boot, which would come back with an empty root password. Nothing may be
# created, edited or printed, and no lock may be left. /data2 is not /data.
fresh_env
printf '%s\n' '22 1 179:2 / / ro,relatime - squashfs /dev/root ro' \
	'31 22 8:4 / /data2 rw,relatime - ext4 /dev/other rw' > "$DEVCTL_SSH_MOUNTINFO"
OUTPUT=$("$SCRIPT" 2>&1) || true
check "no /data mount: no authorized_keys" "0" "$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"
check "no /data mount: no ssh dir" "0" "$([ -e "$DEVCTL_SSH_SSH_DIR" ] && echo 1 || echo 0)"
check "no /data mount: dropbear config untouched" 'DROPBEAR_EXTRA_ARGS=""' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "no /data mount: no lock left" "0" "$([ -e "$DEVCTL_SSH_LOCK_DIR" ] && echo 1 || echo 0)"
case "$OUTPUT" in
*"PRIVATE KEY"*) check "no /data mount: no key printed" "none" "printed" ;;
*) check "no /data mount: no key printed" "none" "none" ;;
esac
# An unreadable mount table counts as "not mounted".
rm -f "$DEVCTL_SSH_MOUNTINFO"
"$SCRIPT" >/dev/null 2>&1 || true
check "no mount table: no authorized_keys" "0" "$([ -e "$DEVCTL_SSH_AUTH_KEYS" ] && echo 1 || echo 0)"

# ============ Two sessions, the clean-up, flushing, the -s check ============

# --- Test 21: the roll-back and a second session cannot lose each other's key
# A: its session drops (HUP) before the edit, so it rolls back. B passed the
# "no key yet" look before A's key was moved into place and takes the lock
# only after A let go of it. Stubs only add waits (bounded: nothing can hang).
RACEFAKE="$WORK/racefake"
rm -rf "$RACEFAKE"; mkdir -p "$RACEFAKE"
cat > "$RACEFAKE/dropbearkey" <<'FAKE'
#!/bin/sh
# Each claim gets its own public key, named after its temporary directory.
if [ "$1" = "-t" ]; then touch "$4"; else
	echo "Public key portion is:"
	echo "ssh-ed25519 AAAAkey-$(basename "$(dirname "$3")")"
fi
FAKE
chmod +x "$RACEFAKE/dropbearkey"
REAL_RM=$(command -v rm)
REAL_MKDIR=$(command -v mkdir)

race_stubs() {
	# race_stubs <hup: 1 when A's session drops before the edit>
	rm -rf "$WORK/stubA" "$WORK/stubB" "$WORK/mark"
	mkdir -p "$WORK/stubA" "$WORK/stubB" "$WORK/mark"
	cat > "$WORK/stubA/mv" <<FAKE
#!/bin/sh
i=0; while [ ! -e "$WORK/mark/B_checked" ] && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i+1)); done
exec $REAL_MV "\$@"
FAKE
	if [ "$1" = 1 ]; then
		printf '#!/bin/sh\nkill -HUP $PPID\nexit 0\n' > "$WORK/stubA/sed"
		# Slow clean-up: waits (at most 2 s) for B to have moved its key into place.
		cat > "$WORK/stubA/rm" <<FAKE
#!/bin/sh
case "\$*" in *"/.authorized_keys."*)
	i=0; while [ ! -e "$WORK/mark/B_installed" ] && [ \$i -lt 20 ]; do sleep 0.1; i=\$((i+1)); done ;;
esac
exec $REAL_RM "\$@"
FAKE
	fi
	# B stalls between its look at the key file and taking the lock, until the lock is free.
	cat > "$WORK/stubB/mkdir" <<FAKE
#!/bin/sh
if [ \$# -eq 1 ] && [ "\$1" = "$DEVCTL_SSH_LOCK_DIR" ]; then
	touch "$WORK/mark/B_checked"
	i=0; while [ -e "\$1" ] && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i+1)); done
fi
exec $REAL_MKDIR "\$@"
FAKE
	cat > "$WORK/stubB/mv" <<FAKE
#!/bin/sh
$REAL_MV "\$@" || exit 1
touch "$WORK/mark/B_installed"
sleep 1
FAKE
	chmod +x "$WORK"/stubA/* "$WORK"/stubB/*
}

race_run() {
	PATH="$WORK/stubA:$RACEFAKE:$PATH" "$SCRIPT" >"$WORK/A.out" 2>"$WORK/A.err" &
	RA=$!
	i=0
	while [ ! -d "$DEVCTL_SSH_LOCK_DIR" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
	PATH="$WORK/stubB:$RACEFAKE:$PATH" "$SCRIPT" >"$WORK/B.out" 2>"$WORK/B.err" &
	RB=$!
	RCA=0; wait "$RA" || RCA=$?
	RCB=0; wait "$RB" || RCB=$?
}

fresh_env
race_stubs 1
race_run
if [ "$(has_s)" = 1 ]; then
	check "race, A rolled back: -s is never present without a key" "1" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
else
	check "race, A rolled back: -s is never present without a key" "ok" "ok"
fi
check "race, A rolled back: A exits non-zero" "1" "$([ "$RCA" -ne 0 ] && echo 1 || echo 0)"
check "race, A rolled back: B claims with its own key" \
	"ssh-ed25519 AAAAkey-devctl-ssh-claim.$RB" "$(cat "$DEVCTL_SSH_AUTH_KEYS" 2>/dev/null || true)"
check "race, A rolled back: B turned password login off" "1" "$(has_s)"
check "race, A rolled back: nothing left behind" "0" "$(residue)"

# A completes; B (which passed its first look before A's key existed) takes the
# lock afterwards and must find A's key, not make a second one.
fresh_env
race_stubs 0
race_run
check "race, A completes: A exits zero" "0" "$RCA"
check "race, A completes: the first key is still the one installed" \
	"ssh-ed25519 AAAAkey-devctl-ssh-claim.$RA" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "race, A completes: B shows no key" "" "$(cat "$WORK/B.out")"
check "race, A completes: B exits zero" "0" "$RCB"
check "race, A completes: password login is off" "1" "$(has_s)"
check "race, A completes: nothing left behind" "0" "$(residue)"

# --- Test 22: the lock is still held when the roll-back removes the key -----
fresh_env
S=$(stubdir lockrec)
printf '#!/bin/sh\nkill -HUP $PPID\nexit 0\n' > "$S/sed"
cat > "$S/rm" <<FAKE
#!/bin/sh
case "\$*" in
*"/.authorized_keys."*) ;;
*authorized_keys*) [ -d "$DEVCTL_SSH_LOCK_DIR" ] && echo lock=held >> "$WORK/rm.rec" || echo lock=free >> "$WORK/rm.rec" ;;
esac
exec $REAL_RM "\$@"
FAKE
chmod +x "$S/sed" "$S/rm"
rm -f "$WORK/rm.rec"
run_claim "$S"
check "roll-back removes the key while the lock is held" "lock=held" "$(cat "$WORK/rm.rec" 2>/dev/null || echo none)"
check "roll-back: the lock is gone afterwards" "0" "$(exists "$DEVCTL_SSH_LOCK_DIR")"

# --- Test 23: clean-up runs once on a signal, and says which state it left --
fresh_env
S=$(stubdir once)
cat > "$S/cat" <<FAKE
#!/bin/sh
case "\$1" in
*.openssh) kill -HUP \$PPID; exit 0 ;;
esac
exec $REAL_CAT "\$@"
FAKE
cat > "$S/rm" <<FAKE
#!/bin/sh
[ "\$1" = "-rf" ] && echo "\$*" >> "$WORK/rmrf.rec"
exec $REAL_RM "\$@"
FAKE
chmod +x "$S/cat" "$S/rm"
rm -f "$WORK/rmrf.rec"
run_claim "$S"
check "signal: clean-up ran once" "1" "$(wc -l < "$WORK/rmrf.rec")"
check_contains "signal before the key was installed: says not claimed" "$ERR" "not claimed, the key shown is NOT valid, the next login tries again"

fresh_env
S=$(stubdir claimedmsg)
cat > "$S/sed" <<FAKE
#!/bin/sh
$REAL_SED "\$@" || exit 1
kill -HUP \$PPID
exit 0
FAKE
chmod +x "$S/sed"
run_claim "$S"
check_contains "signal after -s was written: says claimed" "$ERR" "claimed: the key shown is valid and password login is off"

# --- Test 24: the banner is true on every path ------------------------------
fresh_env
run_claim "$(stubdir none)"
check_contains "banner: says a confirming line follows" "$OUT" "confirming line"
case "$OUT" in
*"NOT valid"*) check "banner: does not call the key invalid" "ok" "says NOT valid" ;;
*) check "banner: does not call the key invalid" "ok" "ok" ;;
esac

# --- Test 25: sync twice, in the right places --------------------------------
fresh_env
S=$(stubdir sync)
rm -f "$WORK/sync.rec" "$WORK/sync.count"
cat > "$S/sync" <<FAKE
#!/bin/sh
n=\$(cat "$WORK/sync.count" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n > "$WORK/sync.count"
k=0; [ -s "$DEVCTL_SSH_AUTH_KEYS" ] && k=1
s=0; grep -q -- ' -s' "$DEVCTL_SSH_DROPBEAR_DEFAULT" && s=1
d=0; grep -q 'now disabled' "$WORK/out.sync" && d=1
echo "sync\$n key=\$k s=\$s disabled-printed=\$d" >> "$WORK/sync.rec"
exit 0
FAKE
chmod +x "$S/sync"
RC=0; PATH="$S:$PATH" "$SCRIPT" >"$WORK/out.sync" 2>/dev/null || RC=$?
check "sync: called twice, first with the key in place and no -s, then with -s" \
	"sync1 key=1 s=0 disabled-printed=0 sync2 key=1 s=1 disabled-printed=0" "$(tr '\n' ' ' < "$WORK/sync.rec" | sed 's/ $//')"
check "sync: 'now disabled' printed after the second" "1" "$(grep -c 'now disabled' "$WORK/out.sync")"

fresh_env
S=$(stubdir syncfail1)
printf '#!/bin/sh\nexit 1\n' > "$S/sync"
chmod +x "$S/sync"
run_claim "$S"
check "first sync fails: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "first sync fails: key rolled back" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
check "first sync fails: no -s" "0" "$(has_s)"
check "first sync fails: nothing left behind" "0" "$(residue)"
case "$OUT" in
*"now disabled"*) check "first sync fails: no confirmation" "ok" "confirmed" ;;
*) check "first sync fails: no confirmation" "ok" "ok" ;;
esac

fresh_env
S=$(stubdir syncfail2)
rm -f "$WORK/sync.count"
cat > "$S/sync" <<FAKE
#!/bin/sh
n=\$(cat "$WORK/sync.count" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n > "$WORK/sync.count"
[ \$n -lt 2 ]
FAKE
chmod +x "$S/sync"
run_claim "$S"
check "second sync fails: exits non-zero" "1" "$([ "$RC" -ne 0 ] && echo 1 || echo 0)"
check "second sync fails: key kept" "ssh-ed25519 AAAAstubkey stub@devctl-ssh-bootstrap" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "second sync fails: -s stays" "1" "$(has_s)"
check_contains "second sync fails: owner told to check" "$ERR" "check"
case "$OUT" in
*"now disabled"*) check "second sync fails: no confirmation" "ok" "confirmed" ;;
*) check "second sync fails: no confirmation" "ok" "ok" ;;
esac

# --- Test 26: "-s present" means -s as a whole argument ----------------------
fresh_env
printf 'DROPBEAR_EXTRA_ARGS="-B -P /run/dropbear-sshd.pid"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
run_claim "$(stubdir none)"
check "-s inside another argument: the claim adds -s" \
	'DROPBEAR_EXTRA_ARGS="-B -P /run/dropbear-sshd.pid -s"' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "-s inside another argument: claimed" "0" "$RC"

# Same for the warning at a later login: a key and no real -s.
fresh_env
mkdir -p "$DEVCTL_SSH_SSH_DIR"
echo "ssh-ed25519 AAAAhandmade" > "$DEVCTL_SSH_AUTH_KEYS"
printf 'DROPBEAR_EXTRA_ARGS="-P /run/dropbear-sshd.pid"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
run_claim "$(stubdir none)"
check_contains "-s only inside another argument: later login warns" "$ERR" "password login is still ON"

# Exactly one DROPBEAR_EXTRA_ARGS line is required.
fresh_env
printf 'DROPBEAR_EXTRA_ARGS=" -B"\nDROPBEAR_EXTRA_ARGS=" -B -w"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
preflight_fails "two DROPBEAR_EXTRA_ARGS lines"
fresh_env
printf '# no assignment here\nDROPBEAR_RSAKEY_DIR=/etc/dropbear\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
preflight_fails "no DROPBEAR_EXTRA_ARGS line"

# ============= Advice without -s, the lock, the roll-back flush =============

# --- Test 27: the advice for a key without -s depends on the private key ----
# An owner told "the key shown is NOT valid" may have discarded it; -s with a
# key nobody holds locks SSH out. So "add -s" is said only for an owner who
# holds the private key, and the other way out is said as well.
fresh_env
mkdir -p "$DEVCTL_SSH_SSH_DIR"
echo "ssh-ed25519 AAAAhandmade" > "$DEVCTL_SSH_AUTH_KEYS"
run_claim "$(stubdir none)"
check_contains "key without -s: with the private key, add -s" "$ERR" \
	"If you hold the private key for $DEVCTL_SSH_AUTH_KEYS, add -s to DROPBEAR_EXTRA_ARGS in $DEVCTL_SSH_DROPBEAR_DEFAULT to turn password login off."
check_contains "key without -s: without it, remove the key file and log in again" "$ERR" \
	"If you do not, leave -s out: remove $DEVCTL_SSH_AUTH_KEYS and log in again over SSH to be given a new key."
check "key without -s: no line says to add -s unless the private key is held" "0" \
	"$(printf '%s\n' "$ERR" | grep -i 'add -s' | grep -vc 'If you hold the private key' || true)"

# --- Test 28: a lock that cannot be taken is reported on one line -----------
# Another session is claiming, or a claim was cut off (SIGKILL, or a signal
# that came before the lock was recorded): without a line every later login
# would end silently until a restart. A claimed device stays silent.
LOCK_ADVICE="another session is claiming this device; if none is, restarting the device clears the lock."
fresh_env
mkdir "$DEVCTL_SSH_LOCK_DIR"
run_claim "$(stubdir none)"
check "lock taken, no key: exits zero" "0" "$RC"
check "lock taken, no key: says so, on one line" \
	"devctl-ssh-claim: could not take the claim lock $DEVCTL_SSH_LOCK_DIR: $LOCK_ADVICE" "$ERR"
check "lock taken, no key: nothing on stdout" "" "$OUT"
check "lock taken, no key: no authorized_keys" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
check "lock taken, no key: the lock is left alone" "1" "$(exists "$DEVCTL_SSH_LOCK_DIR")"

# The first look: a key without -s while the lock is taken is another
# session's claim between installing its key and adding -s (or one cut off
# there), not a key installed by hand: no "password login is still ON".
fresh_env
mkdir -p "$DEVCTL_SSH_SSH_DIR"
echo "ssh-ed25519 AAAAother" > "$DEVCTL_SSH_AUTH_KEYS"
mkdir "$DEVCTL_SSH_LOCK_DIR"
run_claim "$(stubdir none)"
check "key, no -s, lock taken: says the lock exists, and nothing else" \
	"devctl-ssh-claim: the claim lock $DEVCTL_SSH_LOCK_DIR exists: $LOCK_ADVICE" "$ERR"
check "key, no -s, lock taken: exits zero" "0" "$RC"
check "key, no -s, lock taken: key file untouched" "ssh-ed25519 AAAAother" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
check "key, no -s, lock taken: arguments file untouched" 'DROPBEAR_EXTRA_ARGS=""' "$(cat "$DEVCTL_SSH_DROPBEAR_DEFAULT")"
check "key, no -s, lock taken: the lock is left alone" "1" "$(exists "$DEVCTL_SSH_LOCK_DIR")"
printf 'DROPBEAR_EXTRA_ARGS=" -s"\n' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
run_claim "$(stubdir none)"
check "claimed, lock taken: silent" "" "$OUT$ERR"
check "claimed, lock taken: exits zero" "0" "$RC"

# The lock is taken between the first look (no key yet) and this session's
# mkdir, by a claim that has finished (key and -s) or is still under way.
for state in finished underway; do
	fresh_env
	S=$(stubdir "lockrace-$state")
	args='DROPBEAR_EXTRA_ARGS=""'
	[ "$state" = finished ] && args='DROPBEAR_EXTRA_ARGS=" -s"'
	cat > "$S/mkdir" <<FAKE
#!/bin/sh
if [ \$# -eq 1 ] && [ "\$1" = "$DEVCTL_SSH_LOCK_DIR" ]; then
	$REAL_MKDIR -p "$DEVCTL_SSH_SSH_DIR" "\$1"
	echo "ssh-ed25519 AAAAother" > "$DEVCTL_SSH_AUTH_KEYS"
	printf '%s\n' '$args' > "$DEVCTL_SSH_DROPBEAR_DEFAULT"
fi
exec $REAL_MKDIR "\$@"
FAKE
	chmod +x "$S/mkdir"
	run_claim "$S"
	check "lock taken by a claim $state meanwhile: exits zero" "0" "$RC"
	check "lock taken by a claim $state meanwhile: no key of its own" "ssh-ed25519 AAAAother" "$(cat "$DEVCTL_SSH_AUTH_KEYS")"
	check "lock taken by a claim $state meanwhile: nothing on stdout" "" "$OUT"
	if [ "$state" = finished ]; then
		check "lock taken by a claim finished meanwhile: silent" "" "$ERR"
	else
		check "lock taken by a claim under way: says so" \
			"devctl-ssh-claim: could not take the claim lock $DEVCTL_SSH_LOCK_DIR: $LOCK_ADVICE" "$ERR"
	fi
done

# --- Test 29: the roll-back flushes the removal of the key -----------------
# Otherwise the key can come back after a power cut, without -s. The flush
# comes after the removal and before the lock is released.
for how in edit-fails signal; do
	fresh_env
	S=$(stubdir "rbsync-$how")
	if [ "$how" = edit-fails ]; then
		printf '#!/bin/sh\nexit 0\n' > "$S/sed"
	else
		printf '#!/bin/sh\n%s "$@" || exit 1\nkill -HUP $PPID\nexit 0\n' "$REAL_MV" > "$S/mv"
	fi
	cat > "$S/sync" <<FAKE
#!/bin/sh
k=0; [ -e "$DEVCTL_SSH_AUTH_KEYS" ] && k=1
l=free; [ -d "$DEVCTL_SSH_LOCK_DIR" ] && l=held
echo "key=\$k lock=\$l" >> "$WORK/rbsync.rec"
exit 0
FAKE
	chmod +x "$S"/*
	rm -f "$WORK/rbsync.rec"
	run_claim "$S"
	check "roll-back ($how): the key is removed" "0" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	check "roll-back ($how): flushed after the removal, with the lock held" "key=0 lock=held" \
		"$(tail -n 1 "$WORK/rbsync.rec" 2>/dev/null || echo none)"
	check "roll-back ($how): nothing left behind" "0" "$(residue)"
done

# --- Test 30: a signal while the lock is being taken leaves no lock ----------
# The six signals are ignored from just before the lock's mkdir until LOCKED=1
# is set: before, a signal in between ran the clean-up with LOCKED=0, which
# left the lock behind and silenced every later login until a restart.
for sig in $SIGNALS; do
	fresh_env
	S=$(stubdir "lock-$sig")
	cat > "$S/mkdir" <<FAKE
#!/bin/sh
if [ \$# -eq 1 ] && [ "\$1" = "$DEVCTL_SSH_LOCK_DIR" ]; then
	$REAL_MKDIR "\$1" || exit 1
	kill -$sig \$PPID
	exit 0
fi
exec $REAL_MKDIR "\$@"
FAKE
	chmod +x "$S/mkdir"
	run_claim "$S"
	check "SIG$sig while the lock is taken: no lock or temporary file left" "0" "$(residue)"
	if [ "$(has_s)" = 1 ]; then
		check "SIG$sig while the lock is taken: never -s without a key" "1" "$(exists "$DEVCTL_SSH_AUTH_KEYS")"
	else
		check "SIG$sig while the lock is taken: never -s without a key" "ok" "ok"
	fi
done

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
