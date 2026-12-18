#!/bin/bash
# Builds a static whiptail for the Ubiquiti recovery (aarch64, only BusyBox there) and the terminal
# descriptions it needs, from the Debian 13 source and packages. Output: release/whiptail,
# release/terminfo.tar.gz and release/whiptail-SOURCES.txt (GPL/LGPL: where the sources are).
# Usage: tools/build-whiptail.sh   (needs mmdebstrap and qemu-user, no root)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p release
OUT=$(realpath release)
TMP=$(mktemp -d -p /var/tmp); trap 'rm -rf "$TMP"' EXIT
chmod 755 "$TMP"
cat > "$TMP/build" <<'B'
set -e
cd /root
apt-get source -q newt > /dev/null 2>&1
cd newt-*/
./configure -q --without-tcl --without-python --disable-nls > /dev/null
gcc -Os -D_GNU_SOURCE -static -o /root/whiptail whiptail.c dialogboxes.c -I. -lnewt -lslang -lpopt -lm
strip /root/whiptail
cd /
tar -czf /root/terminfo.tar.gz --owner=0 --group=0 $(for t in linux vt100 vt102 vt220 ansi xterm xterm-color xterm-256color screen screen-256color tmux tmux-256color putty putty-256color; do
	find usr/share/terminfo lib/terminfo -name $t 2>/dev/null | head -1; done)
dpkg-query -W -f='${source:Package} ${source:Version}\n' libnewt0.52 libslang2 libpopt0 libc6 ncurses-base ncurses-term | sort -u > /root/versions
B
mmdebstrap --mode=unshare --arch=arm64 --variant=apt \
	--include=build-essential,libnewt-dev,libslang2-dev,libpopt-dev,ncurses-base,ncurses-term \
	--customize-hook="upload $TMP/build /root/build" \
	--customize-hook='chroot "$1" sh /root/build' \
	--customize-hook="download /root/whiptail $TMP/whiptail" \
	--customize-hook="download /root/terminfo.tar.gz $TMP/terminfo.tar.gz" \
	--customize-hook="download /root/versions $TMP/versions" \
	trixie /dev/null \
	"deb http://deb.debian.org/debian trixie main" "deb-src http://deb.debian.org/debian trixie main"
install -m 755 "$TMP/whiptail" "$OUT/whiptail"
cp "$TMP/terminfo.tar.gz" "$OUT/"
{
	echo "whiptail and terminfo.tar.gz are built from these Debian 13 source packages:"
	while read -r p v; do echo "  $p $v  https://snapshot.debian.org/package/$p/${v//:/%3A}/"; done < "$TMP/versions"
	echo "Licenses: newt LGPL-2.0, S-Lang GPL-2.0+, popt MIT, glibc LGPL-2.1+, ncurses MIT-style."
	echo "Build script: tools/build-whiptail.sh"
} > "$OUT/whiptail-SOURCES.txt"
ls -la "$OUT/whiptail" "$OUT/terminfo.tar.gz"
cat "$OUT/whiptail-SOURCES.txt"
