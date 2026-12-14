# Sourced by /etc/profile (base-files' /etc/profile loops over
# /etc/profile.d/*.sh) for every login shell. Only triggers the claim for
# an interactive root SSH session -- not scp/non-interactive sessions, not
# other users, and NOT the serial console. Dropbear sets
# SSH_TTY/SSH_CONNECTION/SSH_CLIENT for sessions it spawns (verified directly against dropbear's own
# svr-chansession.c), but a getty-spawned serial login never does -- so
# gating on SSH_CONNECTION is what keeps serial console access a neutral
# diagnostic/recovery channel that never consumes the claim. Without this
# gate, simply logging into serial to inspect the device (e.g. the
# acceptance runbook's "confirm unclaimed state" step) silently claims it
# before the owner ever gets to try SSH. See
# docs/superpowers/specs/2026-12-13-base-firmware-design.md (8.7).
#
# DEVCTL_SSH_CLAIM_BIN/DEVCTL_SSH_CLAIM_UID are test seams; default to the real
# installed path and the real current uid.
: "${DEVCTL_SSH_CLAIM_BIN:=/usr/libexec/devctl-ssh-bootstrap/claim}"
: "${DEVCTL_SSH_CLAIM_UID:=$(id -u)}"

case "$-" in
*i*)
	[ "$DEVCTL_SSH_CLAIM_UID" = 0 ] && [ -n "$SSH_CONNECTION" ] && "$DEVCTL_SSH_CLAIM_BIN"
	;;
esac
