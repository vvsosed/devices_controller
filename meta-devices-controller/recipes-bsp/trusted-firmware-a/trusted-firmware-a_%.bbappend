# Link Trusted Firmware for the Orange Pi Zero Plus with the compiler driver.
#
# TF-A's sun50i_a64 platform forces ENABLE_LTO := 1 ("due to memory
# constraints"), and with LTO TF-A passes -fuse-linker-plugin to the linker.
# meta-arm's recipe sets LD to the bare linker (ld.bfd), which rejects that
# option ("-f may not be used without -shared"), so bl31 does not link. With
# a GCC compiler TF-A's own default linker is the compiler itself; this
# restores that default. The later LD= on the make command line wins.
EXTRA_OEMAKE:append:orange-pi-zero-plus = " LD='${@remove_options_tail(d.getVar('CC'))}'"
