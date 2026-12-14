# base-files defaults 'hostname' to ${MACHINE} and bakes a non-empty
# /etc/hostname into the SquashFS. /etc is an overlay (lower = the read-only
# image, upper = /data), so that file would win on every first boot, and
# devctl-mdns-hostname.service, which acts only when /etc/hostname is empty or
# missing, would never name the device after its MAC address. With 'hostname'
# blank, base-files writes no /etc/hostname at all (and no 127.0.1.1 line in
# /etc/hosts). The image check devctl_check_hostname asserts the file is absent.
hostname = ""
