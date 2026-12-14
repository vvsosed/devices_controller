FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# Hardware-watchdog drop-in (RuntimeWatchdogSec=) for PID 1, installed beside
# oe-core's own 00-systemd-conf.conf. Upstream FILES:${PN} already covers the
# whole ${systemd_unitdir}/system.conf.d/ directory. The reason is in the
# drop-in itself.
SRC_URI += "file://10-devctl-watchdog.conf"

do_install:append() {
    install -D -m0644 ${UNPACKDIR}/10-devctl-watchdog.conf ${D}${systemd_unitdir}/system.conf.d/10-devctl-watchdog.conf
}
