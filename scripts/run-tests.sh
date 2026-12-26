#!/bin/sh
# Host tests: no board and no Yocto build needed. Runs three groups and exits
# non-zero if any of them fails, or if it finds no shell test or no Python
# test (a group that is found empty means the tests are not where they belong).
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
	# Some tests send signals to the scripts. A shell cannot restore a signal
	# that was ignored when it started (GitHub's runner ignores SIGPIPE, a
	# background job SIGINT and SIGQUIT), so env (GNU) resets them all.
	if ! env --default-signal sh "$t"; then
		failed="$failed $t"
	fi
done <<EOF
$shell_tests
EOF
if [ "$count" -eq 0 ]; then
	echo "no shell tests found under $LAYER/**/tests/"
	failed="$failed shell(none)"
fi

# --- 2. Python unit tests ----------------------------------------------------
# -B keeps __pycache__ out of the source tree. The group fails when there is
# no test module (test*.py, unittest's pattern) under the lib directory, and
# when unittest finds no test (it exits 5, Python 3.12 and later).
echo "== python tests"
if [ -d "$LAYER/lib" ] && [ -n "$(find "$LAYER/lib" -type f -name 'test*.py')" ]; then
	rc=0
	out=$(python3 -B -m unittest discover -s "$LAYER/lib" -t "$LAYER/lib" 2>&1) || rc=$?
	printf '%s\n' "$out"
	case "$rc" in
		0) ;;
		5) echo "unittest found no Python tests under $LAYER/lib"; failed="$failed python(none)" ;;
		*) failed="$failed python" ;;
	esac
else
	echo "no Python tests found under $LAYER/lib"
	failed="$failed python(none)"
fi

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
