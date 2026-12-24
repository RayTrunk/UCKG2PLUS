#!/bin/bash
# Tests cloudkey-video against a simulated system. The package is replaced by a generated file.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-video")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0; export W
python3 - "$W" "$S" <<'PY' || exit 1
# Parts with the same layout as the real package, and a copy of the program with their lengths and checksums
import hashlib, os, re, sys, zlib
w, s = sys.argv[1:]; src = open(s, encoding="utf-8").read(); os.makedirs(w + "/want")
b02 = os.urandom(300) * 3013 + b"end"; b02 = b02[:904196]
b02 += b"x" * (904196 - len(b02))
f1 = os.urandom(500) * 480; f1 = f1.ljust(236844 + 6600, b"y"); f2 = os.urandom(28000).ljust(29088 + 6812, b"z")
z = [zlib.compress(b02[i:i + 262144], 9) for i in range(0, 904196, 262144)] + [zlib.compress(f1, 9)]
p2 = zlib.compress(f2, 9); p1 = b"".join(z)
files = {"venus.b00": f1[236632:236844], "venus.b01": f1[236844:243444], "venus.b02": b02,
         "venus.b03": f2[:29056], "venus.b04": f2[29056:29088], "venus.mdt": f2[29088:35900]}
for n, d in files.items():
    open(f"{w}/want/{n}", "wb").write(d)
    src, k = re.subn(r"[0-9a-f]{64}  " + re.escape(n), hashlib.sha256(d).hexdigest() + "  " + n, src); assert k == 1, n
old = [133411, 145188, 139023, 53595, 75496]; o = 0; off = 0
for a, c in zip(old, z):
    t = f'block "$T/1" {o} {a}'; assert src.count(t) == 1, t
    src = src.replace(t, f'block "$T/1" {off} {len(c)}'); o += a; off += len(c)
for a, b in ((f"35148096 {o}", f"35148096 {len(p1)}"), ("37612985 62729", f"37612985 {len(p2)}"), ('block "$T/2" 0 62729', f'block "$T/2" 0 {len(p2)}')):
    assert src.count(a) == 1, a; src = src.replace(a, b)
open(w + "/part35148096", "wb").write(p1); open(w + "/part37612985", "wb").write(p2)
open(w + "/prog", "w", encoding="utf-8", newline="\n").write(src)
PY
modprobe() { return "${NOMOD:-0}"; }
curl() {
	local o="" r="" i
	[ -z "${NONET:-}" ] || return 22
	for i in $(seq $#); do case "${!i}" in -o) i=$((i + 1)); o=${!i} ;; -r) i=$((i + 1)); r=${!i} ;; esac; done
	echo "$r" >> "$W/curl"; cp "$W/part${r%-*}" "$o"
	[ -z "${DAMAGED:-}" ] || printf 'xxxx' | dd of="$o" bs=1 seek=5000 conv=notrunc status=none
}
sleep() {	# the devices appear after a moment if the driver was bound
	[ ! -s "$CK_TESTROOT/sys/bus/platform/drivers/qcom-venus/bind" ] || devices
}
devices() {
	local d=$CK_TESTROOT/sys/class/video4linux
	mkdir -p "$d"/video{0,1,2}; echo "USB camera" > "$d/video0/name"
	echo qcom-venus-encoder > "$d/video1/name"; echo qcom-venus-decoder > "$d/video2/name"
}
export -f modprobe curl sleep devices
setup() { rm -rf "$W/r" "$W/curl"; export CK_TESTROOT=$W/r; mkdir -p "$W/r/usr/lib/firmware" "$W/r/sys/bus/platform/drivers/qcom-venus"; : > "$W/r/sys/bus/platform/drivers/qcom-venus/bind"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAIL=1; fi; }
run() { OUT=$(bash "$W/prog" "$@" 2>&1); RC=$?; }
FW=$W/r/usr/lib/firmware/updates

setup; run --status
check "status: off" '[ $RC = 1 ] && [ "$OUT" = "Video: off" ]'
setup; run
check "install: all files are identical" '[ $RC = 0 ] && diff -r $W/want $FW'
check "driver started" '[ "$(cat $W/r/sys/bus/platform/drivers/qcom-venus/bind)" = 1d00000.venus ]'
check "the devices are found, not the camera" 'grep -q "decoder /dev/video2, encoder /dev/video1" <<< "$OUT"'
check "only two small parts are loaded" '[ "$(wc -l < $W/curl)" = 2 ]'
run --status
check "status: on" '[ $RC = 0 ] && grep -q "Video: on" <<< "$OUT"'
rm "$W/curl"; run
check "second run: no download" '[ $RC = 0 ] && [ ! -e $W/curl ]'
echo x > "$FW/venus.b01"; run
check "damaged file is replaced" '[ $RC = 0 ] && diff -r $W/want $FW'
mkdir -p "$FW"; echo keep > "$FW/wcnss.mdt"; run --remove
check "remove: the WiFi firmware stays" '[ $RC = 0 ] && [ "$(ls $FW)" = wcnss.mdt ]'
setup; export DAMAGED=1; run; unset DAMAGED
check "damaged download: nothing installed" '[ $RC = 1 ] && [ ! -e $FW ] && grep -q "nothing was installed" <<< "$OUT"'
setup; export NONET=1; run; unset NONET
check "no network: nothing installed" '[ $RC = 1 ] && [ ! -e $FW ] && grep -q "Download failed" <<< "$OUT"'
setup; export NOMOD=1; run; unset NOMOD
check "old kernel" '[ $RC = 1 ] && [ ! -e $FW ] && grep -q "does not support" <<< "$OUT"'
run --foo
check "unknown option" '[ $RC = 2 ]'
exit $FAIL
