SUMMARY = "Claim-on-first-login SSH key bootstrap for the Devices Controller"
DESCRIPTION = "Generates a unique per-device SSH key on the first \
successful root SSH login (not the serial console, which stays a neutral \
diagnostic/recovery channel), installs it into /root/.ssh/authorized_keys, \
prints the private half once to that session, and disables dropbear's \
password auth for every login after. See \
docs/superpowers/specs/2026-12-13-base-firmware-design.md (8.7)."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch

SRC_URI = " \
    file://claim \
    file://devctl-ssh-claim.sh \
"

# dropbear provides dropbearkey/dropbearconvert; devctl-overlayfs-root makes
# /root writable so authorized_keys actually persists.
RDEPENDS:${PN} = "dropbear devctl-overlayfs-root"

do_install() {
    install -d ${D}${libexecdir}/devctl-ssh-bootstrap
    install -m 0755 ${UNPACKDIR}/claim ${D}${libexecdir}/devctl-ssh-bootstrap/claim

    install -d ${D}${sysconfdir}/profile.d
    install -m 0755 ${UNPACKDIR}/devctl-ssh-claim.sh ${D}${sysconfdir}/profile.d/devctl-ssh-claim.sh
}

FILES:${PN} += " \
    ${libexecdir}/devctl-ssh-bootstrap \
    ${sysconfdir}/profile.d/devctl-ssh-claim.sh \
"
