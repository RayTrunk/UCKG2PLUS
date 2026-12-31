#!/bin/bash
# Assembles the installation files in release/ from kernel, lk2nd and rootfs.
# Usage: tools/build-release.sh KERNEL_TREE LK2ND_IMG ROOTFS_EXT4   (after tools/build-modules.sh)
set -euo pipefail
[ $# = 3 ] || { sed -n 2,3p "$0"; exit 1; }
KERNEL=$(realpath "$1"); LK2ND=$(realpath "$2"); ROOTFS=$(realpath "$3")
cd "$(dirname "$0")/.."
mkdir -p release
OUT=$(realpath release)
TMP=$(mktemp -d)
CMDLINE="console=ttyMSM0,115200n8 earlycon root=PARTLABEL=appdata rootwait rw consoleblank=60"	# the display burns in and gets warm
LK2ND_MAX=$((512 * 1024))	# lk2nd expects the Linux image right behind

[ "$(stat -c %s "$LK2ND")" -le $LK2ND_MAX ] || { echo "lk2nd is larger than 512 KiB"; exit 1; }
# lk2nd puts the device tree 52 MiB behind the start of the unpacked kernel (image_size in its header)
[ "$(od -An -tu8 -j16 -N8 "$KERNEL/arch/arm64/boot/Image" | tr -d ' ')" -lt $((52 * 1024 * 1024)) ] ||
	{ echo "The kernel is too large for the memory layout of lk2nd"; exit 1; }

VER=$(cat "$KERNEL/include/config/kernel.release")
tar -tzf "$OUT/modules.tar.gz" "$VER/modules.dep" > /dev/null || { echo "modules.tar.gz does not match the kernel"; exit 1; }

image() {	# output file, kernel parameters
	python3 tools/mkboot.py "$KERNEL/arch/arm64/boot/Image.gz" \
		"$KERNEL/arch/arm64/boot/dts/qcom/apq8053-ubnt-uck-g2-plus.dtb" "$TMP/linux.img" "$2" > /dev/null
	cp "$LK2ND" "$TMP/full.img"
	truncate -s $LK2ND_MAX "$TMP/full.img"
	cat "$TMP/linux.img" >> "$TMP/full.img"
	cp "$TMP/full.img" "$OUT/$1"
}
image boot.img "$CMDLINE"
image boot-nobatt.img "$CMDLINE ck_gpio_battery.disconnect=1"
gzip -9 -n -c "$ROOTFS" > "$OUT/rootfs.ext4.gz"
cp installer/install.sh "$OUT/"
for f in whiptail terminfo.tar.gz whiptail-SOURCES.txt; do	# dialogs of the installer, see tools/build-whiptail.sh
	[ -s "$OUT/$f" ] || { echo "$f is missing, run tools/build-whiptail.sh"; exit 1; }
done

cd "$OUT"
sha256sum boot.img boot-nobatt.img modules.tar.gz rootfs.ext4.gz whiptail terminfo.tar.gz > SHA256SUMS
echo "$(sha256sum < "$ROOTFS" | cut -d' ' -f1)  rootfs.ext4" >> SHA256SUMS
for f in boot.img boot-nobatt.img; do echo "$f $(stat -c %s $f)"; done > SIZES
echo "rootfs.ext4 $(stat -c %s "$ROOTFS")" >> SIZES
echo "rootfs.ext4.gz $(stat -c %s rootfs.ext4.gz)" >> SIZES
ls -la "$OUT"
