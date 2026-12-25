# A terminal whose own name the terminal database lacks (kitty's xterm-kitty,
# Ghostty's xterm-ghostty): nano and tmux would stop at start ("Error opening
# terminal", "missing or unsuitable terminal"), and the image has no vi. The
# login shell names it xterm-256color instead, which such terminals emulate.
# Dropbear passes the client's TERM and nothing else, so the database is
# where ncurses looks when neither TERMINFO nor TERMINFO_DIRS is set:
# ~/.terminfo, /etc/terminfo, /usr/share/terminfo, each in the directory of
# the name's first letter. ncurses takes no name with a slash. No TERM, or an
# empty one, is left as it is (/etc/profile sets vt100 before it reads this
# file). A ~/.profile, read after this file, can set another.
# DEVCTL_TERMINFO_DIRS replaces the two system directories (host test:
# recipes-core/devctl-admin-tools/tests/test-devctl-term.sh).
devctl_term_known() {
	case $1 in
	*/*) return 1 ;;
	esac
	for devctl_term_dir in "${HOME:+$HOME/.terminfo}" ${DEVCTL_TERMINFO_DIRS:-/etc/terminfo /usr/share/terminfo}; do
		if [ -n "$devctl_term_dir" ] && [ -f "$devctl_term_dir/${1%"${1#?}"}/$1" ]; then
			unset devctl_term_dir
			return 0
		fi
	done
	unset devctl_term_dir
	return 1
}
if [ -n "${TERM:-}" ] && ! devctl_term_known "$TERM" && devctl_term_known xterm-256color; then
	TERM=xterm-256color
	export TERM
fi
unset -f devctl_term_known
