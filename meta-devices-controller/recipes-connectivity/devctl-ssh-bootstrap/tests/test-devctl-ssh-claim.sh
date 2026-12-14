#!/bin/sh
# Host-side smoke tests for the devctl-ssh-claim.sh profile.d trigger. Forces
# interactive mode via `sh -i` (verified to reliably set $- to include 'i'
# across shells) and fakes the claim binary as a marker-writing stub via
# DEVCTL_SSH_CLAIM_BIN -- no real claim script, hardware, or root privileges
# needed. DEVCTL_SSH_CLAIM_UID lets tests simulate root/non-root without
# actually running as root.
set -eu

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/files/devctl-ssh-claim.sh"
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

MARKER="$WORK/claim-invoked"
cat > "$WORK/claim-stub" <<'FAKE'
#!/bin/sh
touch "$DEVCTL_SSH_TEST_MARKER"
FAKE
chmod +x "$WORK/claim-stub"

marker_exists() {
	[ -e "$MARKER" ] && echo 1 || echo 0
}

# --- Test 1: interactive + root + SSH session -> claim invoked -------------
rm -f "$MARKER"
env DEVCTL_SSH_CLAIM_UID=0 SSH_CONNECTION="10.0.0.5 51000 10.0.0.1 22" \
	DEVCTL_SSH_CLAIM_BIN="$WORK/claim-stub" DEVCTL_SSH_TEST_MARKER="$MARKER" \
	sh -i "$SCRIPT" >/dev/null 2>&1 || true
check "root + SSH session: claim invoked" "1" "$(marker_exists)"

# --- Test 2: interactive + root + NO SSH session (serial) -> not invoked ---
# -u SSH_CONNECTION: must not just omit setting it, but actively clear it --
# otherwise running this suite from inside an actual SSH session would leak
# the real SSH_CONNECTION through and silently invalidate this test.
rm -f "$MARKER"
env -u SSH_CONNECTION DEVCTL_SSH_CLAIM_UID=0 \
	DEVCTL_SSH_CLAIM_BIN="$WORK/claim-stub" DEVCTL_SSH_TEST_MARKER="$MARKER" \
	sh -i "$SCRIPT" >/dev/null 2>&1 || true
check "root + serial (no SSH_CONNECTION): claim NOT invoked" "0" "$(marker_exists)"

# --- Test 3: interactive + non-root + SSH session -> not invoked -----------
rm -f "$MARKER"
env DEVCTL_SSH_CLAIM_UID=1000 SSH_CONNECTION="10.0.0.5 51000 10.0.0.1 22" \
	DEVCTL_SSH_CLAIM_BIN="$WORK/claim-stub" DEVCTL_SSH_TEST_MARKER="$MARKER" \
	sh -i "$SCRIPT" >/dev/null 2>&1 || true
check "non-root + SSH session: claim NOT invoked" "0" "$(marker_exists)"

# --- Test 4: non-interactive + root + SSH session -> not invoked -----------
rm -f "$MARKER"
env DEVCTL_SSH_CLAIM_UID=0 SSH_CONNECTION="10.0.0.5 51000 10.0.0.1 22" \
	DEVCTL_SSH_CLAIM_BIN="$WORK/claim-stub" DEVCTL_SSH_TEST_MARKER="$MARKER" \
	sh "$SCRIPT" >/dev/null 2>&1 || true
check "non-interactive (e.g. scp): claim NOT invoked" "0" "$(marker_exists)"

echo "----"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
