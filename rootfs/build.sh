#!/bin/bash
# Builds a minimal Debian 13 (trixie) arm64 rootfs for the UniFi Cloud Key Gen2 Plus.
# Usage: build.sh MODULES_TAR_GZ [authorized_keys file]   (without it the image contains no SSH key)
set -euo pipefail
MODULES=$(realpath "${1:?modules.tar.gz is missing}")
KEYS="${2:+$(realpath "$2")}"
cd "$(dirname "$0")"
rm -f rootfs.tar rootfs.ext4
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
gunzip -c "$MODULES" > "$TMP/modules.tar"
chmod 755 "$TMP"
# sync-in keeps the owner of the build user, but in the image root must own everything
OVERLAY_FILES=$(cd overlay && find . -mindepth 1 -printf '/%P ')
HOOKS=(
  --customize-hook="echo cloudkey > \"\$1/etc/hostname\""
  --customize-hook="printf \"127.0.0.1\tlocalhost\n127.0.1.1\tcloudkey\n\" > \"\$1/etc/hosts\""
  --customize-hook="printf \"LABEL=rootfs\t/\text4\tdefaults,noatime\t0\t1\n\" > \"\$1/etc/fstab\""
  --customize-hook="sync-in overlay /"
  --customize-hook="chroot \"\$1\" chown -h root:root $OVERLAY_FILES"
  --customize-hook="mkdir -p \"\$1/usr/lib/modules\""
  --customize-hook="tar-in $TMP/modules.tar /usr/lib/modules"
  # our kernel only knows the upstream signature of the WiFi regulatory database, not the one of Debian
  --customize-hook="chroot \"\$1\" update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream"
  --customize-hook="rm -f \"\$1\"/etc/ssh/ssh_host_*"
  --customize-hook="touch \"\$1/etc/cloudkey-firstboot\""
  --customize-hook="chroot \"\$1\" systemctl enable systemd-networkd systemd-resolved systemd-timesyncd ssh cloudkey-firstboot cloudkey-led"
  --customize-hook="ln -sf /run/systemd/resolve/stub-resolv.conf \"\$1/etc/resolv.conf\""
  # DNS settings of the build computer, saved by the systemd-resolved package
  --customize-hook="rm -f \"\$1/etc/.resolv.conf.systemd-resolved.bak\""
)
if [ -n "$KEYS" ]; then
  HOOKS+=(--customize-hook="mkdir -p -m 700 \"\$1/root/.ssh\"" --customize-hook="upload $KEYS /root/.ssh/authorized_keys" --customize-hook="chmod 600 \"\$1/root/.ssh/authorized_keys\"")
fi
mmdebstrap --mode=unshare --arch=arm64 --variant=minbase \
  --include=systemd-sysv,udev,dbus,systemd-resolved,systemd-timesyncd,openssh-server,iproute2,iputils-ping,kmod,ca-certificates,curl,nano,less,procps,e2fsprogs,util-linux,fdisk,sudo,apt-utils,wireless-regdb,linux-sysctl-defaults,iw,wpasupplicant,whiptail \
  "${HOOKS[@]}" \
  trixie rootfs.tar \
  "deb http://deb.debian.org/debian trixie main non-free-firmware" \
  "deb http://deb.debian.org/debian trixie-updates main non-free-firmware" \
  "deb http://security.debian.org/debian-security trixie-security main non-free-firmware"
# no csum_seed/orphan_file: the 3.18 recovery kernel has to be able to mount it
mke2fs -q -t ext4 -O ^metadata_csum_seed,^orphan_file -L rootfs -d rootfs.tar rootfs.ext4 2G
ls -la rootfs.tar rootfs.ext4
echo BUILD-OK
