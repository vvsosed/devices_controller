#!/bin/sh
# Static checks on our layer and scripts; run by scripts/run-tests.sh.
# Exits non-zero, naming file and line, when it finds any of:
#  1. a fixed disk node (sdX or mmcblkN under /dev) in meta-devices-controller/
#     or scripts/, outside directories named "tests": partitions are found by
#     GPT name or partition UUID, never by device node;
#  2. a WORKDIR-relative path in a .bb or .bbappend of the layer: Wrynose
#     unpacks sources to UNPACKDIR;
#  3. a file tracked by git under meta-devices-controller/files/keys/, or any
#     tracked file named wifi-credentials.env: secrets never enter git.
# The working tree is scanned for 1 and 2 (untracked files included); the git
# index is checked for 3.
set -eu

cd "$(dirname "$0")/.."

LAYER=meta-devices-controller
failed=0

report() {
	# report <what is wrong> <findings, one per line; empty means none>
	[ -n "$2" ] || return 0
	failed=1
	echo "lint: $1:"
	printf '%s\n' "$2" | sed 's/^/  /'
}

scan_dirs=""
for dir in "$LAYER" scripts; do
	if [ -d "$dir" ]; then
		scan_dirs="$scan_dirs $dir"
	fi
done

# 1. Fixed disk nodes. grep exits 1 when a batch has no match, hence "|| true".
#    /dev/null as an extra file makes grep always print the file name.
disk_nodes=""
if [ -n "$scan_dirs" ]; then
	# shellcheck disable=SC2086 # scan_dirs is a list of fixed directory names
	disk_nodes=$(find $scan_dirs -type d -name tests -prune -o -type f \
		-exec grep -nE '/dev/(sd[a-z]|mmcblk)' /dev/null {} + || true)
fi
report "fixed disk node (find partitions by GPT name or PARTUUID)" "$disk_nodes"

# 2. WORKDIR-relative paths in recipes.
workdir_paths=""
if [ -d "$LAYER" ]; then
	# shellcheck disable=SC2016 # the literal text ${WORKDIR}/ is searched for
	workdir_paths=$(find "$LAYER" -type f \( -name '*.bb' -o -name '*.bbappend' \) \
		-exec grep -nF '${WORKDIR}/' /dev/null {} + || true)
fi
report 'WORKDIR path in a recipe (use ${UNPACKDIR})' "$workdir_paths"

# 3. Secrets tracked by git.
tracked_keys=$(git ls-files -- "$LAYER/files/keys")
tracked_wifi=$(git ls-files | grep -E '(^|/)wifi-credentials\.env$' || true)
report "secret tracked by git (git rm --cached it)" \
	"$(printf '%s\n%s\n' "$tracked_keys" "$tracked_wifi" | sed '/^$/d')"

if [ "$failed" -ne 0 ]; then
	echo "lint: FAIL"
	exit 1
fi
echo "lint: clean"
