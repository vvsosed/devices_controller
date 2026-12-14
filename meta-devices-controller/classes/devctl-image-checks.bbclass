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
	devctl_check_dropbear
	devctl_check_ssh_claim
	devctl_check_root_overlay_mode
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

# Dropbear (spec 8.7), as the image ships it, unclaimed. /etc/default/dropbear
# is read by dropbear@.service (EnvironmentFile=) on every connection:
# DROPBEAR_EXTRA_ARGS holds -B (empty passwords, from allow-empty-password) and
# neither -w (no root login) nor -s (no password login: that is what the claim
# adds on the first login, and an image that ships it would lock everyone
# out). DROPBEAR_RSAKEY_DIR must be /etc/dropbear, the persistent /etc overlay:
# the read-only-rootfs hook of oe-core's rootfs-postcommands would otherwise
# append DROPBEAR_RSAKEY_DIR=/var/lib/dropbear, which is volatile here, and the
# host key would change at every boot. A later assignment wins in an
# EnvironmentFile, so the last line of each variable is the one that counts,
# and any line of DROPBEAR_RSAKEY_DIR that is not /etc/dropbear fails.
devctl_check_dropbear() {
	f=${IMAGE_ROOTFS}${sysconfdir}/default/dropbear
	if [ -f "$f" ] && [ ! -L "$f" ]; then
		bbplain "devctl-image-checks: ${sysconfdir}/default/dropbear: $(grep '^DROPBEAR' "$f" | tr '\n' ';')"
		# "|| true": BitBake runs shell functions with set -e.
		args=$(grep '^DROPBEAR_EXTRA_ARGS=' "$f" | tail -n 1 || true)
		keydirs=$(grep '^DROPBEAR_RSAKEY_DIR=' "$f" || true)
		lastkeydir=$(echo "$keydirs" | tail -n 1)
		# The claim reads and edits the file as one DROPBEAR_EXTRA_ARGS="..."
		# line: it refuses to claim with none or several (Dropbear's unit
		# would take the last), and its sed matches only the quoted form.
		count=$(grep -c '^DROPBEAR_EXTRA_ARGS=' "$f" || true)
		quoted=$(grep -c '^DROPBEAR_EXTRA_ARGS=".*"$' "$f" || true)
		if [ "$count" != 1 ] || [ "$quoted" != 1 ]; then
			devctl_check_failed "$f has $count DROPBEAR_EXTRA_ARGS= line(s), $quoted of the form DROPBEAR_EXTRA_ARGS=\"...\": exactly one, quoted, is required (the claim could not add -s)"
		fi
		case "$args" in
		*-B*) ;;
		*) devctl_check_failed "dropbear arguments ($args) do not contain -B: root cannot log in with its empty password" ;;
		esac
		case "$args" in
		*-w*) devctl_check_failed "dropbear arguments ($args) contain -w: root login is refused" ;;
		esac
		case "$args" in
		*-s*) devctl_check_failed "dropbear arguments ($args) contain -s: the image would ship with password login already off" ;;
		esac
		if [ "$lastkeydir" != "DROPBEAR_RSAKEY_DIR=/etc/dropbear" ]; then
			devctl_check_failed "the last DROPBEAR_RSAKEY_DIR line is '$lastkeydir', not DROPBEAR_RSAKEY_DIR=/etc/dropbear: the host key would not persist"
		fi
		if [ "$(echo "$keydirs" | grep -c .)" -gt 1 ]; then
			devctl_check_failed "more than one DROPBEAR_RSAKEY_DIR line ($(echo $keydirs)): the host key directory must be set once, to /etc/dropbear"
		fi
	else
		bbplain "devctl-image-checks: ${sysconfdir}/default/dropbear: missing or not a regular file"
		devctl_check_failed "${sysconfdir}/default/dropbear is missing or not a regular file"
	fi
	dropin=${IMAGE_ROOTFS}${systemd_system_unitdir}/dropbear.socket.d/10-devctl-require-data.conf
	if [ -f "$dropin" ] && [ ! -L "$dropin" ] && grep -qx 'ConditionPathIsMountPoint=/data' "$dropin"; then
		bbplain "devctl-image-checks: dropbear.socket.d/10-devctl-require-data.conf: has ConditionPathIsMountPoint=/data"
	else
		bbplain "devctl-image-checks: dropbear.socket.d/10-devctl-require-data.conf: missing or without ConditionPathIsMountPoint=/data"
		devctl_check_failed "${systemd_system_unitdir}/dropbear.socket.d/10-devctl-require-data.conf is missing or lacks ConditionPathIsMountPoint=/data: Dropbear would run in a degraded boot"
	fi
	socket=${IMAGE_ROOTFS}${sysconfdir}/systemd/system/sockets.target.wants/dropbear.socket
	if [ -L "$socket" ]; then
		bbplain "devctl-image-checks: dropbear.socket: enabled (link to $(readlink "$socket"))"
	else
		bbplain "devctl-image-checks: dropbear.socket: not enabled"
		devctl_check_failed "dropbear.socket is not enabled in sockets.target.wants"
	fi
}

# The claim (devctl-ssh-bootstrap): the script and the login hook that starts
# it are installed and executable, and so are the two Dropbear tools it runs
# (symbolic links to dropbearmulti; test -x follows a relative link).
devctl_check_ssh_claim() {
	for f in ${sbindir}/dropbearkey ${sbindir}/dropbearconvert; do
		if [ -x "${IMAGE_ROOTFS}$f" ]; then
			bbplain "devctl-image-checks: $f: executable ($(readlink "${IMAGE_ROOTFS}$f" || echo file))"
		else
			bbplain "devctl-image-checks: $f: missing or not executable"
			devctl_check_failed "$f is missing or not executable: the claim cannot generate a key"
		fi
	done
	for f in ${libexecdir}/devctl-ssh-bootstrap/claim ${sysconfdir}/profile.d/devctl-ssh-claim.sh; do
		if [ -f "${IMAGE_ROOTFS}$f" ] && [ -x "${IMAGE_ROOTFS}$f" ]; then
			bbplain "devctl-image-checks: $f: executable file"
		else
			bbplain "devctl-image-checks: $f: missing or not executable"
			devctl_check_failed "$f is missing or not executable"
		fi
	done
}

# /root holds the owner's authorized_keys. systemd makes the overlay's upper
# directory when it mounts, with the mount unit's DirectoryMode= (default
# 0755), and /root shows the upper directory's mode: root.mount must set 0700
# (recipes-core/devctl-overlayfs-root/files/devctl-root-mode.conf).
devctl_check_root_overlay_mode() {
	dir=${IMAGE_ROOTFS}${systemd_system_unitdir}/root.mount.d
	mode=$(cat "$dir"/*.conf 2>/dev/null | grep -x 'DirectoryMode=.*' | tail -n 1 || true)
	if [ -n "$mode" ]; then
		bbplain "devctl-image-checks: root.mount.d: $mode"
	else
		bbplain "devctl-image-checks: root.mount.d: no DirectoryMode= line"
	fi
	if [ "$mode" != "DirectoryMode=0700" ]; then
		devctl_check_failed "root.mount.d does not set DirectoryMode=0700: /root would be 0755 on a normal boot"
	fi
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
