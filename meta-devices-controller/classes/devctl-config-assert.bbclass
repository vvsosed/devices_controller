# devctl-config-assert: fail the build when a required Kconfig line is missing.
#
# A recipe that inherits this class lists, space-separated, the exact lines it
# needs in its configured .config, for example
#     DEVCTL_REQUIRED_CONFIG = "CONFIG_FOO=y CONFIG_BAR=0x4000"
# After do_configure has written ${B}/.config, do_devctl_config_assert checks
# that each entry is present there as a whole line, and stops the build with
# one message naming every entry that is not.
#
# Entries are compared as written. A string value is written with its quotes,
# as Kconfig writes it: CONFIG_X="value". Use single quotes around the BitBake
# value then: BitBake keeps the backslash of a \". A value containing a space
# cannot be listed.

DEVCTL_REQUIRED_CONFIG ??= ""

python do_devctl_config_assert() {
    required = (d.getVar('DEVCTL_REQUIRED_CONFIG') or '').split()
    config = os.path.join(d.getVar('B'), '.config')
    if not os.path.isfile(config):
        bb.fatal('devctl-config-assert: %s does not exist' % config)
    with open(config, encoding='utf-8', errors='replace') as f:
        present = set(line.rstrip('\n') for line in f)
    missing = [entry for entry in required if entry not in present]
    if missing:
        bb.fatal('devctl-config-assert: %d of %d required lines missing from %s:\n    %s'
                 % (len(missing), len(required), config, '\n    '.join(missing)))
    bb.note('devctl-config-assert: all %d required lines present in %s'
            % (len(required), config))
}
addtask devctl_config_assert after do_configure before do_compile
