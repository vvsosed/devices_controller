# Devices Controller additions to U-Boot for the Orange Pi Zero Plus: boot from
# SPI flash, redundant environment in SPI flash, USB ports 2 and 3, SquashFS,
# and the A/B boot logic in a built-in default environment. Build-time
# assertions stop the build when any of that is missing from the result.

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# The recipe merges a .cfg in SRC_URI into the configuration itself.
# fw_env.config in UNPACKDIR is installed by oe-core's u-boot.inc as
# /etc/fw_env.config in package u-boot-env, next to /etc/u-boot-initial-env.
SRC_URI:append:orange-pi-zero-plus = " \
    file://devctl-uboot.cfg \
    file://devctl-uboot.env \
    file://sun50i-h5-orangepi-zero-plus-u-boot.dtsi \
    file://fw_env.config \
"

# U-Boot's Makefile turns the file named by CONFIG_ENV_DEFAULT_ENV_TEXT_FILE
# into a C array with xxd, and finds it in the source tree.
DEPENDS:append:orange-pi-zero-plus = " xxd-native"

# binman packs Trusted Firmware's deployed bl31.bin into the image during
# do_compile. meta-sunxi orders that with do_compile:sun50i[depends], a flag
# on an override-suffixed name that BitBake does not apply (do_compile's
# depends flag comes out empty), so the order is set here.
DEVCTL_UBOOT_COMPILE_DEPENDS ??= ""
DEVCTL_UBOOT_COMPILE_DEPENDS:orange-pi-zero-plus = "trusted-firmware-a:do_deploy"
do_compile[depends] += "${DEVCTL_UBOOT_COMPILE_DEPENDS}"

# Both files belong in the source tree: U-Boot reads the environment file from
# there and adds arch/arm/dts/<board>-u-boot.dtsi to the board's device tree.
do_configure:prepend:orange-pi-zero-plus() {
    cp ${UNPACKDIR}/devctl-uboot.env ${S}/
    cp ${UNPACKDIR}/sun50i-h5-orangepi-zero-plus-u-boot.dtsi ${S}/arch/arm/dts/
}

# --- Assertion: the configuration has every line of devctl-uboot.cfg ---------
inherit devctl-config-assert

DEVCTL_REQUIRED_CONFIG:orange-pi-zero-plus = ' \
    CONFIG_SPL_SPI_SUNXI=y \
    CONFIG_SPI=y \
    CONFIG_MTD=y \
    CONFIG_SPI_FLASH_MACRONIX=y \
    CONFIG_SPI_FLASH_WINBOND=y \
    CONFIG_CMD_SF=y \
    CONFIG_ENV_IS_IN_SPI_FLASH=y \
    CONFIG_ENV_OFFSET=0x180000 \
    CONFIG_ENV_OFFSET_REDUND=0x190000 \
    CONFIG_ENV_SIZE=0x4000 \
    CONFIG_ENV_SECT_SIZE=0x1000 \
    CONFIG_ENV_REDUNDANT=y \
    CONFIG_ENV_USE_DEFAULT_ENV_TEXT_FILE=y \
    CONFIG_ENV_DEFAULT_ENV_TEXT_FILE="devctl-uboot.env" \
    CONFIG_BOOTCOUNT_LIMIT=y \
    CONFIG_BOOTCOUNT_ENV=y \
    CONFIG_FS_SQUASHFS=y \
    CONFIG_CMD_SQUASHFS=y \
    CONFIG_USB_STORAGE=y \
    CONFIG_CMD_USB=y \
    CONFIG_CMD_PART=y \
    CONFIG_CMD_GPT=y \
    CONFIG_RANDOM_UUID=y \
    CONFIG_CMD_LOADB=y \
    CONFIG_CMD_ASKENV=y \
    CONFIG_CMD_SETEXPR=y \
    CONFIG_CMD_DHCP=y \
    CONFIG_CMD_TFTPBOOT=y \
'

# --- Assertion: bootm's limit for the decompressed kernel --------------------
# U-Boot's Kconfig default for arm64; neither the board defconfig nor
# devctl-uboot.cfg sets it. The kernel is checked against
# this same value at build time (DEVCTL_KERNEL_BOOTM_LEN, do_devctl_size_assert
# in recipes-kernel/linux/linux-mainline_%.bbappend): change the two together.
DEVCTL_REQUIRED_CONFIG:orange-pi-zero-plus += 'CONFIG_SYS_BOOTM_LEN=0x8000000'

# --- Assertion: USB ports 2 and 3 are enabled in U-Boot's device tree --------
# EHCI2, OHCI2, EHCI3, OHCI3: the ports on the 13-pin header.
DEVCTL_UBOOT_OKAY_NODES ??= ""
DEVCTL_UBOOT_OKAY_NODES:orange-pi-zero-plus = " \
    /soc/usb@1c1c000 \
    /soc/usb@1c1c400 \
    /soc/usb@1c1d000 \
    /soc/usb@1c1d400 \
"

do_devctl_dtb_assert() {
    bad=""
    for node in ${DEVCTL_UBOOT_OKAY_NODES}; do
        status=$(fdtget -t s ${B}/u-boot.dtb $node status 2>&1) || true
        bbplain "devctl-dtb-assert: $node status: $status"
        if [ "$status" != okay ]; then
            bad="$bad $node"
        fi
    done
    if [ -n "$bad" ]; then
        bbfatal "devctl-dtb-assert: not okay in ${B}/u-boot.dtb:$bad"
    fi
}
addtask devctl_dtb_assert after do_compile before do_install do_deploy

# --- Assertion: the image fits the U-Boot area of the SPI flash --------------
# 0x000000-0x17FFFF; the environment starts at 0x180000.
DEVCTL_UBOOT_MAX_SIZE ??= ""
DEVCTL_UBOOT_MAX_SIZE:orange-pi-zero-plus = "1572864"

do_devctl_size_assert() {
    [ -n "${DEVCTL_UBOOT_MAX_SIZE}" ] || return 0
    image=${B}/u-boot-sunxi-with-spl.bin
    [ -f "$image" ] || bbfatal "devctl-size-assert: $image was not built"
    size=$(stat -c %s "$image")
    bbplain "devctl-size-assert: u-boot-sunxi-with-spl.bin is $size bytes, limit ${DEVCTL_UBOOT_MAX_SIZE}"
    if [ "$size" -gt "${DEVCTL_UBOOT_MAX_SIZE}" ]; then
        bbfatal "devctl-size-assert: u-boot-sunxi-with-spl.bin is $size bytes, over the limit of ${DEVCTL_UBOOT_MAX_SIZE}"
    fi
}
addtask devctl_size_assert after do_compile before do_deploy
