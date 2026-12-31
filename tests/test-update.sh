#!/bin/bash
# Tests cloudkey-update against a simulated boot partition and release server.
set -u
U=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-update")
W=$(mktemp -d) || exit 1; SRV=
trap 'trap "" INT TERM HUP; [ -z "$SRV" ] || kill $SRV; rm -rf "$W"' EXIT
trap 'exit 1' INT TERM HUP
FAIL=0; PORT=18766; OFF=524288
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
sleep 1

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
# --- Incomplete modules of the installed kernel: report them, ask before replacing files ---
M='$D/usr/lib/modules/7.3.1-new'
broken() { device; run -y; rm "$D/usr/lib/modules/7.3.1-new/modules.dep"; echo own > "$D/usr/lib/modules/7.3.1-new/own"; }
broken; run --check; ok "check reports incomplete modules and changes nothing" '[ $RC = 0 ] && grep -q "modules are missing or incomplete" $W/out && ! mod 7.3.1-new && [ -f '"$M"'/own ]'
run; ok "incomplete modules: without confirmation nothing is replaced" '[ $RC != 0 ] && [ -f '"$M"'/own ] && ! mod 7.3.1-new && has new'
echo y > "$W/yes"; IN=$W/yes run; ok "incomplete modules: replaced after confirmation" '[ $RC = 0 ] && mod 7.3.1-new && [ ! -e '"$M"'/own ]'
broken; run -y; ok "incomplete modules: -y does not ask" '[ $RC = 0 ] && mod 7.3.1-new && has new'
broken; cp "$L/boot.img" "$W/boot.img"; run -y --file "$W/boot.img"; ok "incomplete modules without an archive are reported" '[ $RC = 0 ] && grep -q "modules are missing or incomplete" $W/out && grep -q -- "--file $W/boot.img" $W/out && [ -f '"$M"'/own ]'
rm -r "$D/usr/lib/modules/7.3.1-new"; run; ok "missing directory: modules are added without a question" '[ $RC = 0 ] && mod 7.3.1-new'
run --check; ok "check with complete modules: no warning" '[ $RC = 0 ] && grep -q "Already installed" $W/out && ! grep -q incomplete $W/out'
device; mkdir -p "$D/usr/lib/modules/7.3.1-new"; echo own > "$D/usr/lib/modules/7.3.1-new/own"; run; ok "new kernel: the question mentions existing modules" '[ $RC != 0 ] && same && grep -q "are replaced" $W/out && [ -f '"$M"'/own ]'
device; run -y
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
# --- Root argument: a system on a partition of its own must not fall back to the eMMC ---
DEF="console=ttyMSM0,115200n8 earlycon root=PARTLABEL=appdata rootwait rw"
cmdline() {	# source, target, command line: Linux image with a command line in its header
	python3 -c 'import sys; d=bytearray(open(sys.argv[1],"rb").read()); d[64:576]=sys.argv[3].encode().ljust(512,b"\0"); d[576:608]=bytes(range(1,33)); open(sys.argv[2],"wb").write(d)' "$@"
}
rootdev() { device; printf '%s\n' "$1" > "$D/proc/cmdline"; }	# command line of the running kernel
want() { cmdline "$W/rel" "$W/want" "$1"; }	# expected image, everything else must stay the same
cmdline "$W/new" "$W/rel" "$DEF"; mkdir -p "$W/r"; full "$W/rel" "$W/r/boot.img"
rootdev "$DEF"; run -y --file "$W/r/boot.img"; ok "standard root: image unchanged" '[ $RC = 0 ] && has rel && ! grep -qi "root" $W/out'
rootdev "a=1 ${DEF/appdata/ssdroot} b"; run -y --file "$W/r/boot.img"; want "${DEF/appdata/ssdroot}"; ok "own root partition is kept, nothing else changes" '[ $RC = 0 ] && has want && lk2nd && grep -q "Keeping root=PARTLABEL=ssdroot" $W/out'
run -y --file "$W/r/boot.img"; ok "own root: second run is already installed" '[ $RC = 0 ] && grep -q "Already installed" $W/out && has want'
run --rollback -y; ok "own root: rollback is exact" '[ $RC = 0 ] && same'
rootdev "${DEF/appdata/ssdroot}"; run --check --file "$W/r/boot.img"; ok "own root: check writes nothing" '[ $RC = 0 ] && same'
P=root=PARTUUID=0a1b2c3d-1111-2222-3333-444455556666; rootdev "$P rw"; run -y --file "$W/r/boot.img"; want "${DEF/root=PARTLABEL=appdata/$P}"; ok "longer root argument" '[ $RC = 0 ] && has want'
rootdev "root=/dev/sda2 rw"; run -y --file "$W/r/boot.img"; want "${DEF/PARTLABEL=appdata//dev/sda2}"; ok "shorter root argument" '[ $RC = 0 ] && has want'
rootdev "root=PARTLABEL=appdata root=PARTLABEL=last xroot=PARTLABEL=no"; run -y --file "$W/r/boot.img"; want "${DEF/appdata/last}"; ok "the last root argument counts, as in the kernel" '[ $RC = 0 ] && has want'
rootdev "${DEF/appdata/ssdroot}"; run -y --default-root --file "$W/r/boot.img"; ok "--default-root returns to the standard" '[ $RC = 0 ] && has rel'
cmdline "$W/new" "$W/own" "root=PARTLABEL=other rw"; mkdir -p "$W/o"; full "$W/own" "$W/o/boot.img"
rootdev "${DEF/appdata/ssdroot}"; run -y --file "$W/o/boot.img"; ok "an image with its own root is not changed" '[ $RC = 0 ] && has own'
rootdev 'root="PARTLABEL=a b" rw'; run -y --file "$W/r/boot.img"; ok "unknown root format: warning, update continues" '[ $RC = 0 ] && has rel && grep -q "WARNING" $W/out'
rootdev "rw"; run -y --file "$W/r/boot.img"; ok "no root argument: warning, update continues" '[ $RC = 0 ] && has rel && grep -q "WARNING" $W/out'
LONG=$(printf 'x%.0s' $(seq 440)); cmdline "$W/new" "$W/long" "$LONG root=PARTLABEL=appdata"; mkdir -p "$W/l"; full "$W/long" "$W/l/boot.img"
rootdev "$P$P"; run -y --file "$W/l/boot.img"; ok "command line too long: warning, image unchanged" '[ $RC = 0 ] && has long && grep -q "WARNING" $W/out'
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
kill $SRV; wait $SRV 2>/dev/null; SRV=; device; run -y; no "server not reachable"
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
