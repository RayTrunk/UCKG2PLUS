#!/bin/sh
# Installs Debian on the UniFi Cloud Key Gen2 Plus.
# Runs in the Ubiquiti recovery (hold reset while powering on, then use telnet):
#   wget -O /tmp/i http://PC-IP:8000/install.sh && sh /tmp/i http://PC-IP:8000
# Options after the address: "nobatt" keeps the backup battery disconnected (defective battery),
# "text" uses plain questions instead of the dialogs.
set -u
BASE="${1:-}"
BOOTIMG=boot.img
UI=""
[ $# -gt 0 ] && shift
for a in "$@"; do
	case "$a" in
		nobatt) BOOTIMG=boot-nobatt.img ;;
		text) UI=no ;;
	esac
done
R="${CK_TESTROOT:-}"	# tests only: replaces /, skips mounting
T=/tmp/ck-install
M=$T/mnt
TITLE="Welcome to cloudkey-linux"
IN_GAUGE=

die() {
	stty echo 2>/dev/null
	if [ -n "$IN_GAUGE" ]; then echo "$*" > "$T/error"; exit 1; fi
	[ "$UI" != yes ] || dlg --title "Installation stopped" --msgbox "ERROR: $*" 14 70
	echo "ERROR: $*" >&2
	exit 1
}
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
get() {
	[ "$UI" = yes ] || echo "Downloading $1 ..."
	wget -q -O "$T/$1" "$BASE/$1" 2>/dev/null || die "Download of $BASE/$1 failed"
}
check() {	# compare a file with its checksum
	[ -n "$(sum_of "$1")" ] && [ "$(sha256sum < "$T/$1" | cut -d' ' -f1)" = "$(sum_of "$1")" ] ||
		die "Checksum mismatch: $1"
}
verify() {	# read back device $1 and compare with the checksum of $2
	sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
	[ "$(head -c "$(size_of "$2")" "$1" | sha256sum | cut -d' ' -f1)" = "$(sum_of "$2")" ]
}

# --- Dialogs: a static whiptail from the release, plain questions if that is not possible ---
dlg() { TERMINFO="$T/terminfo/usr/share/terminfo" "$T/whiptail" --backtitle "Debian 13 for the UniFi Cloud Key Gen2 Plus" "$@"; }
ask() { dlg --title "$TITLE" "$@" 3>&1 1>&2 2>&3; }
start_ui() {
	[ -z "$UI" ] || return 0
	UI=no
	if [ -z "$R" ]; then [ -t 0 ] && [ -t 1 ] || return 0; fi
	case "${TERM:-dumb}" in dumb|unknown) return 0 ;; esac
	[ -n "$(sum_of whiptail)" ] && [ -n "$(sum_of terminfo.tar.gz)" ] || return 0
	wget -q -O "$T/whiptail" "$BASE/whiptail" 2>/dev/null && wget -q -O "$T/terminfo.tar.gz" "$BASE/terminfo.tar.gz" 2>/dev/null || return 0
	[ "$(sha256sum < "$T/whiptail" | cut -d' ' -f1)" = "$(sum_of whiptail)" ] &&
		[ "$(sha256sum < "$T/terminfo.tar.gz" | cut -d' ' -f1)" = "$(sum_of terminfo.tar.gz)" ] || return 0
	chmod 755 "$T/whiptail"; mkdir -p "$T/terminfo"
	tar -xzf "$T/terminfo.tar.gz" -C "$T/terminfo" 2>/dev/null || return 0
	[ -f "$T/terminfo/usr/share/terminfo/${TERM%"${TERM#?}"}/$TERM" ] || TERM=vt100
	export TERM
	dlg --version > /dev/null 2>&1 && UI=yes
}
msg() { dlg --title "$TITLE" --msgbox "$1" 10 70; }
progress() {	# percent, text: one step of the progress bar
	printf 'XXX\n%s\n%s\nXXX\n' "$1" "$2"
}
follow() {	# from, to, text, file, size: grow the bar while a download fills the file
	while [ ! -s "$T/done" ]; do
		n=$(stat -c %s "$4" 2>/dev/null || echo 0)
		progress $(($1 + ($2 - $1) * (n / 1048576) / ($5 / 1048576 + 1))) "$3"
		sleep 1
	done
}

case "$BASE" in http://*) ;; *) die "Usage: sh install.sh http://PC-IP:8000 [nobatt] [text]" ;; esac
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

rm -rf "$T"; mkdir -p "$M" || die "No space in /tmp"
get SHA256SUMS; get SIZES
start_ui
[ "$(size_of rootfs.ext4)" -le "$(part_size "$ROOT")" ] || die "appdata is too small"
[ "$(size_of $BOOTIMG)" -le "$(part_size "$BOOT")" ] || die "boot is too small"
GZ=$(size_of rootfs.ext4.gz); [ -n "$GZ" ] || GZ=100000000
SSD=$(find_drive)

# --- Questions ---
if [ "$UI" = yes ]; then
	ask --yes-button Continue --no-button Cancel --yesno "This installs Debian 13 with Linux 7.3 on\n$MODEL.\n\nThe partition appdata and the current boot system are erased. The recovery is kept, so you can always come back here.\n\nNothing is written before you confirm at the end." 16 70 ||
		die "Aborted, nothing was changed"
	while :; do
		NAME=$(ask --inputbox "Choose a username for the login (a-z, 0-9, _ and -, starting with a letter, not root). It may use sudo, root stays locked." 12 70) ||
			die "Aborted, nothing was changed"
		case "$NAME" in
			root|""|[!a-z]*|*[!a-z0-9_-]*) msg "\"$NAME\" is not possible. Only a-z, 0-9, _ and -, starting with a letter, not root." ;;
			*) break ;;
		esac
	done
	while :; do
		PW=$(ask --passwordbox "Password for $NAME (at least 8 characters):" 10 70) || die "Aborted, nothing was changed"
		PW2=$(ask --passwordbox "Repeat the password:" 10 70) || die "Aborted, nothing was changed"
		if [ "${#PW}" -lt 8 ]; then msg "The password is too short."
		elif [ "$PW" != "$PW2" ]; then msg "The passwords do not match."
		else break; fi
	done
	if [ -n "$SSD" ]; then
		set -- $SSD
		D="${SSD#* * }, $(($2 / 1953125)) GB, $(ls -d "$R/sys/block/$1/$1"[0-9]* 2>/dev/null | wc -l) partition(s)"
		if ask --defaultno --yes-button "Use drive" --no-button "Keep drive" --yesno "Drive found: $D\n\nDebian can run from this drive, with 4 GB swap. The eMMC then keeps an emergency system.\n\nUsing it ERASES ALL DATA ON THE DRIVE." 14 70 &&
			[ "$(ask --inputbox "Type ERASE to erase the drive $D:" 10 70)" = ERASE ]; then
			SSD="${SSD#* }"
		else
			SSD=
		fi
	fi
	S="Username: $NAME\nBackup battery: $([ $BOOTIMG = boot.img ] && echo used || echo disconnected)\nDebian runs from: $([ -n "$SSD" ] && echo "the drive ${SSD#* } (ERASED)" || echo "the eMMC")"
	ask --defaultno --yes-button Install --no-button Cancel --yesno "Ready to install.\n\n$S\n\nThis erases $ROOT (appdata) and the boot system on $BOOT$([ -z "$SSD" ] || echo ", and the drive"). The recovery is kept." 16 70 ||
		die "Aborted, nothing was changed"
else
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
fi

# --- Download and check everything first, then write. In dialog mode as a progress bar ---
install() {
	rm -f "$T/done"
	[ -z "$IN_GAUGE" ] || progress 2 "Downloading the boot system ..."
	get $BOOTIMG; check $BOOTIMG
	if [ -n "$IN_GAUGE" ]; then
		follow 5 40 "Downloading Debian ($((GZ / 1048576)) MB) ..." "$T/rootfs.ext4.gz" "$GZ" &
		F=$!
		wget -q -O "$T/rootfs.ext4.gz" "$BASE/rootfs.ext4.gz" 2>/dev/null; RC=$?
		echo 1 > "$T/done"; wait $F
		[ $RC = 0 ] || die "Download of $BASE/rootfs.ext4.gz failed"
		progress 40 "Checking the download ..."
	else
		get rootfs.ext4.gz
	fi
	check rootfs.ext4.gz

	if [ -n "$IN_GAUGE" ]; then
		gunzip -c < "$T/rootfs.ext4.gz" | dd of="$ROOT" bs=1M 2>/dev/null &
		W=$!
		while kill -0 $W 2>/dev/null; do	# position of gunzip in the compressed file
			P=$(sed -n 's/^pos:[^0-9]*//p' "/proc/$(pidof -s gunzip 2>/dev/null || echo x)/fdinfo/0" 2>/dev/null)
			progress $((42 + 43 * ${P:-0} / GZ)) "Writing Debian to the eMMC (takes a few minutes) ..."
			sleep 2
		done
		wait $W
		progress 86 "Checking what was written ..."
	else
		echo "Writing Debian to $ROOT (takes a few minutes) ..."
		gunzip -c "$T/rootfs.ext4.gz" | dd of="$ROOT" bs=1M 2>/dev/null
	fi
	verify "$ROOT" rootfs.ext4 || die "Root filesystem was not written correctly. boot is unchanged."

	[ -z "$IN_GAUGE" ] || progress 92 "Creating the user $NAME ..."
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

	# boot comes last: if anything fails before, the old boot system is still there.
	if [ -n "$IN_GAUGE" ]; then progress 96 "Writing the boot system ..."; else echo "Writing the boot system to $BOOT ..."; fi
	dd if="$T/$BOOTIMG" of="$BOOT" bs=512k conv=notrunc 2>/dev/null
	verify "$BOOT" $BOOTIMG || die "boot was not written correctly. Do NOT reboot, run the installer again."
	[ -z "$IN_GAUGE" ] || progress 100 "Done"
}
if [ "$UI" = yes ]; then
	rm -f "$T/error"
	( IN_GAUGE=1; install ) | dlg --title "Installing" --gauge "Starting ..." 8 70 0
	PW=; PW2=
	[ ! -s "$T/error" ] || die "$(cat "$T/error")"
	N="Debian is installed."
	[ -z "$SSD" ] || N="$N\n\nThe first start moves Debian to the drive. It takes some minutes and restarts once."
	if ask --yes-button "Restart now" --no-button Later --yesno "$N\n\nAfter the restart log in with:\nssh $NAME@<address of the Cloud Key>" 14 70; then
		echo "DONE, restarting"
		[ -n "$R" ] || reboot
	else
		echo "DONE. Now type 'reboot'. Then: ssh $NAME@<IP of the Cloud Key>"
	fi
else
	install
	PW=; PW2=
	echo
	[ -z "$SSD" ] || echo "The first start moves Debian to the drive, takes some minutes and restarts once."
	echo "DONE. Now type 'reboot'. Then: ssh $NAME@<IP of the Cloud Key>"
fi
