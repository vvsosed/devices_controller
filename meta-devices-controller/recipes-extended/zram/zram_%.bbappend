FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI:append = " file://zram"

do_install:append() {
    install -d ${D}${sysconfdir}/default
    install -m 0644 ${UNPACKDIR}/zram ${D}${sysconfdir}/default/zram
}

# zram is built into the kernel (CONFIG_ZRAM=y), not a loadable module, so
# there is no kernel-module-zram package to recommend (kernel.bbclass only
# makes kernel-module-<name> packages for real .ko files). Dropping upstream's
# RRECOMMENDS stops do_rootfs logging an unsatisfied recommendation on every
# build. Upstream's zram-swap-init still runs 'modprobe -q zram || true': with
# zram built in, kmod's modprobe finds it in modules.builtin and does nothing.
RRECOMMENDS:${PN} = ""

# Upstream's FILES:${PN} already covers the whole ${sysconfdir} tree, so the
# new /etc/default/zram needs no FILES addition.
