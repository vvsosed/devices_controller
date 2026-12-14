# devctl-image-checks: fail the image build when the root file system, or the
# image file made from it, is not what the board needs to boot.
#
# Root file system checks (devctl_image_checks) look at ${IMAGE_ROOTFS} as it
# will be packed. They run in do_image as the last IMAGE_PREPROCESS_COMMAND,
# so after do_rootfs has run every ROOTFS_POSTPROCESS_COMMAND: overlayfs-etc's
# step that renames /sbin/init and installs the pre-init, the read-only-rootfs
# hook, the password and login features. Each check prints what it saw and
# reports every problem it finds with devctl_check_failed; once all checks
# have run, the build stops if any problem was reported, so a single build
# shows every failing check.
#
# To add a root file system check: write a devctl_check_<what> function in
# the "Checks" section and call it from devctl_image_checks. Paths in the
# image are ${IMAGE_ROOTFS}/<path>. test -e and test -f follow symbolic links
# on the build host, so a link with an absolute target is resolved outside the
# image: look at links with test -L and readlink.
#
# The image file check (devctl_image_file_checks) runs in do_image_complete,
# after the SquashFS has been made.

# --- Runner -------------------------------------------------------------------

devctl_check_failed() {
	bberror "devctl-image-checks: $*"
	# expr, not $((...)): BitBake's shell parser does not handle arithmetic.
	devctl_failures=$(expr $devctl_failures + 1)
}

devctl_image_checks() {
	devctl_failures=0
	devctl_check_fitimage
	devctl_check_preinit
	devctl_check_data_mountpoint
	devctl_check_volatile_log
	devctl_check_no_plain_kernel
	devctl_check_uboot_env_files
	devctl_check_wifi_driver
	devctl_check_regulatory_db
	if [ "$devctl_failures" -gt 0 ]; then
		bbfatal "devctl-image-checks: $devctl_failures problem(s) in the root file system, listed above"
	fi
	bbplain "devctl-image-checks: root file system checks passed"
}
IMAGE_PREPROCESS_COMMAND:append = " devctl_image_checks"

# --- Checks -------------------------------------------------------------------

# U-Boot loads the kernel and device tree from /boot/fitImage inside the slot.
# Its SquashFS reader does not follow symbolic links.
devctl_check_fitimage() {
	f=${IMAGE_ROOTFS}/boot/fitImage
	if [ -L "$f" ]; then
		bbplain "devctl-image-checks: /boot/fitImage: symbolic link to $(readlink "$f")"
		devctl_check_failed "/boot/fitImage is a symbolic link; U-Boot's SquashFS reader needs a regular file"
	elif [ ! -e "$f" ]; then
		bbplain "devctl-image-checks: /boot/fitImage: missing"
		devctl_check_failed "/boot/fitImage is missing"
	elif [ ! -f "$f" ]; then
		bbplain "devctl-image-checks: /boot/fitImage: not a regular file"
		devctl_check_failed "/boot/fitImage is not a regular file"
	else
		size=$(stat -c %s "$f")
		bbplain "devctl-image-checks: /boot/fitImage: regular file, $size bytes"
		if [ "$size" -le 1048576 ]; then
			devctl_check_failed "/boot/fitImage is $size bytes, not larger than 1 MiB (1048576 bytes)"
		fi
	fi
}

# The kernel starts /sbin/init: it must be the devctl pre-init (overlayfs-etc,
# OVERLAYFS_ETC_INIT_TEMPLATE), which ends by starting /sbin/init.orig.
devctl_check_preinit() {
	init=${IMAGE_ROOTFS}/sbin/init
	orig=${IMAGE_ROOTFS}/sbin/init.orig
	if [ -L "$orig" ]; then
		bbplain "devctl-image-checks: /sbin/init.orig: symbolic link to $(readlink "$orig")"
	elif [ -e "$orig" ]; then
		bbplain "devctl-image-checks: /sbin/init.orig: present"
	else
		bbplain "devctl-image-checks: /sbin/init.orig: missing"
	fi
	if [ ! -e "$orig" ]; then
		devctl_check_failed "/sbin/init.orig is missing or a dangling link: the pre-init has no init to start"
	fi
	if [ -f "$init" ] && grep -qxF '# devctl-preinit' "$init"; then
		bbplain "devctl-image-checks: /sbin/init: has the line '# devctl-preinit'"
		if [ ! -x "$init" ]; then
			devctl_check_failed "/sbin/init is not executable"
		fi
	else
		bbplain "devctl-image-checks: /sbin/init: no line '# devctl-preinit'"
		devctl_check_failed "/sbin/init is not the devctl pre-init (no line '# devctl-preinit')"
	fi
}

# The pre-init mounts the data partition on /data. The root file system is
# read-only, so the mount point must exist in the image; anything in it would
# be hidden by the mount.
devctl_check_data_mountpoint() {
	dir=${IMAGE_ROOTFS}/data
	if [ -L "$dir" ] || [ ! -d "$dir" ]; then
		bbplain "devctl-image-checks: /data: missing or not a directory"
		devctl_check_failed "/data is missing or not a directory"
	else
		content=$(ls -A "$dir")
		if [ -n "$content" ]; then
			bbplain "devctl-image-checks: /data: directory holding: $(echo $content)"
			devctl_check_failed "/data is not empty"
		else
			bbplain "devctl-image-checks: /data: empty directory"
		fi
	fi
}

# Logs are not persistent (spec 8.4): /var/log is in the RAM-backed
# /var/volatile.
devctl_check_volatile_log() {
	log=${IMAGE_ROOTFS}/var/log
	if [ -L "$log" ]; then
		target=$(readlink "$log")
		bbplain "devctl-image-checks: /var/log: symbolic link to $target"
		case "$target" in
		volatile | volatile/* | /var/volatile | /var/volatile/*) ;;
		*) devctl_check_failed "/var/log links to $target, not into /var/volatile" ;;
		esac
	else
		bbplain "devctl-image-checks: /var/log: not a symbolic link"
		devctl_check_failed "/var/log is not a symbolic link into /var/volatile"
	fi
}

# The kernel is in the root file system only inside /boot/fitImage. An
# uncompressed Image next to it is about 30 MB of nothing (kernel-base must
# not recommend kernel-image: recipes-kernel/linux/linux-mainline_%.bbappend).
devctl_check_no_plain_kernel() {
	boot=${IMAGE_ROOTFS}/boot
	if [ ! -d "$boot" ]; then
		bbplain "devctl-image-checks: /boot: missing"
		return 0
	fi
	bbplain "devctl-image-checks: /boot holds: $(ls -A "$boot" | tr '\n' ' ')"
	found=$(find "$boot" -maxdepth 1 \( -name Image -o -name 'Image-*' \) -printf '%f ')
	if [ -n "$found" ]; then
		devctl_check_failed "/boot holds an uncompressed kernel: $found"
	fi
}

# The U-Boot environment tools on Linux need the flash layout
# (/etc/fw_env.config) and U-Boot's built-in default environment
# (/etc/u-boot-initial-env), which they use when the flash holds no valid
# environment. An environment written without bootcmd leaves U-Boot at its
# prompt.
devctl_check_uboot_env_files() {
	config=${IMAGE_ROOTFS}/etc/fw_env.config
	defaults=${IMAGE_ROOTFS}/etc/u-boot-initial-env
	if [ -f "$config" ]; then
		bbplain "devctl-image-checks: /etc/fw_env.config: $(grep -v '^#' "$config" | tr '\n' ';')"
	else
		bbplain "devctl-image-checks: /etc/fw_env.config: missing"
		devctl_check_failed "/etc/fw_env.config is missing"
	fi
	if [ -f "$defaults" ]; then
		for name in bootcmd devctl_slot; do
			if grep -q "^$name=" "$defaults"; then
				bbplain "devctl-image-checks: /etc/u-boot-initial-env: has a $name= line"
			else
				bbplain "devctl-image-checks: /etc/u-boot-initial-env: no $name= line"
				devctl_check_failed "/etc/u-boot-initial-env has no $name= line"
			fi
		done
	else
		bbplain "devctl-image-checks: /etc/u-boot-initial-env: missing"
		devctl_check_failed "/etc/u-boot-initial-env is missing"
	fi
}

# The Wi-Fi driver (recipes-kernel/rtl8189fs) is loaded at boot: 8189fs.ko is
# in the module tree, depmod has listed it in modules.dep (modprobe finds a
# module and the modules it needs there), and a modules-load.d file that
# systemd-modules-load reads names it.
devctl_check_wifi_driver() {
	modules=${IMAGE_ROOTFS}${nonarch_base_libdir}/modules
	# "|| true": BitBake runs shell functions with set -e, and these two
	# fail when there is nothing to find.
	found=$(find "$modules" -name 8189fs.ko -printf '%P ' 2>/dev/null || true)
	if [ -n "$found" ]; then
		bbplain "devctl-image-checks: 8189fs.ko in ${nonarch_base_libdir}/modules: $found"
	else
		bbplain "devctl-image-checks: 8189fs.ko in ${nonarch_base_libdir}/modules: none"
		devctl_check_failed "8189fs.ko (Wi-Fi driver) is not in ${nonarch_base_libdir}/modules"
	fi
	dep=$(cat "$modules"/*/modules.dep 2>/dev/null | grep -E '(^|/)8189fs\.ko:' || true)
	if [ -n "$dep" ]; then
		bbplain "devctl-image-checks: modules.dep: $dep"
	else
		bbplain "devctl-image-checks: modules.dep: no line for 8189fs.ko"
		devctl_check_failed "modules.dep has no line for 8189fs.ko"
	fi
	autoload=""
	for dir in ${sysconfdir}/modules-load.d ${nonarch_libdir}/modules-load.d; do
		for conf in ${IMAGE_ROOTFS}$dir/*.conf; do
			if [ -f "$conf" ] && [ ! -L "$conf" ] && grep -qx '8189fs' "$conf"; then
				autoload="$autoload $dir/$(basename "$conf")"
			fi
		done
	done
	if [ -n "$autoload" ]; then
		bbplain "devctl-image-checks: modules-load.d files naming 8189fs:$autoload"
	else
		bbplain "devctl-image-checks: modules-load.d files naming 8189fs: none"
		devctl_check_failed "no file in ${sysconfdir}/modules-load.d or ${nonarch_libdir}/modules-load.d loads 8189fs at boot"
	fi
}

# cfg80211 (a module: recipes-kernel/linux/files/devctl.cfg) loads the
# regulatory database and its signature from the firmware directory when it
# loads. The kernel reads them as /lib/firmware/<name>, which must lead to the
# installed file inside the image (test -ef follows links on the build host,
# so a /lib link with an absolute target fails this check).
devctl_check_regulatory_db() {
	for name in regulatory.db regulatory.db.p7s; do
		f=${IMAGE_ROOTFS}${nonarch_base_libdir}/firmware/$name
		if [ -f "$f" ] && [ ! -L "$f" ]; then
			bbplain "devctl-image-checks: ${nonarch_base_libdir}/firmware/$name: regular file, $(stat -c %s "$f") bytes"
			if [ ! "${IMAGE_ROOTFS}/lib/firmware/$name" -ef "$f" ]; then
				devctl_check_failed "/lib/firmware/$name, where the kernel reads it, does not lead to ${nonarch_base_libdir}/firmware/$name in the image"
			fi
		else
			bbplain "devctl-image-checks: ${nonarch_base_libdir}/firmware/$name: missing or not a regular file"
			devctl_check_failed "${nonarch_base_libdir}/firmware/$name is missing or not a regular file"
		fi
	done
}

# --- The image file -------------------------------------------------------------

# U-Boot's SquashFS reader and the kernel (CONFIG_SQUASHFS_ZLIB=y, asserted in
# recipes-kernel/linux/linux-mainline_%.bbappend) both read gzip, which is
# mksquashfs's default. An image compressed otherwise builds and cannot boot.
devctl_image_file_checks() {
	image=${IMGDEPLOYDIR}/${IMAGE_NAME}.squashfs
	if [ ! -f "$image" ]; then
		bbfatal "devctl-image-checks: $image was not built"
	fi
	compression=$(unsquashfs -s "$image" | sed -n 's/^Compression //p')
	bbplain "devctl-image-checks: $(basename "$image"): $(stat -c %s "$image") bytes, compression: $compression"
	if [ "$compression" != gzip ]; then
		bbfatal "devctl-image-checks: $(basename "$image") is not gzip-compressed (unsquashfs -s reports compression: $compression)"
	fi
}
IMAGE_POSTPROCESS_COMMAND += "devctl_image_file_checks"
do_image_complete[depends] += "squashfs-tools-native:do_populate_sysroot"
