SUMMARY = "Devices Controller clock module: the boot log says whether it set the system time"
DESCRIPTION = "Installs /usr/libexec/devctl/clock-check and its enabled unit \
devctl-clock-check.service, which write one line per boot about the \
battery-backed clock module (TinyRTC, a DS1307 on I2C0): it set the system \
time, it was not found, or it has lost its time. The kernel does the rest by \
itself (recipes-kernel/linux): it sets the system time from the module at \
startup and writes NTP time back to it."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch systemd

SRC_URI = " \
    file://clock-check \
    file://devctl-clock-check.service \
"

SYSTEMD_SERVICE:${PN} = "devctl-clock-check.service"

do_install() {
    install -d ${D}${libexecdir}/devctl ${D}${systemd_system_unitdir}
    install -m 0755 ${UNPACKDIR}/clock-check ${D}${libexecdir}/devctl/clock-check
    install -m 0644 ${UNPACKDIR}/devctl-clock-check.service ${D}${systemd_system_unitdir}/
}

# ${libexecdir}/devctl is devctl-storage's directory; only this package's file
# in it is listed.
FILES:${PN} = " \
    ${libexecdir}/devctl/clock-check \
    ${systemd_system_unitdir}/devctl-clock-check.service \
"
