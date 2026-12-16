#!/bin/bash
# Tests cloudkey-bluetooth against a simulated system.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-bluetooth")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0
NV=wlan/prima/WCNSS_qcom_wlan_nv.bin
modprobe() { return "${NOMOD:-0}"; }
mount() { [ -z "${NOSTOCK:-}" ] && cp -r "$W/stock/." "${@: -1}"; }
umount() { rm -rf "${1:?}"/*; }
sleep() { :; }
export -f modprobe mount umount sleep; export W
setup() {
	rm -rf "$W/r" "$W/stock"; export CK_TESTROOT=$W/r
	mkdir -p "$W/stock/usr/lib/firmware/wlan/prima" "$W"/r/{run,dev/disk/by-partlabel,usr/lib/firmware} \
		"$W/r/sys/module/firmware_class/parameters" "$W/r/sys/class/bluetooth" \
		"$W"/r/sys/class/remoteproc/remoteproc{0,1}/device/of_node "$W/r/sys/devices/a204000.remoteproc/smd-edge/hci0"
	for f in wcnss.mdt wcnss.b00 wcnss.b12 $NV; do echo "$f" > "$W/stock/usr/lib/firmware/$f"; done
	touch "$W/r/dev/disk/by-partlabel/rootfs" "$W/r/sys/module/firmware_class/parameters/path"
	printf 'qcom,other\0' > "$W/r/sys/class/remoteproc/remoteproc0/device/of_node/compatible"
	printf 'qcom,pronto-v3-pil\0qcom,pronto\0' > "$W/r/sys/class/remoteproc/remoteproc1/device/of_node/compatible"
	echo offline | tee "$W"/r/sys/class/remoteproc/remoteproc{0,1}/state > /dev/null
	ln -s "$W/r/sys/devices/a204000.remoteproc/smd-edge/hci0" "$W/r/sys/class/bluetooth/hci0"
}
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAIL=1; fi; }
run() { OUT=$(bash "$S" "$@" 2>&1); RC=$?; }
ST=$W/r/sys/class/remoteproc
FW=$W/r/usr/lib/firmware/updates

setup; run --try
check "try: started" '[ $RC = 0 ] && [ "$(cat $ST/remoteproc1/state)" = start ] && [ "$(cat $ST/remoteproc0/state)" = offline ]'
check "try: firmware only in /run" '[ -f $W/r/run/cloudkey-firmware/wcnss.b12 ] && [ ! -e $FW ] && [ "$(cat $W/r/sys/module/firmware_class/parameters/path)" = $W/r/run/cloudkey-firmware ]'
setup; run
check "install: permanent" '[ $RC = 0 ] && [ -f $FW/wcnss.mdt ] && [ -f $FW/wcnss.b00 ] && [ -f $FW/$NV ] && [ ! -s $W/r/sys/module/firmware_class/parameters/path ]'
check "stock system unmounted" '[ ! -e $W/r/run/cloudkey-stock ]'
run --remove
check "remove: nothing left" '[ $RC = 0 ] && [ ! -e $FW ] && [ -d $W/r/usr/lib/firmware ]'
setup; ln -sfn "$W/r/sys" "$W/r/sys/class/bluetooth/hci0"; run --try
check "a USB adapter is not mistaken for it" '[ $RC = 1 ]'
setup; rm "$W/stock/usr/lib/firmware/wcnss.mdt"; run
check "no firmware: not started" '[ $RC = 1 ] && [ "$(cat $ST/remoteproc1/state)" = offline ]'
setup; NOSTOCK=1 run
check "stock system unreadable" '[ $RC = 1 ] && [ "$(cat $ST/remoteproc1/state)" = offline ]'
setup; export NOMOD=1; run; unset NOMOD
check "old kernel" '[ $RC = 1 ] && grep -q "does not support" <<< "$OUT"'
run --foo
check "unknown option" '[ $RC = 2 ]'
exit $FAIL
