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
fresh_env
mkdir "$DEVCTL_SSH_LOCK_DIR"
"$SCRIPT"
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
if [ "$(id -u)" != 0 ]; then
	fresh_env
	chmod 0444 "$DEVCTL_SSH_DROPBEAR_DEFAULT"
	preflight_fails "arguments file not writable"
	chmod 0644 "$DEVCTL_SSH_DROPBEAR_DEFAULT"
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
check_contains "key without -s: warning says how to turn it off" "$ERR" "-s"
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

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
