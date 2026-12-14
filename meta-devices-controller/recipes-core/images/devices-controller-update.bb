SUMMARY = "Devices Controller update file: the signed .swu that installs the root file system into the inactive A/B slot"
DESCRIPTION = "devices-controller-update-${MACHINE}.swu holds sw-description, \
its signature and the SquashFS of devices-controller-image. sw-description \
offers the selections stable,slot-a and stable,slot-b; both write the image to \
/run/devctl-update/target (the update command links it to the inactive slot's \
partition) and then switch the U-Boot environment to that slot, on trial."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

inherit swupdate

SRC_URI = "file://sw-description"

# meta-swupdate finds devices-controller-image-${MACHINE}.squashfs in
# DEPLOY_DIR_IMAGE and packs it under that name, after sw-description and its
# signature.
IMAGE_DEPENDS = "devices-controller-image"
SWUPDATE_IMAGES = "devices-controller-image"
SWUPDATE_IMAGES_FSTYPES[devices-controller-image] = ".squashfs"

# Signed with the development key that scripts/gen-dev-keys.sh (make keys)
# creates; its public half is in the image (recipes-support/devctl-update).
# swugenerator signs with "openssl dgst -sha256 -sign": RSA PKCS#1 v1.5 over
# SHA-256, which SWUpdate checks with CONFIG_SIGALG_RAWRSA.
SWUPDATE_SIGNING = "RSA"
SWUPDATE_PRIVATE_KEY = "${DEVCTL_KEYS_DIR}/swupdate-dev.key.pem"

# The key is outside this recipe: its content, not only its path, is part of
# do_swuimage's signature, so a new key pair makes the next build sign again.
# (A missing key only makes bitbake warn here; the check below stops the task.)
do_swuimage[file-checksums] += "${SWUPDATE_PRIVATE_KEY}:True"

# The variables sw-description names (@@...@@) are part of do_swuimage's
# signature. meta-swupdate's swupdate-image class adds them; the swupdate
# class used here does not.
do_swuimage[vardeps] += "${@swupdate_find_bitbake_variables(d)}"

# --- Checks ---------------------------------------------------------------------

# Before do_swuimage: the archive will be signed, with a key that exists.
# Checked when the task runs, not at parse time, so that a machine without
# keys still parses and builds everything else.
python devctl_swu_require_signing() {
    import os
    signing = d.getVar('SWUPDATE_SIGNING') or ''
    key = d.getVar('SWUPDATE_PRIVATE_KEY') or ''
    bb.plain("devctl-swu-check: SWUPDATE_SIGNING = '%s', SWUPDATE_PRIVATE_KEY = '%s' (%s)"
             % (signing, key, 'a file' if key and os.path.isfile(key) else 'not a file'))
    if signing != 'RSA':
        bb.fatal("devctl-swu-check: signing is not configured (SWUPDATE_SIGNING is '%s', not RSA): "
                 "the update file would not be signed. Run 'make keys' if the keys are missing." % signing)
    if not key or not os.path.isfile(key):
        bb.fatal("devctl-swu-check: no signing key: SWUPDATE_PRIVATE_KEY '%s' is not a file. Run 'make keys' "
                 "(scripts/gen-dev-keys.sh) to create the development key pair in DEVCTL_KEYS_DIR." % key)
}
do_swuimage[prefuncs] += "devctl_swu_require_signing"

# After do_swuimage, before the archive is deployed: its members are
# sw-description, sw-description.sig and the image, in that order (SWUpdate
# built with signed images reads the description first and its signature
# second), and the signature verifies with the public key that the image in
# the archive carries, the file SWUpdate on a device installed from it will
# check the next update with. cpio is a host tool; unsquashfs and openssl come
# from the native sysroot.
DEVCTL_SWU_IMAGE_FILE = "devices-controller-image-${MACHINE}.squashfs"
DEVCTL_SWU_PUBKEY = "usr/share/devctl/swupdate-public.pem"
DEPENDS += "squashfs-tools-native openssl-native"

devctl_swu_check() {
	swu=${SWUDEPLOYDIR}/${IMAGE_NAME}.swu
	if [ ! -f "$swu" ]; then
		bbfatal "devctl-swu-check: $swu was not made"
	fi
	members=$(cpio -it --quiet < "$swu" | tr '\n' ' ')
	bbplain "devctl-swu-check: $(basename "$swu"): $(stat -c %s "$swu") bytes, members in order: $members"
	second=$(echo "$members" | cut -d ' ' -f 2)
	if [ "$second" != sw-description.sig ]; then
		bbfatal "devctl-swu-check: the second member is '$second', not sw-description.sig: the update file is not signed, and SWUpdate refuses it"
	fi
	expected="sw-description sw-description.sig ${DEVCTL_SWU_IMAGE_FILE} "
	if [ "$members" != "$expected" ]; then
		bbfatal "devctl-swu-check: the members are '$members', not '$expected'"
	fi

	tmp=${T}/devctl-swu-check
	rm -rf "$tmp"
	mkdir -p "$tmp"
	(cd "$tmp" && cpio -i --quiet sw-description sw-description.sig ${DEVCTL_SWU_IMAGE_FILE} < "$swu")
	if ! out=$(unsquashfs -n -no-xattrs -d "$tmp/rootfs" "$tmp/${DEVCTL_SWU_IMAGE_FILE}" ${DEVCTL_SWU_PUBKEY} 2>&1); then
		bbfatal "devctl-swu-check: unsquashfs cannot read /${DEVCTL_SWU_PUBKEY} from the image in the update file: $out"
	fi
	pub=$tmp/rootfs/${DEVCTL_SWU_PUBKEY}
	if [ -L "$pub" ] || [ ! -f "$pub" ]; then
		bbfatal "devctl-swu-check: the image in the update file has no /${DEVCTL_SWU_PUBKEY} (regular file): a device installing it could not check the next update"
	fi
	if out=$(openssl dgst -sha256 -verify "$pub" -signature "$tmp/sw-description.sig" "$tmp/sw-description" 2>&1); then
		bbplain "devctl-swu-check: signature of sw-description with /${DEVCTL_SWU_PUBKEY} from the image in the update file: $out"
	else
		bbfatal "devctl-swu-check: the signature of sw-description does not verify with /${DEVCTL_SWU_PUBKEY} from the image in the update file (openssl: $out): the update file and the image were made with different keys"
	fi
	rm -rf "$tmp"
}
do_swuimage[postfuncs] += "devctl_swu_check"
