#!/bin/bash
# Packs the modules of a built kernel as release/modules.tar.gz, needed by rootfs/build.sh.
# Usage: tools/build-modules.sh KERNEL_TREE
set -euo pipefail
[ $# = 1 ] || { sed -n 2,3p "$0"; exit 1; }
KERNEL=$(realpath "$1")
cd "$(dirname "$0")/.."
mkdir -p release
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
make -C "$KERNEL" ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}" \
	INSTALL_MOD_PATH="$TMP" INSTALL_MOD_STRIP=1 modules_install > /dev/null
VER=$(cat "$KERNEL/include/config/kernel.release")
rm -f "$TMP/lib/modules/$VER/build" "$TMP/lib/modules/$VER/source"
tar -C "$TMP/lib/modules" --sort=name --owner=0 --group=0 --numeric-owner --mode=u=rwX,go=rX \
	--mtime="@$(git -C "$KERNEL" log -1 --format=%ct)" -c "$VER" | gzip -9 -n > release/modules.tar.gz
ls -la release/modules.tar.gz
