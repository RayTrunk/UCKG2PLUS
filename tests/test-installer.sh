#!/bin/bash
# Tests installer/install.sh against simulated partitions (without mounting/creating the user).
# Usage: tests/test-installer.sh [RECOVERY_BIN_DIR]   with a path: original busybox via qemu-user
set -u
I=$(realpath "$(dirname "$0")/../installer/install.sh")
[ -n "${1:-}" ] && PATH_T="$(realpath "$1")" || PATH_T="$PATH"
W=$(mktemp -d); S=$W/srv; mkdir -p "$S"; FAIL=0
head -c 700000 /dev/urandom > "$S/boot.img"; head -c 700000 /dev/urandom > "$S/boot-nobatt.img"
head -c 4194304 /dev/urandom > "$W/rootfs.ext4"; gzip -c "$W/rootfs.ext4" > "$S/rootfs.ext4.gz"
(cd "$S" && sha256sum boot.img boot-nobatt.img rootfs.ext4.gz > SHA256SUMS
 echo "$(sha256sum < "$W/rootfs.ext4" | cut -d' ' -f1)  rootfs.ext4" >> SHA256SUMS
 printf 'boot.img 700000\nboot-nobatt.img 700000\nrootfs.ext4 4194304\n' > SIZES)
PORT=18765
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$S" >/dev/null 2>&1 & SRV=$!
trap 'kill $SRV' EXIT
sleep 1

device() {	# model, unlock byte, appdata size
	D=$(mktemp -d -p "$W"); mkdir -p "$D/proc/device-tree" "$D/dev"
	printf '%s\0' "$1" > "$D/proc/device-tree/model"
	for p in "41 devinfo 1048576" "42 boot 1048576" "43 recovery 1048576" "47 appdata $3"; do
		set -- $p "$2"
		mkdir -p "$D/sys/class/block/mmcblk0p$1"
		printf 'DEVNAME=mmcblk0p%s\nPARTNAME=%s\n' "$1" "$2" > "$D/sys/class/block/mmcblk0p$1/uevent"
		echo $(($3 / 512)) > "$D/sys/class/block/mmcblk0p$1/size"
		head -c "$3" /dev/zero > "$D/dev/mmcblk0p$1"
	done
	printf "ANDROID-BOOT!\0\0\0\\x$UNLOCK" | dd of="$D/dev/mmcblk0p41" conv=notrunc 2>/dev/null
	cp -r "$D/dev" "$D/orig"
}
run() { printf "$1" | env -i PATH="$PATH_T" CK_TESTROOT="$D" sh "$I" "http://127.0.0.1:$PORT" ${2:-} > "$W/out" 2>&1; RC=$?; }
same() { cmp -s "$D/dev/mmcblk0p$1" "$D/orig/mmcblk0p$1"; }
ok() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; tail -4 "$W/out"; FAIL=1; fi; }

P="Ubiquiti Networks, Inc. APQ8053 CloudKey Plus"; G=8388608; GOOD='anna\ngeheim123\ngeheim123\nYES\n'
UNLOCK=01; device "$P" 01 $G; run "$GOOD"
ok "Installation writes both images" '[ $RC = 0 ] && cmp -s -n 700000 $S/boot.img $D/dev/mmcblk0p42 && cmp -s -n 4194304 $W/rootfs.ext4 $D/dev/mmcblk0p47'
ok "Recovery and devinfo untouched" 'same 43 && same 41'
ok "Password not in the output" '! grep -q geheim123 $W/out'
device "$P" 01 $G; run "$GOOD" nobatt
ok "nobatt selects the other image" '[ $RC = 0 ] && cmp -s -n 700000 $S/boot-nobatt.img $D/dev/mmcblk0p42'
device "$P" 01 $G; run 'root\nAnna x\nanna\nshort\nshort\ngeheim123\nother1234\ngeheim123\ngeheim123\nYES\n'
ok "Invalid input is asked again" '[ $RC = 0 ]'
drive() { mkdir -p "$D/sys/block/$1/device" "$D/sys/block/$1/${1}1"; echo $2 > "$D/sys/block/$1/size"; echo "SanDisk SSD PLUS   " > "$D/sys/block/$1/device/model"; }
U='anna\ngeheim123\ngeheim123\n'
device "$P" 01 $G; drive sda 468862128; run "${U}ERASE\nYES\n"
ok "Drive is used after ERASE" '[ $RC = 0 ] && grep -q "Drive found: SanDisk SSD PLUS, 240 GB, 1 part" $W/out && grep -q "moves Debian to the drive" $W/out'
device "$P" 01 $G; drive sda 468862128; run "${U}yes\nYES\n"
ok "Drive is not used without ERASE" '[ $RC = 0 ] && ! grep -q "moves Debian" $W/out'
device "$P" 01 $G; drive sda 8000000; run "$GOOD"; ok "Small drive is ignored" '[ $RC = 0 ] && ! grep -q "Drive found" $W/out'
device "$P" 01 $G; drive sda 468862128; drive sdb 468862128; run "$GOOD"; ok "Two drives are ignored" '[ $RC = 0 ] && ! grep -q "Drive found" $W/out'
none() { ok "$1" '[ $RC != 0 ] && same 42 && same 47'; }
device "$P" 01 $G; run 'anna\ngeheim123\ngeheim123\nno\n'; none "Nothing happens without YES"
device "$P" 01 $G; run 'anna\n'; none "Input ends early"
device "Ubiquiti Networks, Inc. APQ8053 CloudKey G3 Plus" 01 $G; run "$GOOD"; none "G3 Plus is rejected"
device "Ubiquiti Networks, Inc. APQ8053 CloudKey G2" 01 $G; run "$GOOD"; none "G2 without Plus is rejected"
device "$P" 01 1048576; run "$GOOD"; none "Partition too small"
UNLOCK=00; device "$P" 00 $G; run "$GOOD"; none "Locked bootloader"
UNLOCK=01; cp "$S/rootfs.ext4.gz" "$W/gz"; printf x | dd of="$S/rootfs.ext4.gz" bs=1 seek=5000 conv=notrunc 2>/dev/null
device "$P" 01 $G; run "$GOOD"; none "Corrupted download"
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
