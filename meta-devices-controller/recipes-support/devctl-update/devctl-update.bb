SUMMARY = "Devices Controller updates: the update command, the boot confirmation, SWUpdate's public key and the board's hardware revision"
DESCRIPTION = "Installs the update command /usr/sbin/devctl-update, which \
installs a signed update file into the slot that is not running; the boot \
confirmation /usr/libexec/devctl/confirm-boot and its enabled unit \
devctl-confirm-boot.service, which closes a good trial once the system is up; \
the public key SWUpdate checks an update file's signature with, \
/usr/share/devctl/swupdate-public.pem; and the hardware-revision file SWUpdate \
matches the update file's board name and hardware-compatibility against, \
/usr/share/devctl/hwrevision. All are in the read-only root, outside the /etc \
overlay, so nothing on /data can replace them."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

S = "${UNPACKDIR}"

inherit allarch systemd

SRC_URI = " \
    file://hwrevision.in \
    file://devctl-update \
    file://confirm-boot \
    file://devctl-confirm-boot.service \
"

SYSTEMD_SERVICE:${PN} = "devctl-confirm-boot.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

# SWUpdate; the U-Boot environment tools, their configuration and the default
# environment it uses when the flash holds none; the slot lookup; systemd for
# systemctl, with which confirm-boot restarts the board on a degraded trial
# boot. The other programs the two scripts run (stat, readlink, ln, tr, awk,
# mkdir, rmdir, rm, mountpoint, flock) are BusyBox applets; the image checks
# look for them all.
RDEPENDS:${PN} = "swupdate libubootenv-bin u-boot-env devctl-storage systemd"

# The public half of the key scripts/gen-dev-keys.sh (make keys) creates. It
# is read from DEVCTL_KEYS_DIR when do_install runs, not fetched: a missing key
# then stops only this task, and the rest of the layer still parses and
# builds. Its content is part of do_install's signature, so a new key pair is
# packaged by the next build. (A missing key only makes bitbake warn here; the
# check in do_install stops the task.)
DEVCTL_PUBKEY = "${DEVCTL_KEYS_DIR}/swupdate-dev.pub.pem"
do_install[file-checksums] += "${DEVCTL_PUBKEY}:True"

do_install() {
	key=${DEVCTL_PUBKEY}
	if [ ! -f "$key" ]; then
		bbfatal "devctl-update: no public key $key: run 'make keys' (scripts/gen-dev-keys.sh) to create the development key pair in DEVCTL_KEYS_DIR"
	fi
	# Only a public key may be packaged: the private key must never reach a
	# package, even by a wrong path. The content is not printed.
	if [ "$(head -n 1 "$key")" != "-----BEGIN PUBLIC KEY-----" ] || grep -q 'PRIVATE KEY' "$key"; then
		bbfatal "devctl-update: $key is not a PEM public key (first line not '-----BEGIN PUBLIC KEY-----', or it holds a private key): not packaged"
	fi
	install -d ${D}${datadir}/devctl
	install -m 0644 "$key" ${D}${datadir}/devctl/swupdate-public.pem

	# One line, "<board name> <revision>", as SWUpdate reads it.
	sed -e 's/@DEVCTL_HW_NAME@/${DEVCTL_HW_NAME}/' \
	    -e 's/@DEVCTL_HW_REVISION@/${DEVCTL_HW_REVISION}/' \
	    ${UNPACKDIR}/hwrevision.in > ${D}${datadir}/devctl/hwrevision
	chmod 0644 ${D}${datadir}/devctl/hwrevision

	install -d ${D}${sbindir} ${D}${libexecdir}/devctl ${D}${systemd_system_unitdir}
	install -m 0755 ${UNPACKDIR}/devctl-update ${D}${sbindir}/devctl-update
	install -m 0755 ${UNPACKDIR}/confirm-boot ${D}${libexecdir}/devctl/confirm-boot
	install -m 0644 ${UNPACKDIR}/devctl-confirm-boot.service ${D}${systemd_system_unitdir}/devctl-confirm-boot.service
}

# ${libexecdir}/devctl is devctl-storage's directory (devctl-slot is there);
# only this package's file in it is listed.
FILES:${PN} = " \
    ${datadir}/devctl \
    ${sbindir}/devctl-update \
    ${libexecdir}/devctl/confirm-boot \
    ${systemd_system_unitdir}/devctl-confirm-boot.service \
"
