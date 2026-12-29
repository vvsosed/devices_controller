SUMMARY = "Driver for the Realtek RTL8189FTV SDIO Wi-Fi chip of the Orange Pi Zero Plus"
DESCRIPTION = "Realtek's out-of-tree driver for the RTL8189FS/RTL8189FTV, from \
the rtl8189fs branch of the rtl8189ES_linux repository, built as the kernel \
module 8189fs.ko (package kernel-module-8189fs) and loaded at boot. The chip's \
firmware is compiled into the module (CONFIG_EMBEDDED_FWIMG in \
include/autoconf.h): there is no firmware package."
HOMEPAGE = "https://github.com/jwrdegoede/rtl8189ES_linux"
# The repository has no licence file. The checksum covers the GPL-2.0 header
# that Realtek's source files carry.
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://os_dep/linux/sdio_intf.c;beginline=1;endline=14;md5=d1415c223f48d77507154f01e7fa002f"

SRC_URI = "git://github.com/jwrdegoede/rtl8189ES_linux.git;protocol=https;branch=rtl8189fs"
SRCREV = "13bbdbc750bfaa37ff47dff063edcc857fad0584"
PV = "0+git"

inherit module

COMPATIBLE_MACHINE = "orange-pi-zero-plus"

# Every CONFIG_PLATFORM_* switch in the Makefile is off, so it sets neither
# the kernel tree nor the architecture itself: KSRC names the tree, and
# module-base exports ARCH and CROSS_COMPILE. CONFIG_RTL8189FS=m makes 8189fs
# a module (obj-m).
EXTRA_OEMAKE += "KSRC=${STAGING_KERNEL_DIR} CONFIG_RTL8189FS=m"

# The Makefile runs bc to check for gcc 4.9 or later before it adds
# -Wno-date-time, which core/rtw_debug.c (__DATE__, __TIME__) needs against
# the kernel's -Werror=date-time. bc is not a host tool. A build without this
# line still found bc-native in the sysroot, through module-base's own
# dependencies; this recipe names what it uses.
DEPENDS += "bc-native"

# The Makefile has no modules_install target.
do_install() {
    install -d ${D}${nonarch_base_libdir}/modules/${KERNEL_VERSION}/kernel/drivers/net/wireless
    install -m 0644 ${B}/8189fs.ko ${D}${nonarch_base_libdir}/modules/${KERNEL_VERSION}/kernel/drivers/net/wireless/
}

# kernel-module-split writes ${modulesloaddir}/8189fs.conf into the package.
KERNEL_MODULE_AUTOLOAD += "8189fs"

# The driver prints at level 4, information (CONFIG_RTW_LOG_LEVEL in its
# Makefile): on the board, 6 of every 10 lines of a boot's journal, and on the
# serial console too (runbook 3.19). Level 0 prints nothing. Level 2 is not
# errors only: every level keeps the levels below it, and level 1 (RTW_PRINT)
# prints the whole connection, which came out on the serial console
# (include/rtw_debug.h; details in devctl_check_wifi_driver_options,
# classes/devctl-image-checks.bbclass). kernel-module-split writes
# ${modprobedir}/8189fs.conf into the package; kmod reads it whoever loads the
# module. The level of a running board is in
# /sys/module/8189fs/parameters/rtw_drv_log_level; root can write another
# there (4 for information) while working on Wi-Fi, until the next start.
#
# if2name: the driver makes two interfaces; the second one is the access point
# and gets its name here, whatever other Wi-Fi driver started first.
KERNEL_MODULE_PROBECONF += "8189fs"
module_conf_8189fs = "options 8189fs rtw_drv_log_level=0 if2name=ap0"

# The module's package, kernel-module-8189fs-<kernel version>, is named only
# when it is packaged. Without this line BitBake gives the name
# kernel-module-8189fs to the kernel recipe, whose PACKAGES_DYNAMIC claims
# every kernel-module-*, and the image cannot install it (as in oe-core's
# meta-skeleton hello-mod).
RPROVIDES:${PN} += "kernel-module-8189fs"
