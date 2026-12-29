SUMMARY = "Devices Controller network configuration: systemd-networkd + wpa_supplicant"
DESCRIPTION = "Two Wi-Fi networks and Ethernet. home0, the USB dongle, joins \
the home network; ap0, on the built-in adapter, is the board's own access point \
with a DHCP server, DNS and NAT. Ships their .network files and wpa_supplicant \
configurations, the .link file that names the dongle, and drop-ins: \
wpa_supplicant@ starts and ends with its interface and saves its configuration \
owner-only (UMask=0077), resolved answers DNS on the access point, timesyncd has \
NTP servers, wait-online has '--any --timeout' (so the clock syncs and boot does \
not stall). Enables networkd and resolved. Masks \
systemd-networkd-persistent-storage.service and wpa_supplicant@wlan0.service. \
BusyBox stays the userland; iproute2 handles ip/route."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch

SRC_URI = " \
    file://10-ethernet.network \
    file://10-home0.link \
    file://25-home0.network \
    file://30-ap0.network \
    file://wpa_supplicant-home0.conf.in \
    file://wpa_supplicant-ap0.conf.in \
    file://resolved-ap0.conf \
    file://devctl-resolv.conf \
    file://timesyncd-ntp.conf \
    file://wait-online-any.conf \
    file://wpa-supplicant-umask.conf \
    file://wpa-supplicant-interface.conf \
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
# wpa_supplicant-home0.conf (WIFI_SSID, WIFI_PSK) and wpa_supplicant-ap0.conf
# (AP_SSID, AP_PSK), so the image, the update file, build/ and sstate-cache/
# hold them.
# A network that is absent => a placeholder ("CHANGE_ME") ships turned off
# (disabled=1): the board joins nothing, or offers no access point, until
# configured at runtime via `wpa_cli -i home0` or `wpa_cli -i ap0`.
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
    install -m 0644 ${UNPACKDIR}/10-home0.link ${D}${sysconfdir}/systemd/network/
    install -m 0644 ${UNPACKDIR}/25-home0.network ${D}${sysconfdir}/systemd/network/
    install -m 0644 ${UNPACKDIR}/30-ap0.network ${D}${sysconfdir}/systemd/network/

    # wpa_supplicant-home0.conf and -ap0.conf are rendered from the templates
    # by do_install_wpa (postfunc) so the credentials never touch the shell
    # task script; just create the directory here.
    install -d ${D}${sysconfdir}/wpa_supplicant

    # wpa_supplicant writes a saved configuration as a new file with no mode
    # of its own: UMask=0077 keeps it owner-only (it holds the passphrase).
    # The check is devctl_check_wpa_umask in classes/devctl-image-checks.bbclass.
    install -d ${D}${systemd_system_unitdir}/wpa_supplicant@.service.d
    install -m 0644 ${UNPACKDIR}/wpa-supplicant-umask.conf ${D}${systemd_system_unitdir}/wpa_supplicant@.service.d/10-devctl-umask.conf

    # Each wpa_supplicant starts when its interface appears and ends when it
    # goes away, so a missing dongle holds nothing up (wpa-supplicant-interface.conf).
    install -m 0644 ${UNPACKDIR}/wpa-supplicant-interface.conf ${D}${systemd_system_unitdir}/wpa_supplicant@.service.d/10-devctl-interface.conf
    for interface in home0 ap0; do
        wants=${D}${systemd_system_unitdir}/sys-subsystem-net-devices-$interface.device.wants
        install -d $wants
        ln -s ../wpa_supplicant@.service $wants/wpa_supplicant@$interface.service
    done

    # DNS for the devices on the access point.
    install -d ${D}${nonarch_libdir}/systemd/resolved.conf.d
    install -m 0644 ${UNPACKDIR}/resolved-ap0.conf ${D}${nonarch_libdir}/systemd/resolved.conf.d/10-devctl-ap0.conf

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

    # Images before the dongle joined the home network with the built-in
    # adapter, wlan0. If that service was ever switched off and on again on the
    # board, the /etc overlay, which both slots share, has a link that would
    # start it in this image too. It would join the home network next to the
    # access point and pull that to the router's channel: masked. The older
    # image does not have this link and is not affected.
    ln -s /dev/null ${D}${sysconfdir}/systemd/system/wpa_supplicant@wlan0.service
}

# Render the two wpa_supplicant configurations from their templates,
# substituting the values read at task time from wifi-credentials.env in
# UNPACKDIR (unpacked from SRC_URI only when present). The credentials stay out
# of the datastore and the shell task script. Parsing and validation live in
# lib/devctl/wificreds.py.
python do_install_wpa() {
    import os
    unpack = d.getVar('UNPACKDIR')
    credf = os.path.join(unpack, 'wifi-credentials.env')
    creds = {}
    if os.path.exists(credf):
        with open(credf, encoding='utf-8') as fh:
            creds = devctl.wificreds.parse(fh.read())

    outdir = d.expand('${D}${sysconfdir}/wpa_supplicant')
    bb.utils.mkdirhier(outdir)
    for network, interface, effect in (
            ('WIFI', 'home0', 'the board joins no Wi-Fi network'),
            ('AP', 'ap0', 'the board offers no access point')):
        name = 'wpa_supplicant-%s.conf' % interface
        with open(os.path.join(unpack, name + '.in')) as fh:
            template = fh.read()
        try:
            if devctl.wificreds.given(creds, network):
                content = devctl.wificreds.render(template, creds, network)
            else:
                bb.warn("devctl-network: no %s_SSID and %s_PSK (files/wifi-credentials.env is "
                        "absent or does not have them): %s ships with a placeholder network "
                        "that is turned off (disabled=1), so %s until it is configured at "
                        "runtime via `wpa_cli -i %s`." % (network, network, name, effect, interface))
                content = devctl.wificreds.render_placeholder(template, creds.get('WIFI_COUNTRY', ''), network)
        except ValueError as e:
            bb.fatal("devctl-network: cannot write %s from files/wifi-credentials.env: %s" % (name, e))
        outfile = os.path.join(outdir, name)
        with open(outfile, 'w') as fh:
            fh.write(content)
        os.chmod(outfile, 0o600)
}
do_install[postfuncs] += "do_install_wpa"

CONFFILES:${PN} += "${sysconfdir}/wpa_supplicant/wpa_supplicant-home0.conf ${sysconfdir}/wpa_supplicant/wpa_supplicant-ap0.conf"
FILES:${PN} += "${sysconfdir}/systemd/network ${sysconfdir}/wpa_supplicant ${nonarch_libdir}/tmpfiles.d ${nonarch_libdir}/systemd/timesyncd.conf.d ${nonarch_libdir}/systemd/system/systemd-networkd-wait-online.service.d ${systemd_system_unitdir}/wpa_supplicant@.service.d ${systemd_system_unitdir}/sys-subsystem-net-devices-home0.device.wants ${systemd_system_unitdir}/sys-subsystem-net-devices-ap0.device.wants ${nonarch_libdir}/systemd/resolved.conf.d"

# Enable the network stack. Done in pkg_postinst so it works offline at rootfs
# time (systemd-systemctl-native handles --root, templated units and aliases).
# The two wpa_supplicant services are not enabled here: their interfaces start
# them (do_install).
pkg_postinst:${PN}() {
    OPTS=""
    if [ -n "$D" ]; then
        OPTS="--root=$D"
    fi
    systemctl $OPTS enable systemd-networkd.service systemd-resolved.service || true
}
