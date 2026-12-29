# devctl-image-checks: fail the image build when the root file system, or the
# image file made from it, is not what the board needs to boot.
#
# Root file system checks (devctl_image_checks) look at ${IMAGE_ROOTFS} as it
# will be packed. They run when do_image ends, as its postfunc: after
# do_rootfs has run every ROOTFS_POSTPROCESS_COMMAND (overlayfs-etc's step
# that renames /sbin/init and installs the pre-init, the read-only-rootfs
# hook, the password and login features) and after do_image has run every
# IMAGE_PREPROCESS_COMMAND. Not as one of those: a class inherited after this
# one (oe-core's image-combined-dbg, which copies the debug files into the
# root, comes through IMAGE_CLASSES, inherited at the end of the recipe) or a
# bbappend of the image appends its command after ours. Nothing changes the
# root between do_image and the do_image_<type> tasks that pack it (no layer
# used here adds a do_image postfunc or a task in between). Each check prints
# what it saw and reports every problem it finds with devctl_check_failed;
# once all checks have run, the build stops if any problem was reported, so a
# single build shows every failing check.
#
# To add a root file system check: write a devctl_check_<what> function in
# the "Checks" section and call it from devctl_image_checks. Get the build
# host's path of a file in the image with devctl_image_path <path> (every
# symbolic link resolved inside the image, as on the device) or
# devctl_image_path_nofollow <path> (all but the last component: to look at a
# link itself with test -L and readlink). Never test, read or grep
# ${IMAGE_ROOTFS}/<path> directly: test -e, -f, -x, cat and grep follow links
# on the build host, where a link with an absolute target leads out of the
# image (the image has hundreds of absolute links: /usr/bin/awk ->
# /usr/bin/busybox.nosuid, every enabled unit). grep -r follows only the
# links given on its command line, which devctl_image_path resolves.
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
	devctl_check_journal_on_data
	devctl_check_pstore
	devctl_check_one_log_daemon
	devctl_check_no_plain_kernel
	devctl_check_uboot_env_files
	devctl_check_wifi_driver
	devctl_check_wifi_driver_options
	devctl_check_regulatory_db
	devctl_check_dropbear
	devctl_check_ssh_claim
	devctl_check_root_overlay_mode
	devctl_check_network
	devctl_check_clock
	devctl_check_wpa_umask home0
	devctl_check_wpa_umask ap0
	devctl_check_networkd_storage
	devctl_check_hostname
	devctl_check_avahi
	devctl_check_one_mdns_responder
	devctl_check_zram
	devctl_check_watchdog
	devctl_check_update
	devctl_check_update_command
	devctl_check_admin_tools
	devctl_check_no_private_key
	if [ "$devctl_failures" -gt 0 ]; then
		bbfatal "devctl-image-checks: $devctl_failures problem(s) in the root file system, listed above"
	fi
	bbplain "devctl-image-checks: root file system checks passed"
}
do_image[postfuncs] += "devctl_image_checks"

# devctl_image_path <path>: the build host's path of <path> in the image, with
# every symbolic link on the way resolved inside ${IMAGE_ROOTFS}: an absolute
# target from the image's root, a relative one from the link's directory, ".."
# never above the root. Nothing on the way is followed on the build host. The
# path printed need not exist; a loop of links prints a path that does not.
# (Run in $(...), so its variables do not leak into the caller's.)
devctl_image_path() {
	rest=$1
	resolved=
	hops=0
	while [ -n "$rest" ]; do
		comp=${rest%%/*}
		case "$rest" in
		*/*) rest=${rest#*/} ;;
		*) rest= ;;
		esac
		case "$comp" in
		"" | .) ;;
		..) resolved=${resolved%/*} ;;
		*)
			if [ -L "${IMAGE_ROOTFS}$resolved/$comp" ]; then
				hops=$(expr $hops + 1)
				if [ "$hops" -gt 40 ]; then
					echo "${IMAGE_ROOTFS}/.devctl-link-loop"
					return 0
				fi
				target=$(readlink "${IMAGE_ROOTFS}$resolved/$comp")
				case "$target" in
				/*) resolved= ;;
				esac
				rest=$target/$rest
			else
				resolved=$resolved/$comp
			fi
			;;
		esac
	done
	echo "${IMAGE_ROOTFS}$resolved"
}

# devctl_image_path_nofollow <path>: as devctl_image_path, but the last
# component is not followed, so a link there can be looked at itself.
devctl_image_path_nofollow() {
	echo "$(devctl_image_path "$(dirname "$1")")/$(basename "$1")"
}

# devctl_image_name <host path>: the path in the image, for messages.
devctl_image_name() {
	echo "$1" | sed "s#^${IMAGE_ROOTFS}##"
}

# --- Checks -------------------------------------------------------------------

# U-Boot loads the kernel and device tree from /boot/fitImage inside the slot.
# Its SquashFS reader does not follow symbolic links.
devctl_check_fitimage() {
	f=$(devctl_image_path_nofollow /boot/fitImage)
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
# OVERLAYFS_ETC_INIT_TEMPLATE), which ends by starting /sbin/init.orig: that
# must lead, inside the image, to an executable file (systemd).
devctl_check_preinit() {
	init=$(devctl_image_path /sbin/init)
	link=$(devctl_image_path_nofollow /sbin/init.orig)
	orig=$(devctl_image_path /sbin/init.orig)
	if [ -L "$link" ]; then
		bbplain "devctl-image-checks: /sbin/init.orig: symbolic link to $(readlink "$link"), leads to $(devctl_image_name "$orig")"
	elif [ -e "$link" ]; then
		bbplain "devctl-image-checks: /sbin/init.orig: present"
	else
		bbplain "devctl-image-checks: /sbin/init.orig: missing"
	fi
	if [ ! -f "$orig" ] || [ ! -x "$orig" ]; then
		devctl_check_failed "/sbin/init.orig is missing or does not lead to an executable file in the image: the pre-init has no init to start"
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
	dir=$(devctl_image_path_nofollow /data)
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

# /var/log is in the RAM-backed /var/volatile (spec 8.4), the same with and
# without /data. Only the journal's directory in it comes from /data:
# devctl_check_journal_on_data.
devctl_check_volatile_log() {
	log=$(devctl_image_path_nofollow /var/log)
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

# The journal is on /data and survives a restart (recipes-core/devctl-journal):
# a bind mount puts /data/log/journal at /var/log/journal, and the service that
# moves the journal there from /run needs the mount. Without /data the mount is
# skipped and the journal stays in RAM. If the service did not need the mount, a
# mount that fails would leave an empty directory in the RAM disk
# /var/volatile, and the journal would go there with the limit meant for the SSD.
# The mount unit names /var/volatile/log because systemd refuses a mount point
# with a symbolic link in its path.
devctl_check_journal_on_data() {
	devctl_check_lines ${systemd_system_unitdir}/var-volatile-log-journal.mount \
		"ConditionPathIsMountPoint=/data" "What=/data/log/journal" \
		"Where=/var/volatile/log/journal" "Type=none" "Options=bind"
	devctl_check_lines ${systemd_system_unitdir}/systemd-journal-flush.service.d/10-devctl-journal-on-data.conf \
		"RequiresMountsFor=/var/volatile/log/journal"
	devctl_check_lines ${systemd_unitdir}/journald.conf.d/10-devctl-journal.conf \
		"Storage=auto" "SystemMaxUse=500M" "SyncIntervalSec=1min"

	wants=${systemd_system_unitdir}/sysinit.target.wants/systemd-journal-flush.service
	if [ -f "$(devctl_image_path $wants)" ]; then
		bbplain "devctl-image-checks: systemd-journal-flush.service: wanted by sysinit.target"
	else
		bbplain "devctl-image-checks: systemd-journal-flush.service: not wanted by sysinit.target"
		devctl_check_failed "systemd-journal-flush.service does not run at startup: the journal would stay in RAM"
	fi

	# journald looks in /var/log/journal: that has to be the mount point.
	log=$(devctl_image_path /var/log)
	if [ "$log" != "${IMAGE_ROOTFS}/var/volatile/log" ]; then
		devctl_check_failed "/var/log is not /var/volatile/log, where the journal is mounted: the journal would stay in RAM"
	fi

	devctl_check_only_setting journald.conf Storage=auto SystemMaxUse=500M SyncIntervalSec=1min
}

# devctl_check_only_setting <name>.conf <setting=value>...: no <name>.conf and no file
# in <name>.conf.d, of systemd's or in /etc, sets one of these to another value. It
# could win over ours.
devctl_check_only_setting() {
	conf_name=$1
	shift
	for dir in ${systemd_unitdir} ${sysconfdir}/systemd; do
		for conf in "$(devctl_image_path $dir)/$conf_name" "$(devctl_image_path $dir/$conf_name.d)"/*.conf; do
			name=${conf#${IMAGE_ROOTFS}}
			file=$(devctl_image_path "$name")
			if [ ! -f "$file" ]; then
				continue
			fi
			for setting in "$@"; do
				other=$(grep -E "^[[:space:]]*${setting%%=*}[[:space:]]*=" "$file" | grep -Fvx "$setting" | tr '\n' ';' || true)
				if [ -n "$other" ]; then
					devctl_check_failed "$name has $other instead of $setting"
				fi
			done
		done
	done
}

# The kernel's messages from before a crash or a freeze: the kernel keeps them in RAM
# (the kernel recipe checks that), and systemd-pstore.service puts them into the log
# at the next start. Without the drop-in the service fails: it asks for a directory
# in /var/lib, which cannot be written that early.
devctl_check_pstore() {
	devctl_check_lines ${systemd_unitdir}/pstore.conf.d/10-devctl-pstore.conf \
		"[PStore]" "Storage=journal" "Unlink=yes"
	devctl_check_lines ${systemd_system_unitdir}/systemd-pstore.service.d/10-devctl-no-state-directory.conf \
		"[Service]" "StateDirectory="
	devctl_check_only_setting pstore.conf Storage=journal Unlink=yes

	if [ -x "$(devctl_image_path ${systemd_unitdir}/systemd-pstore)" ]; then
		bbplain "devctl-image-checks: systemd-pstore: installed"
	else
		bbplain "devctl-image-checks: systemd-pstore: missing"
		devctl_check_failed "${systemd_unitdir}/systemd-pstore is not in the image: nothing would copy the kernel's messages into the log"
	fi

	wants=${sysconfdir}/systemd/system/sysinit.target.wants/systemd-pstore.service
	if [ -f "$(devctl_image_path $wants)" ]; then
		bbplain "devctl-image-checks: systemd-pstore.service: wanted by sysinit.target"
	else
		bbplain "devctl-image-checks: systemd-pstore.service: not wanted by sysinit.target"
		devctl_check_failed "systemd-pstore.service does not run at startup: the kernel's messages would stay out of the log"
	fi
}

# devctl_check_lines <file in the image> <line>...: the file exists and has each
# of these lines, exactly.
devctl_check_lines() {
	name=$1
	shift
	file=$(devctl_image_path $name)
	if [ ! -f "$file" ]; then
		bbplain "devctl-image-checks: $name: missing"
		devctl_check_failed "$name is not in the image"
		return 0
	fi
	for line in "$@"; do
		if grep -Fqx "$line" "$file"; then
			bbplain "devctl-image-checks: $(basename $name): $line"
		else
			bbplain "devctl-image-checks: $(basename $name): no line $line"
			devctl_check_failed "$name has no line $line"
		fi
	done
}

# systemd-journald is the only log daemon. It reads the kernel log and
# /dev/log itself. BusyBox's klogd reads the kernel log too and sends every
# line to /dev/log, so each kernel line is in the journal twice, and syslogd
# keeps one more copy in /var/log/messages, in RAM (runbook 3.19).
# Both come from the package busybox-syslog, which packagegroup-core-boot
# installs unless VIRTUAL-RUNTIME_base-utils-syslog is empty
# (conf/distro/devctl.conf). "logger" is an applet of the busybox package
# itself and stays.
devctl_check_one_log_daemon() {
	for unit in busybox-syslog.service busybox-klogd.service; do
		if [ -e "$(devctl_image_path ${systemd_system_unitdir}/$unit)" ]; then
			bbplain "devctl-image-checks: $unit: in ${systemd_system_unitdir}"
			devctl_check_failed "$unit is in the image: journald already keeps the log, a second log daemon stores every line again"
		else
			bbplain "devctl-image-checks: $unit: not in the image"
		fi
	done
	for tool in syslogd klogd; do
		found=""
		for dir in ${bindir} ${sbindir}; do
			link=$(devctl_image_path_nofollow $dir/$tool)
			if [ -e "$link" ] || [ -L "$link" ]; then
				found="$found $dir/$tool"
			fi
		done
		if [ -n "$found" ]; then
			bbplain "devctl-image-checks: $tool:$found"
			devctl_check_failed "$tool is in the image, as$found: the package busybox-syslog is installed"
		else
			bbplain "devctl-image-checks: $tool: not in the image"
		fi
	done
}

# The kernel is in the root file system only inside /boot/fitImage. An
# uncompressed Image next to it is about 30 MB of nothing (kernel-base must
# not recommend kernel-image: recipes-kernel/linux/linux-mainline_%.bbappend).
devctl_check_no_plain_kernel() {
	boot=$(devctl_image_path /boot)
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
# prompt. Both are read where the links on the way lead inside the image
# (/etc/u-boot-initial-env is a link to the versioned file).
devctl_check_uboot_env_files() {
	config=$(devctl_image_path ${sysconfdir}/fw_env.config)
	defaults=$(devctl_image_path ${sysconfdir}/u-boot-initial-env)
	bbplain "devctl-image-checks: /etc/fw_env.config leads to $(devctl_image_name "$config"), /etc/u-boot-initial-env to $(devctl_image_name "$defaults")"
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

# The two Wi-Fi drivers. 8189fs (recipes-kernel/rtl8189fs) is the built-in
# adapter's, the access point; mt7601u, from the kernel, is the USB dongle's,
# the home connection. Each module is in the module tree, and depmod has
# listed it in modules.dep (modprobe finds a module and the modules it needs
# there). A modules-load.d file that systemd-modules-load reads names 8189fs;
# udev loads mt7601u when it sees the dongle. The dongle's firmware
# (linux-firmware-mt7601u) is where the driver asks for it, mt7601u.bin, as a
# file or as a link to one.
devctl_check_wifi_driver() {
	modules=$(devctl_image_path ${nonarch_base_libdir}/modules)
	for mod in 8189fs mt7601u; do
		# "|| true": BitBake runs shell functions with set -e, and these two
		# fail when there is nothing to find.
		found=$(find "$modules" -name $mod.ko -printf '%P ' 2>/dev/null || true)
		if [ -n "$found" ]; then
			bbplain "devctl-image-checks: $mod.ko in ${nonarch_base_libdir}/modules: $found"
		else
			bbplain "devctl-image-checks: $mod.ko in ${nonarch_base_libdir}/modules: none"
			devctl_check_failed "$mod.ko (Wi-Fi driver) is not in ${nonarch_base_libdir}/modules"
		fi
		dep=""
		for kdir in "$modules"/*; do
			f=$(devctl_image_path ${nonarch_base_libdir}/modules/$(basename "$kdir")/modules.dep)
			if [ -f "$f" ]; then
				dep="$dep$(grep -E "(^|/)$mod\.ko:" "$f" || true)"
			fi
		done
		if [ -n "$dep" ]; then
			bbplain "devctl-image-checks: modules.dep: $dep"
		else
			bbplain "devctl-image-checks: modules.dep: no line for $mod.ko"
			devctl_check_failed "modules.dep has no line for $mod.ko"
		fi
	done
	firmware=$(devctl_image_path ${nonarch_base_libdir}/firmware/mt7601u.bin)
	if [ -s "$firmware" ]; then
		bbplain "devctl-image-checks: ${nonarch_base_libdir}/firmware/mt7601u.bin: $(devctl_image_name "$firmware")"
	else
		bbplain "devctl-image-checks: ${nonarch_base_libdir}/firmware/mt7601u.bin: missing"
		devctl_check_failed "${nonarch_base_libdir}/firmware/mt7601u.bin (the Wi-Fi dongle's firmware) is missing or empty"
	fi
	autoload=""
	for dir in ${sysconfdir}/modules-load.d ${nonarch_libdir}/modules-load.d; do
		for conf in $(devctl_image_path $dir)/*.conf; do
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

# The built-in adapter's driver, 8189fs, gets two options.
#
# if2name=ap0: the driver makes two interfaces, and this is the second one's
# name, where the access point runs (30-ap0.network, wpa_supplicant-ap0.conf).
# Without it the name is the next free wlan<n>, which depends on whether the
# dongle's driver came first. The first interface is not used.
#
# rtw_drv_log_level=0: the driver prints at level 4 (information) unless told
# otherwise: on the board that was 6 of every 10 lines of a boot's journal, and its lines
# come out on the serial console while one works there (runbook 3.19). Its
# levels (include/rtw_debug.h): 0 none, 1 always, 2 errors, 3 warnings,
# 4 information, 5 debug; a level prints its own messages and those of every
# level below it. So 2 is not errors only: it keeps level 1, RTW_PRINT, which
# prints the connection (authentication, association, the EAPOL handshake,
# the keys, the station table) and, while the adapter has joined no network,
# "nolinked power save" a few times a minute. The driver prints with printk
# at the kernel's default level, 4, and the console shows every level below
# 7, so all of it came out on the serial console. A modprobe.d file, which
# kmod reads whoever loads the module, sets the module's parameter
# rtw_drv_log_level to 0: the driver prints nothing, not even its errors. To
# see its lines while working on Wi-Fi, write a level (4: information) to
# /sys/module/8189fs/parameters/rtw_drv_log_level on the running board; it
# holds until the next start.
#
# The check reads the modprobe.d files as kmod 34 does (libkmod/libkmod.c and
# libkmod/libkmod-config.c) and fails unless the last value of each option
# that kmod passes to 8189fs is the one above:
#   - kmod looks in /etc/modprobe.d, /run/modprobe.d,
#     /usr/local/lib/modprobe.d, ${nonarch_base_libdir}/modprobe.d (its
#     distconfdir) and /lib/modprobe.d, in that order, at the names that end
#     in .conf and do not start with "."; it follows a link and skips a
#     directory;
#   - a name in an earlier directory hides the same name in a later one: a
#     file in /etc replaces the image's file of that name;
#   - it reads the files in the order of their names (strcmp), whatever their
#     directory, and passes every "options 8189fs" line on in that order, so
#     a later value wins (the kernel treats "-" in a parameter name as "_");
#   - it reads a line as freadline_wrapped (shared/util.c) does: a "\" at the
#     end of a line joins the next line to it, and a "\" before any other
#     character stands for that character ("\\" for "\", "\_" for "_").
# A link to /dev/null is read as an empty file: it sets nothing and hides the
# files of its name (a link there in place of the image's 8189fs.conf leaves
# no line that sets the options). A name that leads to any other path that is
# no file in the image (a file only the board has) is a problem: what kmod
# reads there cannot be told here. Not looked at: the kernel command line
# (kmod adds 8189fs.<parameter>= from it last; it comes from the U-Boot
# environment) and files changed on the board in the /etc overlay.
devctl_check_wifi_driver_options() {
	seen=/
	conf_files=""
	for dir in ${sysconfdir}/modprobe.d /run/modprobe.d /usr/local/lib/modprobe.d ${nonarch_base_libdir}/modprobe.d /lib/modprobe.d; do
		hostdir=$(devctl_image_path $dir)
		[ -d "$hostdir" ] || continue
		for entry in "$hostdir"/*.conf; do
			# -L first: -e would follow a link on the build host.
			[ -L "$entry" ] || [ -e "$entry" ] || continue
			name=$(basename "$entry")
			case "$seen" in
			*/"$name"/*) continue ;;
			esac
			file=$(devctl_image_path "$dir/$name")
			if [ -d "$file" ]; then
				bbplain "devctl-image-checks: $dir/$name: a directory, which kmod skips"
				continue
			fi
			seen="$seen$name/"
			if [ -f "$file" ]; then
				# name/path: no file name holds a "/".
				conf_files="$conf_files$name/$file
"
			elif [ "$(devctl_image_name "$file")" = /dev/null ]; then
				bbplain "devctl-image-checks: $dir/$name: a link to /dev/null, read as empty"
			else
				devctl_check_failed "$dir/$name leads to $(devctl_image_name "$file"), which is no file in the image: kmod reads that and no other file named $name, and what it holds cannot be told here"
			fi
		done
	done
	result=$(printf '%s' "$conf_files" | LC_ALL=C sort -t/ -k1,1 | cut -d/ -f2- | awk -v root="${IMAGE_ROOTFS}" '
		{
			file = $0
			name = substr(file, length(root) + 1)
			files = files fsep name
			fsep = " "
			n = 0
			while ((getline raw < file) > 0) {
				n++
				start = n
				line = ""
				while (1) {
					more = 0
					len = length(raw)
					for (j = 1; j <= len; j++) {
						c = substr(raw, j, 1)
						if (c == "\\") {
							if (j == len) {
								more = 1
								break
							}
							j++
							c = substr(raw, j, 1)
						}
						line = line c
					}
					if (!more || (getline raw < file) <= 0)
						break
					n++
				}
				if (line == "" || substr(line, 1, 1) == "#")
					continue
				sub(/^[ \t]+/, "", line)
				k = split(line, w, /[ \t]+/)
				mod = w[2]
				gsub(/-/, "_", mod)
				if (w[1] != "options" || mod != "8189fs")
					continue
				shown = shown lsep name ":" start ": " line
				lsep = "; "
				for (i = 3; i <= k; i++) {
					p = w[i]
					gsub(/"/, "", p)
					eq = index(p, "=")
					pname = eq ? substr(p, 1, eq - 1) : p
					gsub(/-/, "_", pname)
					last[pname] = eq ? substr(p, eq + 1) : ""
					where[pname] = name ":" start
				}
			}
			close(file)
		}
		END {
			print "files " files
			print "shown " shown
			for (pname in where)
				print "last " pname "=" last[pname] " " where[pname]
		}
	')
	files=$(printf '%s\n' "$result" | sed -n 's/^files //p')
	shown=$(printf '%s\n' "$result" | sed -n 's/^shown //p')
	bbplain "devctl-image-checks: modprobe.d files kmod reads, in its order: ${files:-none}"
	bbplain "devctl-image-checks: options lines for 8189fs in them: ${shown:-none}"
	for want in rtw_drv_log_level=0 if2name=ap0; do
		option=${want%%=*}
		case $option in
		rtw_drv_log_level) why="the Wi-Fi driver must print nothing (0); at 1 and above its connection messages come out on the serial console" ;;
		*) why="the access point's interface must be named ap0, whatever order the Wi-Fi drivers start in" ;;
		esac
		last=$(printf '%s\n' "$result" | sed -n "s/^last $option=//p")
		if [ -z "$last" ]; then
			bbplain "devctl-image-checks: $option for 8189fs: not set"
			devctl_check_failed "no options line for 8189fs in the modprobe.d files kmod reads sets $option: $why"
			continue
		fi
		value=${last%% *}
		where=${last#* }
		bbplain "devctl-image-checks: $option that kmod passes to 8189fs: '$value', set last in $where"
		if [ "$value" != "${want#*=}" ]; then
			devctl_check_failed "kmod passes $option=$value to 8189fs, set last in $where: $why"
		fi
	done
}

# cfg80211 (a module: recipes-kernel/linux/files/devctl.cfg) loads the
# regulatory database and its signature from the firmware directory when it
# loads. The kernel reads them as /lib/firmware/<name>, which must lead to the
# installed file inside the image.
devctl_check_regulatory_db() {
	for name in regulatory.db regulatory.db.p7s; do
		f=$(devctl_image_path_nofollow ${nonarch_base_libdir}/firmware/$name)
		if [ -f "$f" ] && [ ! -L "$f" ]; then
			bbplain "devctl-image-checks: ${nonarch_base_libdir}/firmware/$name: regular file, $(stat -c %s "$f") bytes"
			if [ ! "$(devctl_image_path /lib/firmware/$name)" -ef "$f" ]; then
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
	f=$(devctl_image_path_nofollow ${sysconfdir}/default/dropbear)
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
	dropin=$(devctl_image_path_nofollow ${systemd_system_unitdir}/dropbear.socket.d/10-devctl-require-data.conf)
	if [ -f "$dropin" ] && [ ! -L "$dropin" ] && grep -qx 'ConditionPathIsMountPoint=/data' "$dropin"; then
		bbplain "devctl-image-checks: dropbear.socket.d/10-devctl-require-data.conf: has ConditionPathIsMountPoint=/data"
	else
		bbplain "devctl-image-checks: dropbear.socket.d/10-devctl-require-data.conf: missing or without ConditionPathIsMountPoint=/data"
		devctl_check_failed "${systemd_system_unitdir}/dropbear.socket.d/10-devctl-require-data.conf is missing or lacks ConditionPathIsMountPoint=/data: Dropbear would run in a degraded boot"
	fi
	socket=$(devctl_image_path_nofollow ${sysconfdir}/systemd/system/sockets.target.wants/dropbear.socket)
	if [ -L "$socket" ]; then
		bbplain "devctl-image-checks: dropbear.socket: enabled (link to $(readlink "$socket"))"
	else
		bbplain "devctl-image-checks: dropbear.socket: not enabled"
		devctl_check_failed "dropbear.socket is not enabled in sockets.target.wants"
	fi
}

# The claim (devctl-ssh-bootstrap): the script and the login hook that starts
# it are installed and executable, and so are the two Dropbear tools it runs
# (symbolic links to dropbearmulti).
devctl_check_ssh_claim() {
	for f in ${sbindir}/dropbearkey ${sbindir}/dropbearconvert; do
		p=$(devctl_image_path $f)
		if [ -f "$p" ] && [ -x "$p" ]; then
			bbplain "devctl-image-checks: $f: executable file $(devctl_image_name "$p")"
		else
			bbplain "devctl-image-checks: $f: missing or not executable"
			devctl_check_failed "$f is missing or not executable: the claim cannot generate a key"
		fi
	done
	for f in ${libexecdir}/devctl-ssh-bootstrap/claim ${sysconfdir}/profile.d/devctl-ssh-claim.sh; do
		p=$(devctl_image_path $f)
		if [ -f "$p" ] && [ -x "$p" ]; then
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
	dir=${systemd_system_unitdir}/root.mount.d
	# The last DirectoryMode= line of the drop-ins, in name order, counts.
	mode=""
	for conf in $(devctl_image_path $dir)/*.conf; do
		f=$(devctl_image_path $dir/$(basename "$conf"))
		if [ -f "$f" ]; then
			line=$(grep -x 'DirectoryMode=.*' "$f" | tail -n 1 || true)
			if [ -n "$line" ]; then
				mode=$line
			fi
		fi
	done
	if [ -n "$mode" ]; then
		bbplain "devctl-image-checks: root.mount.d: $mode"
	else
		bbplain "devctl-image-checks: root.mount.d: no DirectoryMode= line"
	fi
	if [ "$mode" != "DirectoryMode=0700" ]; then
		devctl_check_failed "root.mount.d does not set DirectoryMode=0700: /root would be 0755 on a normal boot"
	fi
}

# The network configuration (recipes-connectivity/devctl-network) and the
# programs it drives. Ethernet; home0, the USB dongle, which joins the home
# network; ap0, the second interface of the built-in adapter, which is the
# board's own access point. For these: the .network files and the .link file
# that names the dongle, resolved listening on the address ap0 has, the two
# wpa_supplicant configurations and what starts their services (the functions
# below), systemd-networkd, systemd-resolved and systemd-timesyncd (the clock)
# enabled, wpa_supplicant and iw installed.
#
# wpa_supplicant@wlan0.service, which older images join the home network with,
# is masked: a link to it left in the board's /etc overlay would otherwise
# start it here, and the built-in adapter would leave the access point's
# channel for the router's. And nothing else may configure or wait for the
# kernel's own names, wlan0 and wlan1: the built-in adapter's first interface
# is not used, and the dongle never keeps such a name.
devctl_check_network() {
	net=${sysconfdir}/systemd/network
	if [ -f "$(devctl_image_path $net/10-ethernet.network)" ]; then
		bbplain "devctl-image-checks: $net/10-ethernet.network: present"
	else
		bbplain "devctl-image-checks: $net/10-ethernet.network: missing"
		devctl_check_failed "$net/10-ethernet.network is missing"
	fi
	devctl_check_lines $net/10-home0.link "Driver=mt7601u" "Name=home0"
	devctl_check_lines $net/25-home0.network "Name=home0" "RequiredForOnline=routable" "DHCP=yes" "RouteMetric=20"
	devctl_check_lines $net/30-ap0.network "Name=ap0" "RequiredForOnline=no" "Address=192.168.77.1/24" \
		"DHCPServer=yes" "IPMasquerade=ipv4" "LinkLocalAddressing=no" "IPv6AcceptRA=no" \
		"PoolOffset=100" "PoolSize=100" "DNS=_server_address" "PersistLeases=no"
	address=""
	if [ -f "$(devctl_image_path $net/30-ap0.network)" ]; then
		address=$(sed -n 's,^Address=\([0-9.]*\)/.*,\1,p' "$(devctl_image_path $net/30-ap0.network)")
	fi
	devctl_check_lines ${nonarch_libdir}/systemd/resolved.conf.d/10-devctl-ap0.conf "DNSStubListenerExtra=${address:-<no address in 30-ap0.network>}"
	devctl_check_lines ${systemd_system_unitdir}/wpa_supplicant@.service.d/10-devctl-interface.conf "BindsTo=sys-subsystem-net-devices-%i.device"
	for interface in home0 ap0; do
		devctl_check_wpa_config $interface
		devctl_check_started_by_interface $interface
	done
	devctl_check_lines ${sysconfdir}/wpa_supplicant/wpa_supplicant-ap0.conf "    mode=2" "    frequency=2412" \
		"    key_mgmt=WPA-PSK" "    proto=RSN" "    pairwise=CCMP" "    group=CCMP" "    wps_disabled=1"
	link=$(devctl_image_path_nofollow ${sysconfdir}/systemd/system/wpa_supplicant@wlan0.service)
	target=none
	if [ -L "$link" ]; then
		target=$(readlink "$link")
	fi
	bbplain "devctl-image-checks: wpa_supplicant@wlan0.service: symbolic link in ${sysconfdir}/systemd/system to: $target"
	if [ "$target" != /dev/null ]; then
		devctl_check_failed "wpa_supplicant@wlan0.service is not masked (a link to /dev/null in ${sysconfdir}/systemd/system): a link left in the board's /etc overlay would start it, and the built-in adapter would join the home network"
	fi
	for unit in systemd-networkd.service systemd-resolved.service systemd-timesyncd.service; do
		devctl_check_enabled $unit
	done
	for tool in wpa_supplicant iw; do
		devctl_check_tool $tool
	done
	named=$(grep -rIlE '^[^#]*wlan[01]' $(devctl_image_path ${sysconfdir}/systemd) $(devctl_image_path ${nonarch_libdir}/systemd/network) $(devctl_image_path ${nonarch_libdir}/systemd/system) $(devctl_image_path ${nonarch_libdir}/systemd/system.conf.d) $(devctl_image_path ${nonarch_libdir}/systemd/resolved.conf.d) 2>/dev/null || true)
	if [ -n "$named" ]; then
		bbplain "devctl-image-checks: files naming wlan0 or wlan1: $(echo $named)"
		devctl_check_failed "wlan0 or wlan1 is named in $(echo $named): only home0 and ap0 are configured and nothing may wait for the kernel's own names"
	else
		bbplain "devctl-image-checks: files naming wlan0 or wlan1: none"
	fi
}

# devctl_check_wpa_config <interface>: its wpa_supplicant configuration is a
# regular file, 0600 (it holds a passphrase; nothing of its content is
# printed). When it holds the placeholder network CHANGE_ME, that network is
# turned off by a line disabled=1: home0 would join any access point with that
# name and passphrase, and ap0 would be one.
devctl_check_wpa_config() {
	name=wpa_supplicant-$1.conf
	conf=$(devctl_image_path_nofollow ${sysconfdir}/wpa_supplicant/$name)
	if [ ! -f "$conf" ] || [ -L "$conf" ]; then
		bbplain "devctl-image-checks: $name: missing or not a regular file"
		devctl_check_failed "${sysconfdir}/wpa_supplicant/$name is missing or not a regular file"
		return 0
	fi
	mode=$(stat -c %a "$conf")
	bbplain "devctl-image-checks: $name: regular file, mode $mode"
	if [ "$mode" != 600 ]; then
		devctl_check_failed "$name has mode $mode, not 600: it holds a Wi-Fi passphrase"
	fi
	if ! grep -q 'CHANGE_ME' "$conf"; then
		bbplain "devctl-image-checks: $name: no placeholder network CHANGE_ME"
	elif grep -Eq '^[[:space:]]*disabled=1[[:space:]]*$' "$conf"; then
		bbplain "devctl-image-checks: $name: placeholder network CHANGE_ME, turned off (disabled=1)"
	else
		bbplain "devctl-image-checks: $name: placeholder network CHANGE_ME, no line disabled=1"
		devctl_check_failed "$name holds the placeholder network CHANGE_ME without a line disabled=1: the board would join, or be, an access point whose passphrase anyone knows"
	fi
}

# devctl_check_started_by_interface <interface>: wpa_supplicant@<interface> is
# started by the interface's device unit (a link in its .wants directory in
# ${systemd_system_unitdir}) and by nothing else: from multi-user.target, a
# missing dongle would hold up every start for 90 seconds.
devctl_check_started_by_interface() {
	unit=wpa_supplicant@$1.service
	wants=sys-subsystem-net-devices-$1.device.wants
	link=$(devctl_image_path_nofollow ${systemd_system_unitdir}/$wants/$unit)
	target=none
	if [ -L "$link" ]; then
		target=$(readlink "$link")
	fi
	bbplain "devctl-image-checks: $wants/$unit: symbolic link to: $target"
	if [ "$target" != ../wpa_supplicant@.service ] || [ ! -f "$(devctl_image_path ${systemd_system_unitdir}/$wants/$unit)" ]; then
		devctl_check_failed "$unit is not started by its interface: ${systemd_system_unitdir}/$wants/$unit is not a link to ../wpa_supplicant@.service"
	fi
	others=""
	for dir in ${sysconfdir}/systemd/system ${systemd_system_unitdir}; do
		for link in $(devctl_image_path $dir)/*.wants/$unit $(devctl_image_path $dir)/*.requires/$unit; do
			if [ -L "$link" ] || [ -e "$link" ]; then
				by=$(basename "$(dirname "$link")")
				[ "$by" = "$wants" ] || others="$others $dir/$by"
			fi
		done
	done
	bbplain "devctl-image-checks: $unit: also started by:${others:- nothing}"
	if [ -n "$others" ]; then
		devctl_check_failed "$unit is also started by$others: without the interface, that waits 90 seconds for it"
	fi
}

# The clock module: the kernel sets the time from it (asserted in the kernel
# recipe); clock-check says in the boot log whether it did. The unit runs
# before systemd-timesyncd, so that the line shows what the module held at
# startup, not the time NTP wrote into it.
devctl_check_clock() {
	p=$(devctl_image_path ${libexecdir}/devctl/clock-check)
	if [ -f "$p" ] && [ -x "$p" ]; then
		bbplain "devctl-image-checks: ${libexecdir}/devctl/clock-check: executable file"
	else
		bbplain "devctl-image-checks: ${libexecdir}/devctl/clock-check: missing or not executable"
		devctl_check_failed "${libexecdir}/devctl/clock-check is missing or not executable"
	fi
	unit=$(devctl_image_path ${systemd_system_unitdir}/devctl-clock-check.service)
	if [ -f "$unit" ]; then
		for line in "ExecStart=${libexecdir}/devctl/clock-check" "Type=oneshot" "Before=systemd-timesyncd.service"; do
			if grep -qx "$line" "$unit"; then
				bbplain "devctl-image-checks: devctl-clock-check.service: $line"
			else
				bbplain "devctl-image-checks: devctl-clock-check.service: no line $line"
				devctl_check_failed "devctl-clock-check.service has no line $line"
			fi
		done
	fi
	devctl_check_enabled devctl-clock-check.service
	for tool in cat date; do
		devctl_check_tool $tool
	done
}

# devctl_check_wpa_umask <interface>: wpa_supplicant writes
# wpa_supplicant-<interface>.conf, which holds a Wi-Fi passphrase, whenever the configuration is saved (wpa_cli save_config; the
# file has update_config=1): as a new file, <file>.tmp, renamed over the old
# one, with no mode of its own (wpa_config_write in
# wpa_supplicant/config_file.c, 2.11: only Android sets one). The file gets
# the mode the service's umask leaves: 0644 with systemd's default
# UMask=0022, readable by every user (seen on the board after runbook 4.12).
# So wpa_supplicant@<interface>.service must run with a UMask= that clears every
# group and other bit (one ending in 77). Found as systemd finds it: the unit
# file is the first of the instance's and then the template's name in
# ${sysconfdir}/systemd/system and then ${systemd_system_unitdir}; then come
# the drop-ins (*.conf) of <instance>.service.d, <template>.service.d and
# service.d in both places, a name in ${sysconfdir}/systemd/system hiding the
# same name further down (one that is no file, such as a link to /dev/null,
# hides it and sets nothing), read in file-name order. The last UMask= of a
# [Service] section counts; an empty one means the default again.
devctl_check_wpa_umask() {
	unit=wpa_supplicant@$1.service
	value=""
	where="systemd's default"
	unitfile=""
	for name in $unit wpa_supplicant@.service; do
		for dir in ${sysconfdir}/systemd/system ${systemd_system_unitdir}; do
			f=$(devctl_image_path $dir/$name)
			if [ -z "$unitfile" ] && [ -f "$f" ]; then
				unitfile=$dir/$name
			fi
		done
	done
	seen=/
	list=""
	for dir in ${sysconfdir}/systemd/system ${systemd_system_unitdir}; do
		for sub in $unit.d wpa_supplicant@.service.d service.d; do
			for conf in $(devctl_image_path $dir/$sub)/*.conf; do
				if [ ! -e "$conf" ] && [ ! -L "$conf" ]; then
					continue
				fi
				base=$(basename "$conf")
				case $seen in
				*/"$base"/*)
					continue
					;;
				esac
				seen="$seen$base/"
				list="$list $base/$dir/$sub/$base"
			done
		done
	done
	files=""
	for path in $unitfile $(for e in $list; do echo "$e"; done | LC_ALL=C sort -t/ -k1,1 | cut -d/ -f2-); do
		f=$(devctl_image_path $path)
		if [ ! -f "$f" ]; then
			files="$files $path(no file)"
			continue
		fi
		files="$files $path"
		line=$(awk '
			/^[[:space:]]*\[/ { section = $0; gsub(/[[:space:]]/, "", section); next }
			section == "[Service]" && /^[[:space:]]*UMask[[:space:]]*=/ {
				v = $0
				sub(/^[^=]*=[[:space:]]*/, "", v)
				sub(/[[:space:]]*$/, "", v)
				last = "UMask=" v
			}
			END { if (last != "") print last }
		' "$f")
		if [ -n "$line" ]; then
			value=$(expr "$line" : 'UMask=\(.*\)' || true)
			if [ -n "$value" ]; then
				where="set last in $path"
			else
				where="systemd's default, reset to it in $path"
			fi
		fi
	done
	bbplain "devctl-image-checks: $unit: unit file and drop-ins read:${files:- none}"
	if [ -z "$value" ]; then
		value=0022
	fi
	bbplain "devctl-image-checks: $unit: UMask=$value ($where)"
	if ! expr "$value" : '[0-7]*77$' >/dev/null; then
		devctl_check_failed "$unit runs with UMask=$value ($where), which leaves group or other bits: a configuration saved with wpa_cli save_config (wpa_supplicant-$1.conf, which holds a Wi-Fi passphrase) is written readable by other users; the service needs UMask=0077 (a drop-in for wpa_supplicant@.service)"
	fi
}

# systemd-networkd-persistent-storage.service tells networkd that
# /var/lib/systemd/network keeps its content over a restart. In this image
# /var/lib is in the RAM-backed /var/volatile (volatile-binds), so networkd
# has no such directory. The unit also runs before /var/lib is made writable:
# left on, it fails at every boot on the read-only root with status
# 238/STATE_DIRECTORY (runbook 2.7), and "systemctl --failed" lists it. So the
# unit is masked: a link to /dev/null in ${sysconfdir}/systemd/system. The
# link is only read, never followed.
devctl_check_networkd_storage() {
	unit=systemd-networkd-persistent-storage.service
	link=$(devctl_image_path_nofollow ${sysconfdir}/systemd/system/$unit)
	if [ -L "$link" ]; then
		target=$(readlink "$link")
		bbplain "devctl-image-checks: $unit: symbolic link to $target"
		if [ "$target" != /dev/null ]; then
			devctl_check_failed "$unit in ${sysconfdir}/systemd/system links to $target, not to /dev/null: the unit is not masked"
		fi
	else
		bbplain "devctl-image-checks: $unit: no symbolic link in ${sysconfdir}/systemd/system"
		devctl_check_failed "$unit is not masked: it runs while /var/lib is read-only and fails at every boot"
	fi
}

# devctl_check_enabled <unit>: the unit is enabled, that is a link named like
# it in some <target>.wants directory of ${sysconfdir}/systemd/system, and the
# unit file exists in the image (${systemd_system_unitdir}; for an instance
# such as wpa_supplicant@wlan0.service, the template wpa_supplicant@.service).
# A link without a unit file, or a link that leads to another name, does not
# count. The link target is only read, never followed.
devctl_check_enabled() {
	unitfile=$(echo "$1" | sed 's/@[^.]*\./@./')
	if [ ! -f "$(devctl_image_path ${systemd_system_unitdir}/$unitfile)" ] && [ ! -f "$(devctl_image_path ${sysconfdir}/systemd/system/$unitfile)" ]; then
		bbplain "devctl-image-checks: $1: unit file $unitfile missing"
		devctl_check_failed "$1: the unit file $unitfile is not in ${systemd_system_unitdir}"
		return 0
	fi
	links=""
	for l in $(find $(devctl_image_path ${sysconfdir}/systemd/system) -name "$1" -type l 2>/dev/null || true); do
		if [ "$(basename "$(readlink "$l")")" = "$unitfile" ]; then
			links="$links $(basename "$(dirname "$l")")"
		fi
	done
	if [ -n "$links" ]; then
		bbplain "devctl-image-checks: $1: enabled in$links"
	else
		bbplain "devctl-image-checks: $1: not enabled"
		devctl_check_failed "$1 is not enabled (no link to $unitfile under ${sysconfdir}/systemd/system)"
	fi
}

# devctl_check_tool <name>: a program of that name is in the image's command
# directories (/bin and /sbin are links to them in this usrmerge image) and
# leads, inside the image, to an executable file: a file of a package, or the
# program a link leads to (a BusyBox applet such as /usr/bin/awk is a link to
# /usr/bin/busybox.nosuid; util-linux's and kmod's programs are links to the
# alternative chosen).
devctl_check_tool() {
	found=""
	for dir in ${bindir} ${sbindir}; do
		p=$(devctl_image_path $dir/$1)
		if [ -f "$p" ] && [ -x "$p" ]; then
			if [ -L "$(devctl_image_path_nofollow $dir/$1)" ]; then
				found="$found $dir/$1 (-> $(devctl_image_name "$p"))"
			else
				found="$found $dir/$1"
			fi
		fi
	done
	if [ -n "$found" ]; then
		bbplain "devctl-image-checks: program $1:$found"
	else
		bbplain "devctl-image-checks: program $1: not found"
		devctl_check_failed "program $1 is not in the image"
	fi
}

# The administration tools (recipes-core/images/devices-controller-image.bb):
# tmux, curl, rsync and nano are installed, and BusyBox is built without vi
# (recipes-core/busybox), so nano is the editor. No vi in the command
# directories, and none in BusyBox's lists of the links it makes
# (${sysconfdir}/busybox.links.*, written from its configuration): a vi
# applet left in the binary but not linked would still run as "busybox vi".
# nano and tmux find the terminal they draw on in the terminal database
# (ncurses, ${sysconfdir}/terminfo and ${datadir}/terminfo, by the name's
# first letter): it has the entries of the terminals that reach the board,
# vt220 (the serial console: systemd 259 gives a serial getty the name the
# terminal reports only when ${datadir}/terminfo has that entry, and vt220
# otherwise), xterm-256color (SSH from a PC's terminal) and screen (what tmux
# sets inside it: its configure script tries better names by running a
# program, which a cross build cannot, and keeps screen). A terminal whose
# own name the database lacks (kitty's xterm-kitty) gets xterm-256color in a
# login shell (${sysconfdir}/profile.d/devctl-term.sh, run here as a login
# shell runs it, against the image's database); BusyBox's vi, which needed
# no database, is not there to fall back on. curl checks HTTPS servers
# against the CA bundle it was built to read, made when the image is built.
# tmux does not start without a UTF-8 locale (tmux.c, 3.6a: it tries
# en_US.UTF-8, then C.UTF-8, then the one the environment names, and stops
# with "need UTF-8 locale"): one of the two is in the image. The image
# build packs the image's locales into ${libdir}/locale/locale-archive,
# which holds their names (as localedef writes them: en_US.utf8).
# The editor: /etc/profile (base-files) reads the files of
# ${sysconfdir}/profile.d in name order and then sets EDITOR=vi if EDITOR
# is still empty; tmux takes VISUAL, then EDITOR, as its editor and uses
# vi's keys when the name holds "vi". The last assignment of each in those
# files is nano.
devctl_check_admin_tools() {
	for tool in tmux curl rsync nano; do
		devctl_check_tool $tool
	done
	vi=""
	for dir in ${bindir} ${sbindir}; do
		p=$(devctl_image_path_nofollow $dir/vi)
		if [ -e "$p" ] || [ -L "$p" ]; then
			vi="$vi $dir/vi"
		fi
	done
	for list in $(devctl_image_path ${sysconfdir})/busybox.links.*; do
		if [ -f "$list" ]; then
			if grep -q '/vi$' "$list"; then
				vi="$vi ${sysconfdir}/$(basename "$list")"
			fi
		fi
	done
	if [ -n "$vi" ]; then
		bbplain "devctl-image-checks: vi:$vi"
		devctl_check_failed "vi is in the image ($(echo $vi)): BusyBox must be built without it, and nano is the editor"
	else
		bbplain "devctl-image-checks: vi: none (no program, not in BusyBox's link lists)"
	fi
	for term in vt220 xterm-256color screen; do
		letter=$(expr "$term" : '\(.\)')
		entry=""
		for dir in ${sysconfdir}/terminfo ${datadir}/terminfo; do
			p=$(devctl_image_path $dir/$letter/$term)
			if [ -z "$entry" ] && [ -f "$p" ] && [ -s "$p" ]; then
				entry=$dir/$letter/$term
			fi
		done
		if [ -n "$entry" ]; then
			bbplain "devctl-image-checks: terminfo $term: $entry"
		else
			bbplain "devctl-image-checks: terminfo $term: missing"
			devctl_check_failed "the terminal database has no entry $term: nano and tmux do not start on that terminal"
		fi
	done
	locale=""
	archive=$(devctl_image_path ${libdir}/locale/locale-archive)
	for name in en_US.utf8 en_US.UTF-8 C.utf8 C.UTF-8; do
		if [ -z "$locale" ] && [ -f "$archive" ] && grep -a -q -F "$name" "$archive"; then
			locale="$name in ${libdir}/locale/locale-archive"
		fi
		if [ -z "$locale" ] && [ -d "$(devctl_image_path ${libdir}/locale/$name)" ]; then
			locale="${libdir}/locale/$name"
		fi
	done
	if [ -n "$locale" ]; then
		bbplain "devctl-image-checks: UTF-8 locale for tmux: $locale"
	else
		bbplain "devctl-image-checks: UTF-8 locale for tmux: none (no en_US.UTF-8, no C.UTF-8)"
		devctl_check_failed "the image has neither en_US.UTF-8 nor C.UTF-8: tmux stops at start with \"need UTF-8 locale\""
	fi
	for var in EDITOR VISUAL; do
		value=""
		where=""
		for conf in $(devctl_image_path ${sysconfdir}/profile.d)/*.sh; do
			if [ -f "$conf" ]; then
				line=$(grep -E "^[[:space:]]*(export[[:space:]]+)?$var=" "$conf" | tail -n 1 || true)
				if [ -n "$line" ]; then
					value=$(printf '%s\n' "${line#*=}" | sed "s/^[\"']//; s/[\"'][[:space:]]*\$//; s/[[:space:]]*\$//")
					where=${sysconfdir}/profile.d/$(basename "$conf")
				fi
			fi
		done
		if [ -n "$where" ]; then
			bbplain "devctl-image-checks: $var=$value, set last in $where"
		else
			bbplain "devctl-image-checks: $var: not set in ${sysconfdir}/profile.d"
		fi
		if [ "$value" != nano ]; then
			devctl_check_failed "${sysconfdir}/profile.d does not set $var=nano: a login shell gets EDITOR=vi from /etc/profile, and the image has no vi"
		fi
	done
	term_script=${sysconfdir}/profile.d/devctl-term.sh
	p=$(devctl_image_path $term_script)
	if [ -f "$p" ]; then
		dirs="$(devctl_image_path ${sysconfdir}/terminfo) $(devctl_image_path ${datadir}/terminfo)"
		for pair in devctl-no-such-terminal:xterm-256color vt220:vt220 xterm-256color:xterm-256color; do
			given=${pair%%:*}
			want=${pair#*:}
			got=$(env -i PATH="$PATH" HOME=/nonexistent DEVCTL_TERMINFO_DIRS="$dirs" TERM="$given" sh -c '. "$1"; printf "%s" "$TERM"' sh "$p" 2>&1 || true)
			bbplain "devctl-image-checks: login shell with TERM=$given: TERM=$got"
			if [ "$got" != "$want" ]; then
				devctl_check_failed "a login shell with TERM=$given gets TERM=$got, not $want ($term_script)"
			fi
		done
	else
		bbplain "devctl-image-checks: $term_script: missing"
		devctl_check_failed "$term_script is missing: on a terminal whose name the terminal database lacks (kitty's xterm-kitty), nano and tmux do not start"
	fi
	bundle=${sysconfdir}/ssl/certs/ca-certificates.crt
	p=$(devctl_image_path $bundle)
	if [ -f "$p" ] && [ -s "$p" ]; then
		bbplain "devctl-image-checks: $bundle: $(grep -c 'BEGIN CERTIFICATE' "$p") certificates"
	else
		bbplain "devctl-image-checks: $bundle: missing or empty"
		devctl_check_failed "$bundle is missing or empty: curl cannot check an HTTPS server"
	fi
}

# The hostname (recipes-connectivity/devctl-mdns): the image ships no
# /etc/hostname, or the file would win over the name made from the MAC address
# (/etc is an overlay, and the script only acts when the file is empty or
# missing). The script, its unit and the programs the script runs are there;
# the unit is enabled, is ordered before Avahi (which announces the name) and
# before networkd (whose DHCP requests carry it; networkd starts after
# network-pre.target), and has no default dependencies, which would put it
# after sysinit.target.
devctl_check_hostname() {
	hn=$(devctl_image_path_nofollow ${sysconfdir}/hostname)
	if [ -e "$hn" ] || [ -L "$hn" ]; then
		bbplain "devctl-image-checks: ${sysconfdir}/hostname: present ($(if [ -L "$hn" ]; then echo "symbolic link to $(readlink "$hn")"; else echo "$(cat "$hn" 2>/dev/null || true)"; fi))"
		devctl_check_failed "${sysconfdir}/hostname is in the image: the device would never get its MAC-derived name (hostname = \"\" in base-files_%.bbappend)"
	else
		bbplain "devctl-image-checks: ${sysconfdir}/hostname: absent"
	fi
	script=${libexecdir}/devctl-mdns/set-hostname
	p=$(devctl_image_path $script)
	if [ -f "$p" ] && [ -x "$p" ]; then
		bbplain "devctl-image-checks: $script: executable file"
	else
		bbplain "devctl-image-checks: $script: missing or not executable"
		devctl_check_failed "$script is missing or not executable"
	fi
	for tool in hostname tr cat; do
		devctl_check_tool $tool
	done
	unit=$(devctl_image_path ${systemd_system_unitdir}/devctl-mdns-hostname.service)
	if [ -f "$unit" ]; then
		bbplain "devctl-image-checks: devctl-mdns-hostname.service: $(grep -E '^(DefaultDependencies|After|Before|Wants|ExecStart)=' "$unit" | tr '\n' ';')"
		for pattern in '^DefaultDependencies=no$' '^Before=(.* )?network-pre\.target( |$)' '^Before=(.* )?systemd-networkd\.service( |$)' '^Before=(.* )?avahi-daemon\.service( |$)' '^Wants=network-pre\.target$'; do
			if ! grep -qE "$pattern" "$unit"; then
				devctl_check_failed "devctl-mdns-hostname.service has no line matching $pattern"
			fi
		done
		if ! grep -qxF "ExecStart=$script" "$unit"; then
			devctl_check_failed "devctl-mdns-hostname.service does not run $script"
		fi
	else
		bbplain "devctl-image-checks: devctl-mdns-hostname.service: missing"
		devctl_check_failed "${systemd_system_unitdir}/devctl-mdns-hostname.service is missing"
	fi
	devctl_check_enabled devctl-mdns-hostname.service
}

# Avahi, the one mDNS responder: its unit is in the image and enabled, and
# every service file it will publish is valid against its own DTD (a file that
# is not is silently ignored by avahi-daemon). The advertisement of the SSH
# service must be among them. xmllint comes from libxml2-native in the image
# recipe's DEPENDS.
devctl_check_avahi() {
	unit=$(devctl_image_path ${systemd_system_unitdir}/avahi-daemon.service)
	if [ -f "$unit" ]; then
		bbplain "devctl-image-checks: avahi-daemon.service: $(grep -E '^(After|Before|Wants|Requires)=' "$unit" | tr '\n' ';')"
	else
		bbplain "devctl-image-checks: avahi-daemon.service: missing"
		devctl_check_failed "${systemd_system_unitdir}/avahi-daemon.service is missing"
	fi
	devctl_check_enabled avahi-daemon.service
	dtd=$(devctl_image_path ${datadir}/avahi/avahi-service.dtd)
	svc=$(devctl_image_path ${sysconfdir}/avahi/services)
	if [ ! -f "$dtd" ]; then
		bbplain "devctl-image-checks: avahi-service.dtd: missing"
		devctl_check_failed "${datadir}/avahi/avahi-service.dtd is missing"
		return 0
	fi
	if ! command -v xmllint >/dev/null 2>&1; then
		devctl_check_failed "xmllint is not available (libxml2-native in the image recipe's DEPENDS): the Avahi service files cannot be validated"
		return 0
	fi
	if [ ! -f "$(devctl_image_path ${sysconfdir}/avahi/services/devctl-ssh.service)" ]; then
		bbplain "devctl-image-checks: ${sysconfdir}/avahi/services/devctl-ssh.service: missing"
		devctl_check_failed "${sysconfdir}/avahi/services/devctl-ssh.service (the SSH advertisement) is missing"
	fi
	others=$(find "$svc" -mindepth 1 -maxdepth 1 ! -name devctl-ssh.service -printf '%f ' 2>/dev/null || true)
	if [ -n "$others" ]; then
		bbplain "devctl-image-checks: ${sysconfdir}/avahi/services also holds: $others"
		devctl_check_failed "${sysconfdir}/avahi/services holds more than devctl-ssh.service ($others): only the SSH service is advertised"
	fi
	for entry in "$svc"/*.service; do
		f=$(devctl_image_path ${sysconfdir}/avahi/services/$(basename "$entry"))
		[ -f "$f" ] || continue
		if out=$(xmllint --noout --dtdvalid "$dtd" "$f" 2>&1); then
			bbplain "devctl-image-checks: ${sysconfdir}/avahi/services/$(basename "$f"): valid against avahi-service.dtd"
		else
			bbplain "devctl-image-checks: ${sysconfdir}/avahi/services/$(basename "$f"): invalid: $out"
			devctl_check_failed "${sysconfdir}/avahi/services/$(basename "$f") is not valid against avahi-service.dtd: $out"
		fi
	done
}

# Exactly one mDNS responder: Avahi. systemd-resolved can also answer mDNS (and
# LLMNR) on a link, and two responders for <name>.local conflict. It does so
# only when its build default is on (-Ddefault-mdns, which oe-core's systemd
# recipe sets to no when the zeroconf distro feature is on) or when
# MulticastDNS= is set to yes or resolve, globally in resolved.conf or per
# link in a .network file. Checked: the distro feature, and no such setting in
# the configuration the image ships.
devctl_check_one_mdns_responder() {
	zeroconf="${@bb.utils.contains('DISTRO_FEATURES', 'zeroconf', 'on', 'off', d)}"
	bbplain "devctl-image-checks: distro feature zeroconf (systemd -Ddefault-mdns=no -Ddefault-llmnr=no): $zeroconf"
	if [ "$zeroconf" != on ]; then
		devctl_check_failed "the zeroconf distro feature is off: systemd-resolved would answer mDNS itself, next to Avahi"
	fi
	settings=$(grep -rIiE --include='*.network' --include='*.conf' --include='*.link' --include='*.netdev' '^[[:space:]]*(MulticastDNS|LLMNR)=' $(devctl_image_path ${sysconfdir}/systemd) $(devctl_image_path ${nonarch_libdir}/systemd) 2>/dev/null || true)
	if [ -n "$settings" ]; then
		bbplain "devctl-image-checks: MulticastDNS=/LLMNR= settings: $(echo "$settings" | sed "s#${IMAGE_ROOTFS}##" | tr '\n' ';')"
		# systemd ships one such file, 80-wifi-adhoc.network: it matches only
		# an interface in ad-hoc mode, which nothing here creates (wlan0 is a
		# station and is matched by name by 25-wireless.network first). It is
		# accepted if it still has that match.
		bad=""
		for line in $(echo "$settings" | grep -ivE '=[[:space:]]*(no|false|0|off)[[:space:]]*$' || true); do
			file=$(echo "$line" | cut -d: -f1)
			if [ "$(basename "$file")" = 80-wifi-adhoc.network ] && grep -qxF 'WLANInterfaceType=ad-hoc' "$file"; then
				bbplain "devctl-image-checks: accepted, matches only ad-hoc interfaces: $(echo "$line" | sed "s#${IMAGE_ROOTFS}##")"
			else
				bad="$bad $line"
			fi
		done
		if [ -n "$bad" ]; then
			devctl_check_failed "mDNS or LLMNR is turned on in the systemd configuration, next to Avahi: $(echo "$bad" | sed "s#${IMAGE_ROOTFS}##")"
		fi
	else
		bbplain "devctl-image-checks: MulticastDNS=/LLMNR= settings: none"
	fi
}

# zram swap (oe-core's meta-oe zram recipe plus recipes-extended/zram). The
# kernel has zram built in, so no module is loaded: zram.ko is not in the
# image. zram-swap-init sources /etc/default/zram after its own defaults, and
# the values that file gives (read here by sourcing it as the script does)
# must be 50 percent and lz4. Every program the scripts and units call is
# in the image, and swap is enabled through swap.target.
devctl_check_zram() {
	init=$(devctl_image_path ${libexecdir}/zram-swap-init)
	defaults=$(devctl_image_path ${sysconfdir}/default/zram)
	if [ -f "$init" ] && [ -x "$init" ]; then
		bbplain "devctl-image-checks: ${libexecdir}/zram-swap-init: executable file"
		for word in '\. /etc/default/zram' 'ZRAM_SIZE_PERCENT' 'ZRAM_ALGORITHM'; do
			if ! grep -q "$word" "$init"; then
				devctl_check_failed "${libexecdir}/zram-swap-init does not contain $word: the settings in /etc/default/zram would not take effect"
			fi
		done
	else
		bbplain "devctl-image-checks: ${libexecdir}/zram-swap-init: missing or not executable"
		devctl_check_failed "${libexecdir}/zram-swap-init is missing or not executable"
	fi
	if [ -f "$defaults" ]; then
		effective=$(sh -c 'ZRAM_SIZE_PERCENT=100; ZRAM_ALGORITHM=lz4; . "$1"; echo "$ZRAM_SIZE_PERCENT $ZRAM_ALGORITHM"' sh "$defaults" 2>&1 || true)
		bbplain "devctl-image-checks: /etc/default/zram as zram-swap-init reads it: ZRAM_SIZE_PERCENT ZRAM_ALGORITHM = $effective"
		if [ "$effective" != "50 lz4" ]; then
			devctl_check_failed "/etc/default/zram gives '$effective', not '50 lz4' (ZRAM_SIZE_PERCENT ZRAM_ALGORITHM)"
		fi
	else
		bbplain "devctl-image-checks: ${sysconfdir}/default/zram: missing"
		devctl_check_failed "${sysconfdir}/default/zram is missing"
	fi
	for f in ${systemd_system_unitdir}/zram-swap.service ${systemd_system_unitdir}/dev-zram0.swap; do
		if [ -f "$(devctl_image_path $f)" ]; then
			bbplain "devctl-image-checks: $f: present"
		else
			bbplain "devctl-image-checks: $f: missing"
			devctl_check_failed "$f is missing"
		fi
	done
	devctl_check_enabled dev-zram0.swap
	for tool in zramctl mkswap swapon swapoff grep awk modprobe; do
		devctl_check_tool $tool
	done
	modules=$(devctl_image_path ${nonarch_base_libdir}/modules)
	ko=$(find "$modules" -name 'zram.ko*' -printf '%P ' 2>/dev/null || true)
	if [ -n "$ko" ]; then
		bbplain "devctl-image-checks: zram.ko in ${nonarch_base_libdir}/modules: $ko"
		devctl_check_failed "zram.ko is in the image ($ko): zram is built into the kernel and nothing may load it"
	else
		bbplain "devctl-image-checks: zram.ko in ${nonarch_base_libdir}/modules: none"
	fi
	builtin=$(cat "$modules"/*/modules.builtin 2>/dev/null | grep -E '(^|/)zram\.ko$' || true)
	bbplain "devctl-image-checks: modules.builtin lines for zram: ${builtin:-none}"
}

# The hardware watchdog, armed by systemd (PID 1) with RuntimeWatchdogSec.
# 16 s is the longest timeout the SoC's watchdog driver accepts
# (drivers/watchdog/sunxi_wdt.c, WDT_MAX_TIMEOUT). Every assignment in the
# configuration the image ships must say 16 (16s is the same), and at least
# one must exist. Each file is read where it leads inside the image.
devctl_check_watchdog() {
	files=$(devctl_image_path ${sysconfdir}/systemd/system.conf)
	for dir in ${nonarch_libdir}/systemd/system.conf.d ${sysconfdir}/systemd/system.conf.d; do
		for conf in $(devctl_image_path $dir)/*.conf; do
			files="$files $(devctl_image_path $dir/$(basename "$conf"))"
		done
	done
	lines=$(grep -IHE '^[[:space:]]*RuntimeWatchdogSec=' $files 2>/dev/null || true)
	if [ -z "$lines" ]; then
		bbplain "devctl-image-checks: RuntimeWatchdogSec: not set"
		devctl_check_failed "RuntimeWatchdogSec= is not set in any system.conf drop-in: the hardware watchdog would not be armed"
		return 0
	fi
	bbplain "devctl-image-checks: RuntimeWatchdogSec: $(echo "$lines" | sed "s#${IMAGE_ROOTFS}##" | tr '\n' ';')"
	other=$(echo "$lines" | grep -vE '=[[:space:]]*16s?[[:space:]]*$' || true)
	if [ -n "$other" ]; then
		devctl_check_failed "RuntimeWatchdogSec= is not 16 in: $(echo "$other" | sed "s#${IMAGE_ROOTFS}##" | tr '\n' ';')"
	fi
}

# Updates (spec 8.3; recipes-support/devctl-update): SWUpdate is installed as
# a program, not a service: no unit of it is enabled, and no preset would
# enable one when systemd applies presets on the first boot. The public key it
# checks an update file's signature with, and the file it matches the update
# file's board and hardware-compatibility against, are regular files in the
# read-only root (outside the /etc overlay, so nothing on /data replaces
# them). The key must be a public key that openssl reads (openssl-native is
# in the image recipe's DEPENDS); only its first line and size are printed.
devctl_check_update() {
	key=$(devctl_image_path_nofollow ${datadir}/devctl/swupdate-public.pem)
	if [ -f "$key" ] && [ ! -L "$key" ]; then
		first=$(head -n 1 "$key")
		bbplain "devctl-image-checks: ${datadir}/devctl/swupdate-public.pem: regular file, $(stat -c %s "$key") bytes, first line $first"
		if [ "$first" != "-----BEGIN PUBLIC KEY-----" ]; then
			devctl_check_failed "${datadir}/devctl/swupdate-public.pem does not start with -----BEGIN PUBLIC KEY-----: SWUpdate reads only a PEM public key"
		elif ! command -v openssl >/dev/null 2>&1; then
			devctl_check_failed "openssl is not available (openssl-native in the image recipe's DEPENDS): the public key cannot be checked"
		elif info=$(openssl pkey -pubin -in "$key" -noout -text 2>&1); then
			bbplain "devctl-image-checks: ${datadir}/devctl/swupdate-public.pem: openssl reads a public key: $(echo "$info" | head -n 1)"
		else
			devctl_check_failed "${datadir}/devctl/swupdate-public.pem is not a public key openssl can read: $(echo "$info" | head -n 1)"
		fi
	else
		bbplain "devctl-image-checks: ${datadir}/devctl/swupdate-public.pem: missing or not a regular file"
		devctl_check_failed "${datadir}/devctl/swupdate-public.pem is missing or not a regular file: SWUpdate could not check an update file's signature"
	fi
	hw=$(devctl_image_path_nofollow ${datadir}/devctl/hwrevision)
	if [ -f "$hw" ] && [ ! -L "$hw" ]; then
		content=$(cat "$hw")
		lines=$(grep -c '' "$hw" || true)
		bbplain "devctl-image-checks: ${datadir}/devctl/hwrevision: $lines line(s): $content"
		if [ "$content" != "${DEVCTL_HW_NAME} ${DEVCTL_HW_REVISION}" ] || [ "$lines" != 1 ]; then
			devctl_check_failed "${datadir}/devctl/hwrevision is not the one line '${DEVCTL_HW_NAME} ${DEVCTL_HW_REVISION}': SWUpdate would refuse update files made for this board"
		fi
	else
		bbplain "devctl-image-checks: ${datadir}/devctl/hwrevision: missing or not a regular file"
		devctl_check_failed "${datadir}/devctl/hwrevision is missing or not a regular file"
	fi
	devctl_check_tool swupdate
	units=$(find $(devctl_image_path ${sysconfdir}/systemd/system) -name 'swupdate*' -printf '%P ' 2>/dev/null || true)
	if [ -n "$units" ]; then
		bbplain "devctl-image-checks: SWUpdate units under ${sysconfdir}/systemd/system: $units"
		devctl_check_failed "SWUpdate units are enabled ($units under ${sysconfdir}/systemd/system): SWUpdate must run only as the update command"
	else
		bbplain "devctl-image-checks: SWUpdate units under ${sysconfdir}/systemd/system: none"
	fi
	presets=""
	for dir in ${systemd_unitdir}/system-preset ${sysconfdir}/systemd/system-preset; do
		for preset in $(devctl_image_path $dir)/*.preset; do
			f=$(devctl_image_path $dir/$(basename "$preset"))
			if [ -f "$f" ]; then
				presets="$presets$(grep -HE '^[[:space:]]*[^#].*swupdate' "$f" | sed "s#^${IMAGE_ROOTFS}##" | tr '\n' ';' || true)"
			fi
		done
	done
	bbplain "devctl-image-checks: preset lines naming swupdate: ${presets:-none}"
	if echo "$presets" | tr ';' '\n' | grep -qE ':[[:space:]]*enable[[:space:]]'; then
		devctl_check_failed "a preset enables an SWUpdate unit ($presets): systemd would enable it on the first boot"
	fi
}

# The update command and the boot confirmation (recipes-support/devctl-update):
# devctl-update, confirm-boot and the slot lookup they call are executable
# files; devctl-confirm-boot.service runs confirm-boot as a oneshot after
# multi-user.target and is enabled in multi-user.target.wants (without it a
# trial is never confirmed and U-Boot returns to the old slot after three
# starts); the programs the two scripts run are in the image (systemctl:
# confirm-boot restarts the board on a degraded boot of the slot on trial).
devctl_check_update_command() {
	for f in ${sbindir}/devctl-update ${libexecdir}/devctl/confirm-boot ${libexecdir}/devctl/devctl-slot; do
		p=$(devctl_image_path $f)
		if [ -f "$p" ] && [ -x "$p" ]; then
			bbplain "devctl-image-checks: $f: executable file"
		else
			bbplain "devctl-image-checks: $f: missing or not executable"
			devctl_check_failed "$f is missing or not executable"
		fi
	done
	unit=$(devctl_image_path ${systemd_system_unitdir}/devctl-confirm-boot.service)
	if [ -f "$unit" ]; then
		for line in "ExecStart=${libexecdir}/devctl/confirm-boot" "Type=oneshot" "After=multi-user.target" "WantedBy=multi-user.target"; do
			if grep -qx "$line" "$unit"; then
				bbplain "devctl-image-checks: devctl-confirm-boot.service: $line"
			else
				bbplain "devctl-image-checks: devctl-confirm-boot.service: no line $line"
				devctl_check_failed "devctl-confirm-boot.service has no line $line"
			fi
		done
	fi
	devctl_check_enabled devctl-confirm-boot.service
	wants=$(devctl_image_path_nofollow ${sysconfdir}/systemd/system/multi-user.target.wants/devctl-confirm-boot.service)
	if [ -L "$wants" ]; then
		bbplain "devctl-image-checks: multi-user.target.wants/devctl-confirm-boot.service -> $(readlink "$wants")"
	else
		bbplain "devctl-image-checks: multi-user.target.wants/devctl-confirm-boot.service: no link"
		devctl_check_failed "devctl-confirm-boot.service is not enabled in multi-user.target.wants"
	fi
	for tool in fw_printenv fw_setenv mountpoint stat readlink ln tr awk mkdir rmdir rm flock systemctl; do
		devctl_check_tool $tool
	done
}

# No private key in the image (spec 8.3): no text file holds a PEM private-key
# header (-----BEGIN PRIVATE KEY-----, -----BEGIN RSA PRIVATE KEY----- and the
# like). Binary files are skipped (grep -I): programs such as Dropbear's key
# converter hold these header lines as strings, and a key file is text. Links
# are not followed (grep -r), so every file is read once, where it is. A file
# that cannot be read fails the check: it could hold a key.
devctl_check_no_private_key() {
	errors=${T}/devctl-private-key-grep.err
	found=$(grep -rIlE -e '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----' ${IMAGE_ROOTFS} 2>"$errors" || true)
	if [ -n "$found" ]; then
		bbplain "devctl-image-checks: files with a PEM private-key header: $(echo "$found" | sed "s#^${IMAGE_ROOTFS}##" | tr '\n' ' ')"
		devctl_check_failed "private key material in the image: $(echo "$found" | sed "s#^${IMAGE_ROOTFS}##" | tr '\n' ' ')"
	else
		bbplain "devctl-image-checks: files with a PEM private-key header: none"
	fi
	if [ -s "$errors" ]; then
		bbplain "devctl-image-checks: grep could not read: $(sed "s#${IMAGE_ROOTFS}##g" "$errors" | tr '\n' ';')"
		devctl_check_failed "files in the image could not be searched for private keys: $(sed "s#${IMAGE_ROOTFS}##g" "$errors" | tr '\n' ';')"
	fi
	rm -f "$errors"
}

# --- The image file -------------------------------------------------------------

# U-Boot's SquashFS reader and the kernel (CONFIG_SQUASHFS_ZLIB=y, asserted in
# recipes-kernel/linux/linux-mainline_%.bbappend) both read gzip, which is
# mksquashfs's default. An image compressed otherwise builds and cannot boot.
# ${IMAGE_NAME} is the name IMAGE_CMD:squashfs writes; it already ends in
# ${IMAGE_NAME_SUFFIX} (IMAGE_LINK_NAME, oe-core image-artifact-names.bbclass).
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
