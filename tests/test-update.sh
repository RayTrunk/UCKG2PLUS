#!/bin/bash
# Tests cloudkey-update against a simulated boot partition and release server.
set -u
U=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-update")
W=$(mktemp -d); FAIL=0; PORT=18766; OFF=524288
L=$W/srv/releases/download/v2; mkdir -p "$L"
linux() {	# file, version: Android header page, gzip kernel, trailing DTB
	{ printf 'Linux version %s (x@y)\0' "$2"; head -c 300000 /dev/urandom; } | gzip -c > "$1.k"
	head -c 5000 /dev/urandom >> "$1.k"
	python3 -c 'import sys,struct; k=open(sys.argv[1]+".k","rb").read()
open(sys.argv[1],"wb").write((b"ANDROID!"+struct.pack("<I",len(k))).ljust(4096,b"\0")+k)' "$1"
}
full() { { printf 'ANDROID!'; head -c $((OFF - 8)) /dev/urandom; cat "$1"; } > "$2"; }
linux "$W/old" 7.3.0-old; linux "$W/new" 7.3.1-new; linux "$W/nob" 7.3.1-new
full "$W/new" "$L/boot.img"; full "$W/nob" "$L/boot-nobatt.img"
mods() { mkdir -p "$W/m/$1"; echo "$1" > "$W/m/$1/modules.dep"; tar -czf "$2" -C "$W/m" "$1"; }	# version, archive
mods 7.3.1-new "$L/modules.tar.gz"; mods 7.3.9-other "$W/other.tar.gz"
(cd "$L" && sha256sum boot.img boot-nobatt.img modules.tar.gz > SHA256SUMS)
cat > "$W/srv.py" <<'P'
import http.server,sys
class H(http.server.SimpleHTTPRequestHandler):
    def redir(self):
        if self.path=="/releases/latest":
            self.send_response(302); self.send_header("Location","/releases/tag/v2"); self.end_headers(); return True
        if self.path=="/releases/tag/v2":
            self.send_response(200); self.send_header("Content-Length","0"); self.end_headers(); return True
    def do_GET(self):
        self.redir() or super().do_GET()
    def log_message(self,*a): pass
http.server.HTTPServer(("127.0.0.1",int(sys.argv[1])),lambda *a:H(*a,directory=sys.argv[2])).serve_forever()
P
python3 "$W/srv.py" $PORT "$W/srv" & SRV=$!
trap 'kill $SRV' EXIT; sleep 1

device() {	# cmdline, compatible, partition size
	D=$(mktemp -d -p "$W"); mkdir -p "$D"/{proc/device-tree,dev/disk/by-partlabel}
	echo "root=x ${1:-}" > "$D/proc/cmdline"
	printf '%s\0qcom,apq8053\0' "${2:-ubnt,uck-g2-plus}" > "$D/proc/device-tree/compatible"
	B=$D/dev/disk/by-partlabel/boot
	full "$W/old" "$B"; head -c "${3:-1000000}" /dev/zero >> "$B"; cp "$B" "$D/orig"
}
run() { CK_TESTROOT=$D CK_URL=http://127.0.0.1:$PORT bash "$U" "$@" > "$W/out" 2>&1 < "${IN:-/dev/null}"; RC=$?; }
has() { cmp -s -n "$(stat -c %s "$W/$1")" "$W/$1" <(tail -c +$((OFF + 1)) "$B"); }
lk2nd() { cmp -s -n $OFF "$B" "$D/orig"; }
mod() { [ "$(cat "$D/usr/lib/modules/$1/modules.dep" 2>/dev/null)" = "$1" ]; }
same() { cmp -s "$B" "$D/orig"; }
ok() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1 (rc=$RC)"; tail -4 "$W/out"; FAIL=1; fi; }

device; run --check; ok "check reports an update and writes nothing" '[ $RC = 0 ] && grep -q 7.3.1-new $W/out && grep -q available $W/out && same'
run; ok "without confirmation nothing is written" '[ $RC != 0 ] && same'
run -y; ok "update writes the kernel and keeps lk2nd" '[ $RC = 0 ] && has new && lk2nd'
ok "partition size unchanged" '[ $(stat -c %s $B) = $(stat -c %s $D/orig) ]'
ok "modules of the new kernel are installed" 'mod 7.3.1-new && [ ! -e $D/usr/lib/modules/.new ]'
rm -r "$D/usr/lib/modules/7.3.1-new"; run -y; ok "missing modules are added" '[ $RC = 0 ] && mod 7.3.1-new && has new'
run -y; ok "second run: already installed" '[ $RC = 0 ] && grep -q "Already installed" $W/out'
run -y --force; ok "force rewrites the same kernel" '[ $RC = 0 ] && grep -q Done $W/out && has new'
run --rollback -y; ok "rollback still restores the old kernel exactly" '[ $RC = 0 ] && same'
run --rollback -y; ok "second rollback returns to the new kernel" '[ $RC = 0 ] && has new && lk2nd'
device "ck_gpio_battery.disconnect=1"; run -y; ok "disconnected battery stays disconnected" '[ $RC = 0 ] && has nob'
device "ck_gpio_battery.disconnect=1"; run -y --battery; ok "--battery selects the normal image" '[ $RC = 0 ] && has new'
device; run -y --file "$L/boot-nobatt.img"; ok "local file" '[ $RC = 0 ] && has nob && lk2nd'
cp "$L/boot.img" "$W/boot.img"; device; run -y --file "$W/boot.img"; ok "local file without modules" '[ $RC = 0 ] && has new && grep -q "no modules" $W/out'
device; mkdir -p "$D"/usr/lib/modules/{7.1.0-ck1,other}; run -y; ok "only outdated Cloud Key modules are removed" '[ ! -e $D/usr/lib/modules/7.1.0-ck1 ] && [ -d $D/usr/lib/modules/other ]'
device; mkdir -p "$D/mnt/emmc/var/lib"; run -y; ok "previous kernel is copied to the eMMC" '[ $RC = 0 ] && cmp -s $D/mnt/emmc/var/lib/cloudkey/boot-previous.img $D/var/lib/cloudkey/boot-previous.img'
echo y > "$W/yes"; device; IN=$W/yes run; ok "interactive confirmation" '[ $RC = 0 ] && has new'
no() { ok "$1" '[ $RC != 0 ] && same'; }
device; run --rollback -y; no "rollback without a previous kernel"
device; run -y --file "$W/new"; no "image without lk2nd is rejected"
cp "$W/other.tar.gz" "$W/modules.tar.gz"; device; run -y --file "$W/boot.img"; no "modules of another kernel are rejected"
head -c 500 /dev/urandom > "$W/modules.tar.gz"; device; run -y --file "$W/boot.img"; no "damaged modules are rejected"; rm "$W/modules.tar.gz"
head -c 600000 "$L/boot.img" > "$W/short"; device; run -y --file "$W/short"; no "truncated image is rejected"
device; run -y --file /nonexistent; no "missing file"
device "" other,board; run -y; no "wrong device"
device "" ubnt,uck-g2-plus 0; { printf 'ANDROID!'; head -c $((OFF + 1000)) /dev/zero; } > "$B"; cp "$B" "$D/orig"; run -y; no "image larger than the partition"
printf x | dd of="$L/boot.img" bs=1 seek=600000 conv=notrunc status=none; device; run -y; no "corrupted download"
kill $SRV; wait $SRV 2>/dev/null; device; run -y; no "server not reachable"
trap - EXIT
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
