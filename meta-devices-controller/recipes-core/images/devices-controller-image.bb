SUMMARY = "Devices Controller firmware image: the read-only root file system of one A/B slot"
LICENSE = "MIT"

# devctl-image-checks stops the build when the root file system or the
# SquashFS made from it is not what the board needs (classes/).
inherit core-image devctl-image-checks

# Development posture (spec 3): an empty root password, accepted on the
# console and, once SSH is added, over the network until the board is claimed.
IMAGE_FEATURES += "read-only-rootfs allow-empty-password allow-root-login empty-root-password"
IMAGE_LINGUAS = ""

IMAGE_INSTALL = "packagegroup-core-boot busybox os-release"

# --- /data and the /etc overlay -------------------------------------------------
# The kernel starts the devctl pre-init as /sbin/init (overlayfs-etc renames
# the real one to /sbin/init.orig). It finds the partition named "data" on the
# boot disk, formats it if it is blank, mounts it on /data and the /etc
# overlay on it, then starts systemd. If that fails the boot continues
# degraded, with nothing mounted on /data. OVERLAYFS_ETC_DEVICE only has to be
# set for the class; the pre-init finds the partition itself.
IMAGE_FEATURES += "overlayfs-etc"
OVERLAYFS_ETC_MOUNT_POINT = "/data"
OVERLAYFS_ETC_FSTYPE = "ext4"
OVERLAYFS_ETC_DEVICE = "PARTLABEL=data"
OVERLAYFS_ETC_CREATE_MOUNT_DIRS = "0"
OVERLAYFS_ETC_INIT_TEMPLATE = "${DEVCTL_LAYERDIR}/files/devctl-preinit.sh.in"

# The kernel and device tree only as /boot/fitImage, which U-Boot loads from
# the slot; the U-Boot environment tools and their configuration; the slot
# and /data scripts with the degraded-boot notice; the /root overlay.
IMAGE_INSTALL += "linux-yocto-fitimage kernel-modules u-boot-env libubootenv-bin devctl-storage devctl-overlayfs-root"

# Wi-Fi: the RTL8189FTV driver, loaded at boot (recipes-kernel/rtl8189fs), and
# the regulatory database that the cfg80211 module loads from /lib/firmware.
IMAGE_INSTALL += "kernel-module-8189fs wireless-regdb-static"

# SSH: Dropbear (host key in the /etc overlay, off in a degraded boot) and the
# claim of the device by its owner on the first SSH login.
IMAGE_INSTALL += "dropbear devctl-ssh-bootstrap"

# Network: systemd-networkd, systemd-resolved and wpa_supplicant configuration
# for eth0 and wlan0 (devctl-network), wpa_supplicant itself and iw.
# Name and discovery: the hostname from the eth0 MAC address and the SSH
# advertisement, answered by Avahi (devctl-mdns). zram: compressed RAM swap.
# The watchdog needs no package: systemd-conf carries its setting.
IMAGE_INSTALL += "devctl-network devctl-mdns zram wpa-supplicant iw"

# Updates (spec 8.3): SWUpdate as a program, with the public key it checks an
# update file's signature with and the board's hardware revision
# (recipes-support/devctl-update; the update file is
# recipes-core/images/devices-controller-update.bb).
IMAGE_INSTALL += "devctl-update"

# xmllint validates the Avahi service files, openssl reads SWUpdate's public
# key (devctl_check_avahi, devctl_check_update in
# classes/devctl-image-checks.bbclass).
DEPENDS += "libxml2-native openssl-native"

# The root file system is read-only: the mount point must be in the image.
devctl_create_data_mountpoint() {
    install -d -m 0755 ${IMAGE_ROOTFS}${OVERLAYFS_ETC_MOUNT_POINT}
}
ROOTFS_POSTPROCESS_COMMAND += "devctl_create_data_mountpoint"
