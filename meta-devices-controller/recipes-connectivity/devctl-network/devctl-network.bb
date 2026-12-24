SUMMARY = "Devices Controller network configuration: systemd-networkd + wpa_supplicant"
DESCRIPTION = "Ships the eth0 and wlan0 .network units, the wpa_supplicant@wlan0 \
configuration and a UMask=0077 drop-in for wpa_supplicant (a saved configuration \
stays owner-only), timesyncd NTP servers and a wait-online '--any --timeout' drop-in \
(so the clock syncs and boot does not stall), and enables networkd, resolved and \
wpa_supplicant. Masks systemd-networkd-persistent-storage.service. Only wlan0 is configured; wlan1 (the driver's second interface) \
is left alone. BusyBox stays the userland; iproute2 handles ip/route."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch

SRC_URI = " \
    file://10-ethernet.network \
    file://25-wireless.network \
    file://wpa_supplicant-wlan0.conf.in \
    file://devctl-resolv.conf \
    file://timesyncd-ntp.conf \
    file://wait-online-any.conf \
    file://wpa-supplicant-umask.conf \
"

# systemd-networkd is a package of its own at this release (resolved and
# timesyncd are in the main systemd package). pkg_postinst enables its unit, so
# the package must be unpacked before this one: without the dependency the
# image build fails with "Unit systemd-networkd.service does not exist".
RDEPENDS:${PN} = "systemd systemd-networkd wpa-supplicant iproute2"

# Build-time Wi-Fi credentials, kept out of git. Values come from a gitignored
# wifi-credentials.env in this recipe's files/ dir (see the .example). The
# vendored kas-container only forwards a fixed env allowlist into the build, so
# a file (visible via the repo bind-mount) is used instead of env vars. Pull it
# into SRC_URI only when present so bitbake tracks its checksum (a credential
# change re-unpacks and re-renders); the file itself is read at task time and
# never packaged, but its values are: they are written in clear into
# wpa_supplicant-wlan0.conf, so the image, the update file, build/ and
# sstate-cache/ hold them.
# Absent => a placeholder network ("CHANGE_ME") ships turned off (disabled=1):
# Wi-Fi joins nothing until configured at runtime via `wpa_cli -i wlan0`.
# Present but invalid => the build stops (devctl.wificreds).
# Every place the file could be is recorded as a parse dependency, present or
# not, so creating, editing or deleting it makes bitbake re-parse the recipe.
python () {
    import os
    for path in d.getVar('FILESPATH').split(':'):
        bb.parse.mark_dependency(d, os.path.join(path, 'wifi-credentials.env'))
    if bb.utils.which(d.getVar('FILESPATH'), 'wifi-credentials.env'):
        d.appendVar('SRC_URI', ' file://wifi-credentials.env')
}

do_install() {
    install -d ${D}${sysconfdir}/systemd/network
    install -m 0644 ${UNPACKDIR}/10-ethernet.network ${D}${sysconfdir}/systemd/network/
    install -m 0644 ${UNPACKDIR}/25-wireless.network ${D}${sysconfdir}/systemd/network/

    # wpa_supplicant-wlan0.conf is rendered from the template by
    # do_install_wpa (postfunc) so the credentials never touch the shell task
    # script; just create the directory here.
    install -d ${D}${sysconfdir}/wpa_supplicant

    # wpa_supplicant writes a saved configuration as a new file with no mode
    # of its own: UMask=0077 keeps it owner-only (it holds the passphrase).
    # The check is devctl_check_wpa_umask in classes/devctl-image-checks.bbclass.
    install -d ${D}${systemd_system_unitdir}/wpa_supplicant@.service.d
    install -m 0644 ${UNPACKDIR}/wpa-supplicant-umask.conf ${D}${systemd_system_unitdir}/wpa_supplicant@.service.d/10-devctl-umask.conf

    install -d ${D}${nonarch_libdir}/tmpfiles.d
    install -m 0644 ${UNPACKDIR}/devctl-resolv.conf ${D}${nonarch_libdir}/tmpfiles.d/devctl-resolv.conf

    # NTP servers for systemd-timesyncd (vendor drop-in; read-only-rootfs safe).
    install -d ${D}${nonarch_libdir}/systemd/timesyncd.conf.d
    install -m 0644 ${UNPACKDIR}/timesyncd-ntp.conf ${D}${nonarch_libdir}/systemd/timesyncd.conf.d/10-devctl-ntp.conf

    # wait-online: succeed on any one link + bounded timeout (no ~120s stall).
    install -d ${D}${nonarch_libdir}/systemd/system/systemd-networkd-wait-online.service.d
    install -m 0644 ${UNPACKDIR}/wait-online-any.conf ${D}${nonarch_libdir}/systemd/system/systemd-networkd-wait-online.service.d/10-devctl-wait-online.conf

    # networkd has no directory that survives a restart in this image (/var/lib
    # is in RAM), and the unit that announces one runs while /var/lib is still
    # read-only and fails at every boot: masked. The check and the details are
    # in classes/devctl-image-checks.bbclass (devctl_check_networkd_storage).
    install -d ${D}${sysconfdir}/systemd/system
    ln -s /dev/null ${D}${sysconfdir}/systemd/system/systemd-networkd-persistent-storage.service
}

# Render wpa_supplicant-wlan0.conf from the template, substituting the values
# read at task time from wifi-credentials.env in UNPACKDIR (unpacked from
# SRC_URI only when present). The credentials stay out of the datastore and the
# shell task script. Parsing and validation live in lib/devctl/wificreds.py.
python do_install_wpa() {
    import os
    unpack = d.getVar('UNPACKDIR')
    credf = os.path.join(unpack, 'wifi-credentials.env')
    with open(os.path.join(unpack, 'wpa_supplicant-wlan0.conf.in')) as fh:
        template = fh.read()

    if os.path.exists(credf):
        with open(credf, encoding='utf-8') as fh:
            creds = devctl.wificreds.parse(fh.read())
    else:
        creds = {}
    if 'WIFI_SSID' not in creds and 'WIFI_PSK' not in creds:
        bb.warn("devctl-network: no build-time Wi-Fi credentials "
                "(files/wifi-credentials.env absent or without WIFI_SSID and WIFI_PSK); "
                "shipping a placeholder wpa_supplicant-wlan0.conf whose network is "
                "turned off (disabled=1): Wi-Fi joins no network until wlan0 is "
                "configured at runtime via `wpa_cli -i wlan0`.")
        try:
            content = devctl.wificreds.render_placeholder(template, creds.get('WIFI_COUNTRY', ''))
        except ValueError as e:
            bb.fatal("devctl-network: cannot render the placeholder wpa_supplicant-wlan0.conf "
                     "(no WIFI_SSID and WIFI_PSK in files/wifi-credentials.env): %s" % e)
    else:
        try:
            content = devctl.wificreds.render(template, creds)
        except ValueError as e:
            bb.fatal("devctl-network: invalid Wi-Fi credentials in files/wifi-credentials.env: %s" % e)

    outdir = d.expand('${D}${sysconfdir}/wpa_supplicant')
    bb.utils.mkdirhier(outdir)
    outfile = os.path.join(outdir, 'wpa_supplicant-wlan0.conf')
    with open(outfile, 'w') as fh:
        fh.write(content)
    os.chmod(outfile, 0o600)
}
do_install[postfuncs] += "do_install_wpa"

CONFFILES:${PN} += "${sysconfdir}/wpa_supplicant/wpa_supplicant-wlan0.conf"
FILES:${PN} += "${sysconfdir}/systemd/network ${sysconfdir}/wpa_supplicant ${nonarch_libdir}/tmpfiles.d ${nonarch_libdir}/systemd/timesyncd.conf.d ${nonarch_libdir}/systemd/system/systemd-networkd-wait-online.service.d ${systemd_system_unitdir}/wpa_supplicant@.service.d"

# Enable the network stack. Done in pkg_postinst so it works offline at rootfs
# time (systemd-systemctl-native handles --root, templated units and aliases).
pkg_postinst:${PN}() {
    OPTS=""
    if [ -n "$D" ]; then
        OPTS="--root=$D"
    fi
    systemctl $OPTS enable systemd-networkd.service systemd-resolved.service wpa_supplicant@wlan0.service || true
}
