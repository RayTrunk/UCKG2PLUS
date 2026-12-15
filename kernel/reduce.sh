#!/bin/bash
# Creates .config for the Cloud Key from the arm64 defconfig based config of msm8953-mainline:
# drops all modules, other SoCs and unused buses, then adds features.config.
# Usage (in the kernel tree): reduce.sh BASE_CONFIG   (the released "config" also works)
set -euo pipefail
DIR=$(realpath "$(dirname "$0")")
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}
sed -E 's/^(CONFIG_\w+)=m$/# \1 is not set/' "$1" > .config
OFF=$(sed -nE 's/^config (ARCH_\w+)$/\1/p' arch/arm64/Kconfig.platforms | grep -vx ARCH_QCOM)
for o in $OFF ACPI XEN EFI VIRTUALIZATION NUMA PCI MTD ATA SCSI_LOWLEVEL SCSI_SAS_LIBSAS SCSI_UFSHCD; do
	echo "# CONFIG_$o is not set"
done >> .config
cat "$DIR/features.config" >> .config
make olddefconfig > /dev/null 2>&1
grep -E '^CONFIG_' "$DIR/features.config" | while IFS== read -r o v; do	# everything accepted?
	if [ "$v" = n ]; then ! grep -q "^$o=" .config; else grep -qx "$o=$v" .config; fi ||
		echo "not set as requested: $o=$v, is: $(grep -E "^(# )?$o[ =]" .config || echo missing)"
done
