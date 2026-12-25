SUMMARY = "Administration tools for the Devices Controller: tmux, curl, rsync, nano"
DESCRIPTION = "Pulls in tmux, curl, rsync and nano, and makes nano the editor of \
login shells (EDITOR and VISUAL, in /etc/profile.d): BusyBox is built without \
vi (recipes-core/busybox), and /etc/profile would set EDITOR=vi. A login \
shell on a terminal whose name the terminal database lacks gets \
TERM=xterm-256color, or nano and tmux would not start."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch

SRC_URI = "file://devctl-editor.sh file://devctl-term.sh"

# tmux also needs a UTF-8 locale, which the image installs (IMAGE_LINGUAS in
# recipes-core/images/devices-controller-image.bb). nano brings the terminal
# database (ncurses-terminfo-base), libcurl the CA certificates. Checked by
# devctl_check_admin_tools in classes/devctl-image-checks.bbclass.
RDEPENDS:${PN} = "tmux curl rsync nano"

do_install() {
    install -d ${D}${sysconfdir}/profile.d
    install -m 0644 ${UNPACKDIR}/devctl-editor.sh ${D}${sysconfdir}/profile.d/devctl-editor.sh
    install -m 0644 ${UNPACKDIR}/devctl-term.sh ${D}${sysconfdir}/profile.d/devctl-term.sh
}

FILES:${PN} = " \
    ${sysconfdir}/profile.d/devctl-editor.sh \
    ${sysconfdir}/profile.d/devctl-term.sh \
"
