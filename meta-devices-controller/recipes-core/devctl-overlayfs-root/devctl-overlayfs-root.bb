SUMMARY = "Overlay /root onto the persistent /data partition"
DESCRIPTION = "Makes /root a writable overlayfs mount backed by the same \
/data ext4 partition that already backs the /etc overlay, so \
/root/.ssh/authorized_keys survives reboots and slot switches. In a \
degraded boot, without /data, the overlay is skipped."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

inherit allarch overlayfs

# The "data" mount point itself (OVERLAYFS_MOUNT_POINT[data]) and its QA skip
# (OVERLAYFS_QA_SKIP[data]) are declared once, image-wide, in
# conf/distro/devctl.conf: the pre-init mounts /data, not fstab or a mount
# unit. Only this recipe's own writable path is scoped here.
OVERLAYFS_WRITABLE_PATHS[data] = "/root"

# overlayfs.bbclass generates root.mount (RequiresMountsFor=/data; systemd
# makes the upper and work directories under /data when it mounts) and
# devctl-overlayfs-root-overlays.service (Requires=root.mount). Both are
# skipped unless /data is a mount point.
SRC_URI = " \
    file://devctl-needs-data.conf \
    file://devctl-root-mode.conf \
"
S = "${UNPACKDIR}"

do_install:append() {
    for unit in root.mount ${PN}-overlays.service; do
        install -d ${D}${systemd_system_unitdir}/$unit.d
        install -m 0644 ${UNPACKDIR}/devctl-needs-data.conf ${D}${systemd_system_unitdir}/$unit.d/
    done
    # /root holds the owner's authorized_keys: 0700, not the 0755 default.
    install -m 0644 ${UNPACKDIR}/devctl-root-mode.conf ${D}${systemd_system_unitdir}/root.mount.d/
}

FILES:${PN} += " \
    ${systemd_system_unitdir}/root.mount.d \
    ${systemd_system_unitdir}/${PN}-overlays.service.d \
"
