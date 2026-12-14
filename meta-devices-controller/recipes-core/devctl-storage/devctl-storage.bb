SUMMARY = "Slot lookup and /data preparation scripts for early boot and updates"
DESCRIPTION = "devctl-slot reports the running A/B slot and finds partitions by \
GPT name on the disk the system booted from. data-prepare formats a blank \
data partition and mounts it. Both use sysfs and BusyBox only, so they run \
before udev. devctl-data-degraded.service reports a boot in which /data is \
not available."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch systemd

SRC_URI = " \
    file://devctl-slot \
    file://data-prepare \
    file://devctl-data-degraded.service \
"

RDEPENDS:${PN} += "e2fsprogs-mke2fs e2fsprogs-e2fsck"

SYSTEMD_SERVICE:${PN} = "devctl-data-degraded.service"

do_install() {
    install -d ${D}${libexecdir}/devctl
    install -m 0755 ${UNPACKDIR}/devctl-slot ${D}${libexecdir}/devctl/devctl-slot
    install -m 0755 ${UNPACKDIR}/data-prepare ${D}${libexecdir}/devctl/data-prepare
    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/devctl-data-degraded.service ${D}${systemd_system_unitdir}/
}

FILES:${PN} += "${libexecdir}/devctl"
