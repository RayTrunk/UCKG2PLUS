#!/bin/sh
# Installs Debian on the UniFi Cloud Key Gen2 Plus.
# Runs in the Ubiquiti recovery (hold reset while powering on, then use telnet):
#   wget -O /tmp/i http://PC-IP:8000/install.sh && sh /tmp/i http://PC-IP:8000
# Second argument "nobatt": keep the backup battery disconnected (defective battery).
set -u
BASE="${1:-}"
BOOTIMG=boot.img
[ "${2:-}" = nobatt ] && BOOTIMG=boot-nobatt.img
R="${CK_TESTROOT:-}"	# tests only: replaces /, skips mounting
T=/tmp/ck-install
M=$T/mnt

die() { stty echo 2>/dev/null; echo "ERROR: $*" >&2; exit 1; }
trap 'stty echo 2>/dev/null; echo; echo "Aborted."; exit 1' INT TERM

part() {	# find a partition by name
	for u in "$R"/sys/class/block/mmcblk0p*/uevent; do
		if grep -qx "PARTNAME=$1" "$u"; then
			u="${u%/uevent}"; echo "$R/dev/${u##*/}"; return
		fi
	done
}
sum_of() { awk -v f="$1" '$2==f{print $1}' "$T/SHA256SUMS"; }
size_of() { awk -v f="$1" '$1==f{print $2}' "$T/SIZES"; }
find_drive() {	# the only drive with at least 16 GB: "name sectors model"
	F=
	for d in "$R"/sys/block/sd*; do
		[ -e "$d/size" ] && [ "$(cat "$d/size")" -ge 31250000 ] || continue
		[ -z "$F" ] || return	# more than one: let the user choose later in Debian
		F="${d##*/} $(cat "$d/size") $(sed 's/^ *//; s/ *$//' "$d/device/model")"
	done
	echo "$F"
}
part_size() { s=$(cat "$R/sys/class/block/${1##*/}/size"); echo $((s * 512)); }
get() { echo "Downloading $1 ..."; wget -O "$T/$1" "$BASE/$1" || die "Download of $1 failed"; }
check() {	# compare a file with its checksum
	[ -n "$(sum_of "$1")" ] && [ "$(sha256sum < "$T/$1" | cut -d' ' -f1)" = "$(sum_of "$1")" ] ||
		die "Checksum mismatch: $1"
}
verify() {	# read back device $1 and compare with the checksum of $2
	sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
	[ "$(head -c "$(size_of "$2")" "$1" | sha256sum | cut -d' ' -f1)" = "$(sum_of "$2")" ]
}

case "$BASE" in http://*) ;; *) die "Usage: sh install.sh http://PC-IP:8000 [nobatt]" ;; esac
[ "$(id -u)" = 0 ] || [ -n "$R" ] || die "Please run as root"

# --- Check the device, nothing is written yet ---
MODEL=$(tr -d '\0' < "$R/proc/device-tree/model" 2>/dev/null)
case "$MODEL" in
	*"APQ8053 CloudKey Plus") ;;
	*) die "Only for the Cloud Key Gen2 Plus, found: '$MODEL'" ;;
esac
BOOT=$(part boot); ROOT=$(part appdata); DEVINFO=$(part devinfo)
[ -n "$BOOT" ] && [ -n "$ROOT" ] && [ -n "$DEVINFO" ] || die "Partitions not found"
[ "$(dd if="$DEVINFO" bs=1 skip=16 count=1 2>/dev/null | hexdump -v -e '1/1 "%02x"')" = 01 ] ||
	die "The bootloader is locked and would not start this image"
grep -q "^$ROOT " /proc/mounts && die "$ROOT is mounted, please boot into the recovery"

mkdir -p "$M" || die "No space in /tmp"
get SHA256SUMS; get SIZES
[ "$(size_of rootfs.ext4)" -le "$(part_size "$ROOT")" ] || die "appdata is too small"
[ "$(size_of $BOOTIMG)" -le "$(part_size "$BOOT")" ] || die "boot is too small"

# --- Ask for the user ---
echo; echo "Debian for: $MODEL"; echo
while :; do
	printf "Username: "; read -r NAME || die "No input"
	case "$NAME" in
		root|""|[!a-z]*|*[!a-z0-9_-]*) echo "Only a-z, 0-9, _ and -, starting with a letter, not root." ;;
		*) break ;;
	esac
done
while :; do
	stty -echo 2>/dev/null
	printf "Password (at least 8 characters): "; IFS= read -r PW || die "No input"; echo
	printf "Repeat: "; IFS= read -r PW2 || die "No input"; echo
	stty echo 2>/dev/null
	[ "${#PW}" -ge 8 ] || { echo "Too short."; continue; }
	[ "$PW" = "$PW2" ] && break
	echo "Passwords do not match."
done
SSD=$(find_drive)
if [ -n "$SSD" ]; then
	set -- $SSD
	echo
	echo "Drive found: ${SSD#* * }, $(($2 / 1953125)) GB, $(ls -d "$R/sys/block/$1/$1"[0-9]* 2>/dev/null | wc -l) partition(s)"
	echo "Debian can run from this drive, with 4 GB swap. The eMMC then keeps an emergency system."
	echo "ALL DATA ON THE DRIVE WILL BE ERASED. Any other answer leaves the drive untouched."
	printf "Type ERASE to use the drive: "; read -r A || die "No input"
	[ "$A" = ERASE ] && SSD="${SSD#* }" || SSD=
fi
echo
[ -z "$SSD" ] || echo "WARNING: All data on the drive ${SSD#* } will be erased."
echo "WARNING: All data on $ROOT (appdata) and the current boot system"
echo "on $BOOT (boot) will be erased. The recovery is kept."
printf "Type YES to continue: "; read -r OK
[ "$OK" = YES ] || die "Aborted, nothing was changed"

# --- Download and check everything first, then write ---
get $BOOTIMG; check $BOOTIMG
get rootfs.ext4.gz; check rootfs.ext4.gz

echo "Writing Debian to $ROOT (takes a few minutes) ..."
gunzip -c "$T/rootfs.ext4.gz" | dd of="$ROOT" bs=1M 2>/dev/null
verify "$ROOT" rootfs.ext4 || die "Root filesystem was not written correctly. boot is unchanged."

if [ -z "$R" ]; then
	mount -t ext4 "$ROOT" "$M" || die "Cannot mount the root filesystem. boot is unchanged."
	mount -o bind /dev "$M/dev" &&
	chroot "$M" /usr/sbin/useradd -m -s /bin/bash -G sudo "$NAME" &&
	printf '%s:%s\n' "$NAME" "$PW" | chroot "$M" /usr/sbin/chpasswd
	RC=$?
	# The move itself is done by Debian during the first start.
	[ -z "$SSD" ] || echo "$SSD" > "$M/etc/cloudkey-ssd-setup" || RC=1
	umount "$M/dev"; umount "$M" || die "Unmounting failed. boot is unchanged."
	[ $RC = 0 ] || die "Could not create the user. boot is unchanged."
fi
PW=; PW2=

# boot comes last: if anything fails before, the old boot system is still there.
echo "Writing the boot system to $BOOT ..."
dd if="$T/$BOOTIMG" of="$BOOT" bs=512k conv=notrunc 2>/dev/null
verify "$BOOT" $BOOTIMG || die "boot was not written correctly. Do NOT reboot, run the installer again."

echo
[ -z "$SSD" ] || echo "The first start moves Debian to the drive, takes some minutes and restarts once."
echo "DONE. Now type 'reboot'. Then: ssh $NAME@<IP of the Cloud Key>"
