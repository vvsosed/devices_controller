# Devices Controller additions to the linux-mainline kernel for the Orange Pi
# Zero Plus: everything on the way to the root file system on the USB SSD is
# built in (there is no initramfs), the USB ports on the 13-pin header are
# enabled, the SPI flash is /dev/mtd0 for U-Boot's environment, the SDIO
# controller of the Wi-Fi chip is enabled (driver: recipes-kernel/rtl8189fs),
# the battery-backed clock module on I2C0 is rtc0, from which the kernel sets
# the system time, the CPU slows down when it is hot, and the kernel's messages
# outlive a restart in a reserved piece of RAM.
# The FIT image /boot/fitImage is made by oe-core's linux-yocto-fitimage recipe
# from what this recipe deploys (kernel-fit-extra-artifacts, machine file).
# Build-time assertions stop the build when any of that is missing from the
# result, or when the kernel is too large for U-Boot's bootm.

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# The recipe (kernel-yocto) merges a .cfg in SRC_URI into the configuration
# itself. The patches were made with git format-patch in the recipe's source
# tree.
SRC_URI:append:orange-pi-zero-plus = " \
    file://devctl.cfg \
    file://0001-arm64-dts-orangepi-zero-plus-enable-header-USB-ports.patch \
    file://0002-arm64-dts-orangepi-zero-plus-add-the-TinyRTC-clock-m.patch \
    file://0003-arm64-dts-orangepi-zero-plus-let-the-CPU-slow-down-w.patch \
    file://0004-wifi-mt7601u-do-not-warn-about-power-values-out-of-r.patch \
    file://0005-arm64-dts-orangepi-zero-plus-keep-the-kernel-s-messa.patch \
"

# fdtget, for the device-tree assertion.
DEPENDS:append:orange-pi-zero-plus = " dtc-native"

# No uncompressed kernel in /boot: every kernel module depends on kernel-base,
# and kernel-base recommends kernel-image (/boot/Image). The root file system
# carries the kernel only inside /boot/fitImage.
RRECOMMENDS:${KERNEL_PACKAGE_NAME}-base:orange-pi-zero-plus = ""

# --- Assertion: the configuration has every line of devctl.cfg ---------------
inherit devctl-config-assert

# In single quotes: two values below hold double quotes.
DEVCTL_REQUIRED_CONFIG:orange-pi-zero-plus = ' \
    CONFIG_USB_STORAGE=y \
    CONFIG_USB_UAS=y \
    CONFIG_BLK_DEV_SD=y \
    CONFIG_USB_EHCI_HCD=y \
    CONFIG_USB_EHCI_HCD_PLATFORM=y \
    CONFIG_USB_OHCI_HCD=y \
    CONFIG_USB_OHCI_HCD_PLATFORM=y \
    CONFIG_PHY_SUN4I_USB=y \
    CONFIG_EFI_PARTITION=y \
    CONFIG_SQUASHFS=y \
    CONFIG_SQUASHFS_ZLIB=y \
    CONFIG_EXT4_FS=y \
    CONFIG_OVERLAY_FS=y \
    CONFIG_DEVTMPFS_MOUNT=y \
    CONFIG_ZRAM=y \
    CONFIG_ZRAM_BACKEND_LZ4=y \
    CONFIG_RFKILL=y \
    CONFIG_CFG80211=m \
    CONFIG_STMMAC_ETH=y \
    CONFIG_DWMAC_SUN8I=y \
    CONFIG_REALTEK_PHY=y \
    CONFIG_MMC=y \
    CONFIG_MMC_SUNXI=y \
    CONFIG_DMA_SUN6I=y \
    CONFIG_SPI_SUN6I=y \
    CONFIG_MTD=y \
    CONFIG_MTD_SPI_NOR=y \
    CONFIG_MTD_SPI_NOR_USE_4K_SECTORS=y \
    CONFIG_SUNXI_WATCHDOG=y \
    CONFIG_SUN8I_THERMAL=y \
    CONFIG_NVMEM_SUNXI_SID=y \
    CONFIG_CPUFREQ_DT=y \
    CONFIG_CPUFREQ_DT_PLATDEV=y \
    CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y \
    CONFIG_CPU_THERMAL=y \
    CONFIG_CPU_FREQ_THERMAL=y \
    CONFIG_THERMAL_DEFAULT_GOV_STEP_WISE=y \
    CONFIG_THERMAL_EMULATION=y \
    CONFIG_RTC_DRV_DS1307=y \
    CONFIG_RTC_HCTOSYS=y \
    CONFIG_RTC_HCTOSYS_DEVICE="rtc0" \
    CONFIG_RTC_SYSTOHC=y \
    CONFIG_RTC_SYSTOHC_DEVICE="rtc0" \
    CONFIG_PANIC_TIMEOUT=10 \
    CONFIG_MT7601U=m \
    CONFIG_NF_NAT=m \
    CONFIG_NF_TABLES=m \
    CONFIG_NF_TABLES_IPV4=y \
    CONFIG_NFT_NAT=m \
    CONFIG_NFT_MASQ=m \
    CONFIG_NFT_FIB_IPV4=m \
    CONFIG_PSTORE=y \
    CONFIG_PSTORE_RAM=y \
    CONFIG_PSTORE_CONSOLE=y \
'

# --- Assertion: USB ports, flash, Wi-Fi, clock, kept messages in the DT ------
# EHCI2, OHCI2, EHCI3, OHCI3: the ports on the 13-pin header (the SSD is on
# one of them). SPI0, the controller of the flash: /dev/mtd0. MMC1, the SDIO
# controller of the RTL8189FTV Wi-Fi chip (child node wifi@1). I2C0: the clock
# module on the 26-pin header.
DEVCTL_KERNEL_DTB ??= ""
DEVCTL_KERNEL_DTB:orange-pi-zero-plus = "allwinner/sun50i-h5-orangepi-zero-plus.dtb"
DEVCTL_KERNEL_OKAY_NODES ??= ""
DEVCTL_KERNEL_OKAY_NODES:orange-pi-zero-plus = " \
    /soc/usb@1c1c000 \
    /soc/usb@1c1c400 \
    /soc/usb@1c1d000 \
    /soc/usb@1c1d400 \
    /soc/spi@1c68000 \
    /soc/mmc@1c10000 \
    /soc/i2c@1c2ac00 \
"
# <node>:<property>=<string>. The clock module (DS1307) is rtc0, the clock the
# kernel sets the system time from. The H5's own clock needs an alias too: its
# driver can start first, and without one it takes the first free number, 0.
DEVCTL_KERNEL_DT_STRINGS ??= ""
DEVCTL_KERNEL_DT_STRINGS:orange-pi-zero-plus = " \
    /soc/i2c@1c2ac00/rtc@68:compatible=dallas,ds1307 \
    /aliases:rtc0=/soc/i2c@1c2ac00/rtc@68 \
    /aliases:rtc1=/soc/rtc@1f00000 \
    /reserved-memory/ramoops@50000000:compatible=ramoops \
"
# <node>:<property>=<hex>[,<hex>]. The memory that keeps the kernel's messages over
# a restart. The place was tested on the board (the access point's design, section
# 7): U-Boot and the starting kernel leave it alone. The kernel, the device tree
# and the FIT have to stay below it.
DEVCTL_KERNEL_DT_NUMBERS ??= ""
DEVCTL_KERNEL_DT_NUMBERS:orange-pi-zero-plus = " \
    /reserved-memory/ramoops@50000000:reg=50000000,80000 \
    /reserved-memory/ramoops@50000000:console-size=40000 \
    /reserved-memory/ramoops@50000000:record-size=10000 \
    /reserved-memory/ramoops@50000000:ecc-size=10 \
"

do_devctl_dtb_assert() {
    [ -n "${DEVCTL_KERNEL_DTB}" ] || return 0
    dtb=${B}/arch/${ARCH}/boot/dts/${DEVCTL_KERNEL_DTB}
    [ -f "$dtb" ] || bbfatal "devctl-dtb-assert: $dtb was not built"
    bad=""
    for node in ${DEVCTL_KERNEL_OKAY_NODES}; do
        status=$(fdtget -t s "$dtb" $node status 2>&1) || true
        bbplain "devctl-dtb-assert: $node status: $status"
        if [ "$status" != okay ]; then
            bad="$bad $node"
        fi
    done
    wrong=""
    for entry in ${DEVCTL_KERNEL_DT_STRINGS}; do
        node=${entry%%:*}
        rest=${entry#*:}
        prop=${rest%%=*}
        value=$(fdtget -t s "$dtb" $node $prop 2>&1) || true
        bbplain "devctl-dtb-assert: $node $prop: $value"
        if [ "$value" != "${rest#*=}" ]; then
            wrong="$wrong $entry"
        fi
    done
    for entry in ${DEVCTL_KERNEL_DT_NUMBERS}; do
        node=${entry%%:*}
        rest=${entry#*:}
        prop=${rest%%=*}
        value=$(fdtget -t x "$dtb" $node $prop 2>&1 | tr ' ' ',') || true
        bbplain "devctl-dtb-assert: $node $prop: $value"
        if [ "$value" != "${rest#*=}" ]; then
            wrong="$wrong $entry"
        fi
    done
    if [ -n "$bad$wrong" ]; then
        bbfatal "devctl-dtb-assert: in $dtb: not okay:${bad:- none}; missing or different:${wrong:- none}"
    fi
}
addtask devctl_dtb_assert after do_compile before do_install do_deploy

# --- Assertion: the CPU's speeds, and the way from the temperature to them ---
# The speeds are exactly these. Without a CPU supply in the device tree the
# kernel changes the speed only and would use any speed in the table, whatever
# the CPU's voltage is: a faster one needs the supply first. So no core has a
# supply either: with one the kernel would change the voltage. The four cores
# share one clock, and the table says so (opp-shared). And the 80 degree limit
# (cpu-hot) slows down the CPU: a cooling device is made for the first core,
# which stands for all four, if it has #cooling-cells. The other values of the
# two limits are those the runbook step 3.21 counts on.
DEVCTL_KERNEL_CPU_SPEEDS ??= ""
DEVCTL_KERNEL_CPU_SPEEDS:orange-pi-zero-plus = "408000000 648000000 816000000"

do_devctl_cpu_speed_assert() {
    [ -n "${DEVCTL_KERNEL_CPU_SPEEDS}" ] || return 0
    dtb=${B}/arch/${ARCH}/boot/dts/${DEVCTL_KERNEL_DTB}
    [ -f "$dtb" ] || bbfatal "devctl-cpu-speed-assert: $dtb was not built"
    bad=""
    speeds=""
    for opp in $(fdtget -l "$dtb" /opp-table-cpu 2>/dev/null || true); do
        # opp-hz has 64 bits: two numbers, the upper one 0.
        hz=$(fdtget -t u "$dtb" /opp-table-cpu/$opp opp-hz 2>&1) || true
        speeds="$speeds ${hz#0 }"
    done
    bbplain "devctl-cpu-speed-assert: speeds:${speeds:- none}"
    [ "$speeds" = " ${DEVCTL_KERNEL_CPU_SPEEDS}" ] || bad="$bad speeds"
    fdtget "$dtb" /opp-table-cpu opp-shared >/dev/null 2>&1 || bad="$bad opp-shared"
    table=$(fdtget -t x "$dtb" /opp-table-cpu phandle 2>/dev/null) || table=none
    for cpu in 0 1 2 3; do
        used=$(fdtget -t x "$dtb" /cpus/cpu@$cpu operating-points-v2 2>/dev/null) || used=missing
        [ "$used" = "$table" ] || bad="$bad cpu@$cpu"
        for supply in cpu-supply cpu0-supply; do
            if fdtget "$dtb" /cpus/cpu@$cpu $supply >/dev/null 2>&1; then
                bad="$bad cpu@$cpu:$supply"
            fi
        done
    done
    cells=$(fdtget -t u "$dtb" /cpus/cpu@0 '#cooling-cells' 2>/dev/null) || cells=missing
    [ "$cells" = 2 ] || bad="$bad cpu@0:cooling-cells"
    zone=/thermal-zones/cpu-thermal
    # <limit>=<temperature>,<hysteresis>,<type>
    for entry in cpu-hot=80000,2000,passive cpu-very-hot=100000,0,critical; do
        trip=${entry%%=*}
        limit=$(fdtget -t u "$dtb" $zone/trips/$trip temperature 2>&1) || true
        below=$(fdtget -t u "$dtb" $zone/trips/$trip hysteresis 2>&1) || true
        type=$(fdtget -t s "$dtb" $zone/trips/$trip type 2>&1) || true
        bbplain "devctl-cpu-speed-assert: $trip: $limit,$below,$type"
        [ "$limit,$below,$type" = "${entry#*=}" ] || bad="$bad $trip"
    done
    hot=$(fdtget -t x "$dtb" $zone/trips/cpu-hot phandle 2>/dev/null) || hot=none
    trip=$(fdtget -t x "$dtb" $zone/cooling-maps/map0 trip 2>/dev/null) || trip=missing
    [ "$trip" = "$hot" ] || bad="$bad map0:trip"
    core=$(fdtget -t x "$dtb" /cpus/cpu@0 phandle 2>/dev/null) || core=none
    cools=$(fdtget -t x "$dtb" $zone/cooling-maps/map0 cooling-device 2>/dev/null) || cools=missing
    [ "${cools%% *}" = "$core" ] || bad="$bad map0:cooling-device"
    if [ -n "$bad" ]; then
        bbfatal "devctl-cpu-speed-assert: in $dtb: wrong or missing:$bad; the speeds must be ${DEVCTL_KERNEL_CPU_SPEEDS}"
    fi
}
addtask devctl_cpu_speed_assert after do_compile before do_install do_deploy

# --- Assertion: U-Boot's bootm can load the kernel ---------------------------
# U-Boot loads the FIT at 0x4B000000 and decompresses the kernel to
# UBOOT_LOADADDRESS (0x40200000). bootm (U-Boot 2026.01) resets the board,
# instead of returning to the boot script, when the decompressed kernel is
# larger than CONFIG_SYS_BOOTM_LEN or overlaps the FIT: a kernel that does not
# fit means a reset loop in which the other slot is never tried. So:
#  - the uncompressed Image is at most DEVCTL_KERNEL_BOOTM_LEN bytes. That is
#    U-Boot's CONFIG_SYS_BOOTM_LEN, and u-boot_%.bbappend asserts the same
#    value in U-Boot's .config: change the two together;
#  - UBOOT_LOADADDRESS + image_size stays below DEVCTL_KERNEL_END_LIMIT.
#    image_size, from the arm64 Image header, is the kernel's size in memory,
#    BSS included. The limit is 0x40000000 + bootm_size (devctl-uboot.env), the
#    top of the window in which bootm places the device tree, below the FIT.
DEVCTL_KERNEL_BOOTM_LEN ??= ""
DEVCTL_KERNEL_BOOTM_LEN:orange-pi-zero-plus = "0x8000000"
DEVCTL_KERNEL_END_LIMIT ??= ""
DEVCTL_KERNEL_END_LIMIT:orange-pi-zero-plus = "0x4A000000"

python do_devctl_size_assert() {
    import struct
    if not d.getVar('DEVCTL_KERNEL_BOOTM_LEN'):
        return
    bootm_len = int(d.getVar('DEVCTL_KERNEL_BOOTM_LEN'), 0)
    end_limit = int(d.getVar('DEVCTL_KERNEL_END_LIMIT'), 0)
    load = int(d.getVar('UBOOT_LOADADDRESS'), 0)
    image = os.path.join(d.getVar('B'), d.getVar('KERNEL_OUTPUT_DIR'), 'Image')
    if not os.path.isfile(image):
        bb.fatal('devctl-size-assert: %s was not built' % image)
    # arm64 Image header (Documentation/arch/arm64/booting.rst): image_size,
    # 64-bit little-endian, at offset 16; magic "ARM\x64" at offset 56.
    with open(image, 'rb') as f:
        header = f.read(64)
    if len(header) < 64 or header[56:60] != b'ARM\x64':
        bb.fatal('devctl-size-assert: %s has no arm64 Image header' % image)
    image_size = struct.unpack_from('<Q', header, 16)[0]
    file_size = os.path.getsize(image)
    end = load + image_size
    bb.plain('devctl-size-assert: Image is %d bytes, limit %d (CONFIG_SYS_BOOTM_LEN 0x%x)'
             % (file_size, bootm_len, bootm_len))
    bb.plain('devctl-size-assert: image_size is %d bytes; in memory 0x%x-0x%x, limit 0x%x'
             % (image_size, load, end, end_limit))
    if image_size == 0:
        bb.fatal('devctl-size-assert: image_size in the header of %s is 0' % image)
    if file_size > bootm_len:
        bb.fatal('devctl-size-assert: Image is %d bytes, over CONFIG_SYS_BOOTM_LEN 0x%x (%d)'
                 % (file_size, bootm_len, bootm_len))
    if end >= end_limit:
        bb.fatal('devctl-size-assert: kernel ends at 0x%x in memory, not below 0x%x'
                 % (end, end_limit))
}
addtask devctl_size_assert after do_compile before do_install do_deploy
