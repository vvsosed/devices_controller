#!/bin/sh
# Creates the development signing key pair for SWUpdate (spec 8.3), once:
#   $DEVCTL_KEYS_DIR/swupdate-dev.key.pem  RSA 4096 private key, no passphrase
#   $DEVCTL_KEYS_DIR/swupdate-dev.pub.pem  its public key (PEM "PUBLIC KEY")
# The private key signs the update file (recipes-core/images/
# devices-controller-update.bb); the public key goes into the image
# (recipes-support/devctl-update), where SWUpdate checks the signature with it.
#
# DEVCTL_KEYS_DIR defaults to meta-devices-controller/files/keys, which git
# ignores (scripts/lint-layer.sh fails if anything under it is tracked); a
# relative value is taken from the repository root. The build reads the
# BitBake variable of the same name (conf/distro/devctl.conf): if you set that
# to another directory, run this script with the same value.
#
# Does nothing when both files exist. Stops, changing nothing, when only one
# of them exists: a new key next to the old file would not match it. Never
# overwrites a file. The private key is created readable by its owner only.
set -eu

cd "$(dirname "$0")/.."

KEYS_DIR=${DEVCTL_KEYS_DIR:-meta-devices-controller/files/keys}
PRIV=$KEYS_DIR/swupdate-dev.key.pem
PUB=$KEYS_DIR/swupdate-dev.pub.pem

# present <path>: a file of that name exists (a dangling link counts).
present() {
	[ -e "$1" ] || [ -L "$1" ]
}

if present "$PRIV" && present "$PUB"; then
	echo "keys: $PRIV and $PUB exist, nothing to do"
	exit 0
fi
if present "$PRIV" || present "$PUB"; then
	if present "$PRIV"; then
		have=$PRIV
		missing=$PUB
	else
		have=$PUB
		missing=$PRIV
	fi
	echo "keys: $have exists but $missing does not." >&2
	echo "keys: a new pair would not match the file that is there, so nothing was changed." >&2
	echo "keys: restore $missing, or remove $have to start over with a new pair (updates signed with the old key will then be refused), and run again." >&2
	exit 1
fi

if ! command -v openssl >/dev/null 2>&1; then
	echo "keys: openssl is not installed" >&2
	exit 1
fi

# Set before anything is created: the directory, the temporary files and so
# the private key are readable by their owner only from the moment they exist.
umask 077
mkdir -p "$KEYS_DIR"
tmp=$(mktemp -d "$KEYS_DIR/.gen-dev-keys.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out "$tmp/key.pem"
openssl pkey -in "$tmp/key.pem" -pubout -out "$tmp/pub.pem"

# ln, unlike mv or cp, fails when the name already exists: if a file appeared
# there meanwhile, the script stops instead of overwriting it.
ln "$tmp/key.pem" "$PRIV"
ln "$tmp/pub.pem" "$PUB"

echo "keys: created $PRIV (private, owner-only) and $PUB (public)"
echo "keys: WARNING: development keys only. Whoever has $PRIV can sign updates that every device built with $PUB installs. Keep it out of git and off shared machines; production needs its own key."
