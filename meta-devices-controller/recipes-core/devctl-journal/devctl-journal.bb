SUMMARY = "Devices Controller log: the journal on the persistent /data partition"
DESCRIPTION = "Bind-mounts /data/log/journal on /var/log/journal before \
systemd moves the journal there from RAM, so that the log survives a restart \
and is the same for both slots, and limits its size. In a degraded boot, \
without /data, the mount is skipped and the journal stays in RAM. Also the \
settings with which systemd-pstore puts the kernel's messages from before a \
restart into the journal."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch

SRC_URI = " \
    file://var-volatile-log-journal.mount \
    file://10-devctl-journal-on-data.conf \
    file://10-devctl-journal.conf \
    file://10-devctl-pstore.conf \
    file://10-devctl-no-state-directory.conf \
"

# The mount unit is not enabled: systemd-journal-flush.service, which systemd
# itself starts at every boot, requires it (10-devctl-journal-on-data.conf).
do_install() {
    install -d ${D}${systemd_system_unitdir}/systemd-journal-flush.service.d ${D}${systemd_unitdir}/journald.conf.d
    install -m 0644 ${UNPACKDIR}/var-volatile-log-journal.mount ${D}${systemd_system_unitdir}/
    install -m 0644 ${UNPACKDIR}/10-devctl-journal-on-data.conf ${D}${systemd_system_unitdir}/systemd-journal-flush.service.d/
    install -m 0644 ${UNPACKDIR}/10-devctl-journal.conf ${D}${systemd_unitdir}/journald.conf.d/
    install -d ${D}${systemd_system_unitdir}/systemd-pstore.service.d ${D}${systemd_unitdir}/pstore.conf.d
    install -m 0644 ${UNPACKDIR}/10-devctl-pstore.conf ${D}${systemd_unitdir}/pstore.conf.d/
    install -m 0644 ${UNPACKDIR}/10-devctl-no-state-directory.conf ${D}${systemd_system_unitdir}/systemd-pstore.service.d/
}

FILES:${PN} = " \
    ${systemd_system_unitdir}/var-volatile-log-journal.mount \
    ${systemd_system_unitdir}/systemd-journal-flush.service.d/10-devctl-journal-on-data.conf \
    ${systemd_unitdir}/journald.conf.d/10-devctl-journal.conf \
    ${systemd_unitdir}/pstore.conf.d/10-devctl-pstore.conf \
    ${systemd_system_unitdir}/systemd-pstore.service.d/10-devctl-no-state-directory.conf \
"
