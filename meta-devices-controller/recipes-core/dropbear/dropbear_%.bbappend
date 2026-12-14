# Dropbear arguments and host key directory, and no listening socket in a
# degraded boot (no /data).
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI:append = " \
    file://dropbear.default \
    file://10-devctl-require-data.conf \
"

do_install:append() {
    # Replaces the file the recipe installed. The image build adds -B (empty
    # passwords) to the first line; the second line stops oe-core's read-only
    # root file system hook from moving the host key to /var/lib/dropbear.
    install -m 0644 ${UNPACKDIR}/dropbear.default ${D}${sysconfdir}/default/dropbear

    install -d ${D}${systemd_system_unitdir}/dropbear.socket.d
    install -m 0644 ${UNPACKDIR}/10-devctl-require-data.conf ${D}${systemd_system_unitdir}/dropbear.socket.d/
}

FILES:${PN} += "${systemd_system_unitdir}/dropbear.socket.d"
