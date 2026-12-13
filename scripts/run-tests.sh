#!/bin/sh
# Host tests: no board and no Yocto build needed. Runs three groups and exits
# non-zero if any of them fails; a group that has no tests yet passes.
#  1. shell tests: every meta-devices-controller/**/tests/test-*.sh, run with sh;
#  2. Python unit tests under meta-devices-controller/lib (unittest discovery);
#  3. the layer lint, scripts/lint-layer.sh.
set -eu

cd "$(dirname "$0")/.."

LAYER=meta-devices-controller
failed=""

# --- 1. Shell tests ----------------------------------------------------------
echo "== shell tests"
shell_tests=$(find "$LAYER" -type f -path '*/tests/*' -name 'test-*.sh' | sort)
count=0
while IFS= read -r t; do
	# Only tests that sit directly in a directory named "tests".
	[ -n "$t" ] && [ "$(basename "$(dirname "$t")")" = tests ] || continue
	count=$((count + 1))
	echo "-- $t"
	if ! sh "$t"; then
		failed="$failed $t"
	fi
done <<EOF
$shell_tests
EOF
[ "$count" -gt 0 ] || echo "no shell tests yet"

# --- 2. Python unit tests ----------------------------------------------------
# -B keeps __pycache__ out of the source tree. unittest exits 5 when it finds
# no tests at all (Python 3.12 and later); an empty group passes.
echo "== python tests"
rc=5
if [ -d "$LAYER/lib" ]; then
	rc=0
	out=$(python3 -B -m unittest discover -s "$LAYER/lib" -t "$LAYER/lib" 2>&1) || rc=$?
fi
case "$rc" in
	0) printf '%s\n' "$out" ;;
	5) echo "no Python tests yet" ;;
	*) printf '%s\n' "$out"; failed="$failed python" ;;
esac

# --- 3. Layer lint -----------------------------------------------------------
echo "== lint"
if ! sh scripts/lint-layer.sh; then
	failed="$failed lint"
fi

echo
if [ -n "$failed" ]; then
	echo "run-tests: FAIL:$failed"
	exit 1
fi
echo "run-tests: PASS"
