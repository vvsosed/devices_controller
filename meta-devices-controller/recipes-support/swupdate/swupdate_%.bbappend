# SWUpdate as a command only (spec 8.3): built from our own defconfig, which
# replaces meta-swupdate's (the recipe derives its DEPENDS from it), with no
# web server, Lua, download, suricatta or flash handlers. The image installs
# it to write the inactive slot's partition and switch the U-Boot environment.
FILESEXTRAPATHS:prepend := "${THISDIR}/swupdate:"

# meta-swupdate enables swupdate.service and swupdate.socket (a daemon with a
# control socket); nothing starts SWUpdate here but the update command.
SYSTEMD_AUTO_ENABLE:${PN} = "disable"

# --- Assertion: the configuration is the one the update file needs ------------
# Every line of the defconfig that turns something on is in the final .config
# (Kconfig drops a symbol silently when it does not exist or its dependencies
# are not met). Beyond the plan's list: the bootloader handler, without which
# SWUpdate refuses a sw-description that has a bootenv section ("bootloader
# support absent", core/parser.c), and U-Boot as the default bootloader
# interface, so that bootenv is written to the U-Boot environment. The plan's
# CONFIG_HAVE_DOT_CONFIG=y is not used: no such symbol exists in this SWUpdate.
inherit devctl-config-assert

DEVCTL_REQUIRED_CONFIG = ' \
    CONFIG_HW_COMPATIBILITY=y \
    CONFIG_HW_COMPATIBILITY_FILE="/usr/share/devctl/hwrevision" \
    CONFIG_SW_VERSIONS_FILE="/etc/sw-versions" \
    CONFIG_UBOOT=y \
    CONFIG_UBOOT_FWENV="/etc/fw_env.config" \
    CONFIG_UBOOT_DEFAULTENV="/etc/u-boot-initial-env" \
    CONFIG_SSL_IMPL_OPENSSL=y \
    CONFIG_HASH_VERIFY=y \
    CONFIG_SIGNED_IMAGES=y \
    CONFIG_SIGALG_RAWRSA=y \
    CONFIG_GUNZIP=y \
    CONFIG_LIBCONFIG=y \
    CONFIG_RAW=y \
    CONFIG_BOOTLOADERHANDLER=y \
    CONFIG_BOOTLOADER_DEFAULT_UBOOT=y \
'

# --- Assertion: nothing the design excludes is on ------------------------------
# Kconfig turns on any symbol the defconfig does not mention whose default is
# y and whose dependencies are met; SWUpdate's Makefile.deps reports every
# library as present, so MTD, LUA and SIGALG_CMS would be on. Checked in the
# final .config: none of these is y or m. Signature checks other than RSA
# PKCS#1 v1.5 are excluded too: SWUpdate verifies with the first provider
# registered, and the update file is signed with RSA PKCS#1 v1.5.
DEVCTL_EXCLUDED_CONFIG = " \
    CONFIG_WEBSERVER CONFIG_MONGOOSE CONFIG_MONGOOSESSL CONFIG_MONGOOSEIPV6 CONFIG_LWS \
    CONFIG_LUA CONFIG_LUASCRIPTHANDLER CONFIG_EMBEDDED_LUA_HANDLER CONFIG_LUAEXTERNAL \
    CONFIG_DOWNLOAD CONFIG_DOWNLOAD_SSL CONFIG_CHANNEL_CURL CONFIG_CHANNEL_CURL_SSL \
    CONFIG_CURL CONFIG_CURL_SSL CONFIG_DELTA CONFIG_SWUFORWARDER_HANDLER \
    CONFIG_SURICATTA CONFIG_SURICATTA_SSL CONFIG_SURICATTA_HAWKBIT CONFIG_SURICATTA_LUA \
    CONFIG_SURICATTA_WFX CONFIG_SURICATTA_MENDER CONFIG_SURICATTA_GENERAL \
    CONFIG_SURICATTA_THINGSBOARD CONFIG_EMBEDDED_SURICATTA_LUA \
    CONFIG_MTD CONFIG_CFI CONFIG_CFIHAMMING1 CONFIG_UBIVOL CONFIG_UBIATTACH CONFIG_SSBLSWITCH \
    CONFIG_SIGALG_CMS CONFIG_SIGALG_RSAPSS CONFIG_SIGALG_GPG \
"

python do_devctl_config_exclude() {
    config = os.path.join(d.getVar('B'), '.config')
    if not os.path.isfile(config):
        bb.fatal('devctl-config-exclude: %s does not exist' % config)
    on = {}
    with open(config, encoding='utf-8', errors='replace') as f:
        for line in f:
            name, sep, value = line.rstrip('\n').partition('=')
            if name.startswith('CONFIG_') and sep and value in ('y', 'm'):
                on[name] = value
    bb.plain('devctl-config-exclude: on in %s: %s' % (config, ' '.join(sorted(on))))
    excluded = (d.getVar('DEVCTL_EXCLUDED_CONFIG') or '').split()
    found = ['%s=%s' % (name, on[name]) for name in excluded if name in on]
    if found:
        bb.fatal('devctl-config-exclude: %d excluded option(s) on in %s:\n    %s'
                 % (len(found), config, '\n    '.join(found)))
    bb.plain('devctl-config-exclude: none of the %d excluded options is on' % len(excluded))
}
addtask devctl_config_exclude after do_configure before do_compile
