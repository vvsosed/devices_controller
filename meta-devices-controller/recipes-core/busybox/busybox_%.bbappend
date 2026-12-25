# BusyBox without vi: nano is the editor (recipes-core/images/
# devices-controller-image.bb). The busybox recipe merges every .cfg file of
# SRC_URI into its configuration (merge_config.sh in do_configure); without the
# applet no /usr/bin/vi link is made and busybox.links.* do not list it.
# Checked by devctl_check_admin_tools in classes/devctl-image-checks.bbclass.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://devctl-no-vi.cfg"
