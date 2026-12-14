SUMMARY = "mDNS hostname and SSH service advertisement for the Devices Controller"
DESCRIPTION = "set-hostname names the device devices-controller-<last six hex \
digits of the eth0 MAC address> (fallback devices-controller) before the \
network and Avahi start; Avahi, the one mDNS responder, answers for \
<name>.local and advertises the SSH service."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch systemd

SRC_URI = " \
    file://set-hostname \
    file://devctl-mdns-hostname.service \
    file://ssh.avahi-service.xml \
"

# avahi-daemon is the mDNS responder; systemd-resolved does not do mDNS in
# this build (the zeroconf distro feature sets its defaults to off; the image
# checks assert that).
RDEPENDS:${PN} += "avahi-daemon"

SYSTEMD_SERVICE:${PN} = "devctl-mdns-hostname.service"

do_install() {
    install -d ${D}${libexecdir}/devctl-mdns
    install -m 0755 ${UNPACKDIR}/set-hostname ${D}${libexecdir}/devctl-mdns/set-hostname

    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/devctl-mdns-hostname.service ${D}${systemd_system_unitdir}/

    install -d ${D}${sysconfdir}/avahi/services
    install -m 0644 ${UNPACKDIR}/ssh.avahi-service.xml ${D}${sysconfdir}/avahi/services/devctl-ssh.service
}

FILES:${PN} += " \
    ${libexecdir}/devctl-mdns \
    ${sysconfdir}/avahi/services \
"
