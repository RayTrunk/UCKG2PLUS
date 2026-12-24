#!/bin/bash
# Tests cloudkey-config against a simulated system and answers.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-config")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0; export W
whiptail() {	# answers come from $W/answers: "-" = No/Cancel, "!" = connection lost
	local a="$*" ans
	echo "$a" >> "$W/shown"
	case "$a" in *--msgbox*|*--infobox*) return 0 ;; esac
	read -r ans < "$W/answers" || { echo "no answer left for: $a" >> "$W/shown"; return 9; }
	sed -i 1d "$W/answers"
	[ "$ans" != - ] || return 1
	[ "$ans" != ! ] || return 255
	case "$a" in *--yesno*) return 0 ;; esac
	printf '%s' "$ans" >&2
}
log() { echo "$*" >> "$W/log"; }
ip() { case "$*" in *addr*) echo "2: eth0    inet 192.0.2.50/24 brd 192.0.2.255" ;; *route*) echo "default via 192.0.2.1 proto dhcp" ;; esac; }
resolvectl() { echo "Link 2 (eth0): 192.0.2.1"; }
systemctl() { log systemctl "$@"; }
systemd-run() { log systemd-run "$@"; }
networkctl() { log networkctl "$@"; }
hostnamectl() { echo "$2" > "$W/r/etc/hostname"; }
timedatectl() {
	case "$1" in
		list-timezones) printf '%s\n' Africa/Abidjan Europe/Berlin Europe/Vienna UTC ;;
		show) echo Etc/UTC ;;
		set-timezone) log timezone "$2" ;;
	esac
}
sh() { if [ "$1" = -c ]; then shift; bash -c "$@"; else command sh "$@"; fi; }
apt-get() { log apt-get "$@"; [ "$1" = update ] && return 0; mkdir -p "$W/r/usr/share/i18n"; printf 'de_DE.UTF-8 UTF-8\nde_DE ISO-8859-1\nen_US.UTF-8 UTF-8\n' > "$W/r/usr/share/i18n/SUPPORTED"; printf '# de_DE.UTF-8 UTF-8\n# en_US.UTF-8 UTF-8\n' > "$W/r/etc/locale.gen"; }
locale-gen() { log locale-gen; }
update-locale() { mkdir -p "$W/r/etc/default"; echo "$1" > "$W/r/etc/default/locale"; }
passwd() { log passwd "$@"; }
clear() { :; }
cloudkey-ssd() { echo "Debian is running from the eMMC."; log cloudkey-ssd "$@"; }
cloudkey-wifi() { log cloudkey-wifi "$@"; }
cloudkey-update() { log cloudkey-update "$@"; }
cloudkey-blue() { log cloudkey-blue "$@"; }
cloudkey-video() {
	if [ "${1:-}" != --status ]; then log cloudkey-video "$@"; return; fi
	[ -n "${VIDEO:-}" ] && echo "Video: on (decoder /dev/video0, encoder /dev/video1)" || { echo "Video: off"; return 1; }
}
cloudkey-led() { [ $# = 0 ] || log cloudkey-led "$@"; echo "LEDs: on, brightness 128"; }
export -f sh cloudkey-video cloudkey-led cloudkey-blue whiptail log ip resolvectl systemctl systemd-run networkctl hostnamectl timedatectl apt-get locale-gen update-locale passwd clear cloudkey-ssd cloudkey-wifi cloudkey-update
setup() {
	rm -rf "$W/r" "$W/shown" "$W/log"; export CK_TESTROOT=$W/r
	mkdir -p "$W"/r/sys/class/net/{eth0/device,wlan0/device,wlan0/phy80211,lo} "$W"/r/{etc/systemd/network,proc}
	echo 1 | tee "$W/r/sys/class/net/eth0/type" "$W/r/sys/class/net/wlan0/type" > /dev/null; echo 772 > "$W/r/sys/class/net/lo/type"
	echo cloudkey > "$W/r/etc/hostname"; printf '127.0.0.1\tlocalhost\n127.0.1.1\tcloudkey\n' > "$W/r/etc/hosts"
	echo "root=x" > "$W/r/proc/cmdline"
	L=$W/r/etc/systemd/network/10-cloudkey-lan.network; SV=$W/r/var/lib/cloudkey/lan.network.old
}
run() { printf '%s\n' "$@" > "$W/answers"; OUT=$(bash "$S" ${OPT:-} 2>&1 < /dev/null); RC=$?; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (rc=$RC)"; tail -4 "$W/shown" 2>/dev/null; tail -4 "$W/log" 2>/dev/null; tail -3 <<< "$OUT"; FAIL=1; fi; }
shown() { grep -qF -- "$1" "$W/shown"; }
logged() { grep -qsF -- "$1" "$W/log"; }
FIXED=$'Name=eth0\n\n[Network]\nAddress=192.0.2.10/24\nGateway=192.0.2.1\nDNS=192.0.2.1\nDNS=9.9.9.9'

setup; run 2 2 192.0.2.10/24 192.0.2.1 "192.0.2.1 9.9.9.9" yes yes -
check "fixed address for the built-in card" '[ $RC = 0 ] && grep -qzF "$FIXED" $L'
check "suggestions from the current setting" 'shown "inputbox Address with prefix length, e.g. 192.168.1.20/24: 10 72 192.0.2.50/24" && shown "Gateway (router): 10 72 192.0.2.1"'
check "revert timer is set, then stopped when kept" 'logged "systemd-run -q --unit=cloudkey-lan-revert --on-active=180 /usr/local/sbin/cloudkey-config --revert-network" && logged "systemctl stop cloudkey-lan-revert.timer" && [ ! -e $SV ]'
check "network is reconfigured" 'logged "networkctl reload" && logged "networkctl reconfigure eth0"'
setup; run 2 2 300.1.1.1/24 192.0.2.10 192.0.2.10/33 192.0.2.10/24 10.0.0.1 192.0.2.10 192.0.2.1 "1.2.3" "192.0.2.1" yes yes -
check "invalid entries are asked again" 'grep -q Address=192.0.2.10/24 $L && [ "$(grep -c "not an address" $W/shown)" = 3 ] && [ "$(grep -c "same network" $W/shown)" = 2 ] && shown "one or more addresses"'
setup; run 2 2 192.0.2.10/24 192.0.2.1 192.0.2.1 yes - -
check "not kept: back to DHCP at once" '[ ! -e $L ] && [ ! -e $SV ] && shown "previous LAN setting was restored"'
setup; run 2 2 192.0.2.10/24 192.0.2.1 192.0.2.1 yes !
check "connection lost: the timer decides" '[ $RC = 0 ] && [ -f $L ] && [ "$(cat $SV)" = none ]'
OPT=--revert-network run; check "timer restores DHCP" '[ $RC = 0 ] && [ ! -e $L ] && [ ! -e $SV ]'
setup; run 2 2 192.0.2.10/24 192.0.2.1 192.0.2.1 yes yes -; cp $L $W/fixed; run 2 1 !
check "back to DHCP keeps the fixed setting until confirmed" '[ ! -e $L ] && cmp -s $SV $W/fixed'
run yes -; check "a pending change is asked for at the start" '[ ! -e $L ] && [ ! -e $SV ]'
setup; run 2 2 192.0.2.10/24 192.0.2.1 192.0.2.1 yes yes -; cp $L $W/fixed; run 2 2 192.0.2.11/24 192.0.2.1 192.0.2.1 yes !; OPT=--revert-network run
check "timer restores a previous fixed address" 'cmp -s $L $W/fixed && [ ! -e $SV ]'
setup; run 2 2 192.0.2.10/24 192.0.2.1 192.0.2.1 - -; check "nothing changes without confirmation" '[ ! -e $L ] && [ ! -e $SV ] && ! logged systemd-run'
setup; run 1 1 "bad_name" "-start" "ck-server1" - -
check "device name" '[ "$(cat $W/r/etc/hostname)" = ck-server1 ] && grep -qx "127.0.1.1	ck-server1" $W/r/etc/hosts && [ "$(grep -c "not a valid name" $W/shown)" = 2 ]'
setup; run 1 3 Europe Europe/Berlin - -; check "time zone" 'logged "timezone Europe/Berlin" && ! shown "Africa/Abidjan "'
setup; run 1 3 UTC - -; check "time zone UTC" 'logged "timezone UTC"'
setup; run 1 4 'a;b' "ptbtime1.ptb.de ptbtime2.ptb.de" - -
check "time servers" 'grep -qx "NTP=ptbtime1.ptb.de ptbtime2.ptb.de" $W/r/etc/systemd/timesyncd.conf.d/cloudkey.conf && logged "systemctl restart systemd-timesyncd" && shown "Only names"'
run 1 4 "" - -; check "empty: back to the servers of Debian" '[ ! -e $W/r/etc/systemd/timesyncd.conf.d/cloudkey.conf ]'
setup; run 1 5 yes de_DE.UTF-8 - -
check "language" 'logged "apt-get update -q" && [ "$(grep -n "apt-get" $W/log | head -1 | grep -c update)" = 1 ] && logged "apt-get install -y locales" && grep -qx "de_DE.UTF-8 UTF-8" $W/r/etc/locale.gen && grep -qx "# en_US.UTF-8 UTF-8" $W/r/etc/locale.gen && grep -qx LANG=de_DE.UTF-8 $W/r/etc/default/locale && logged locale-gen && ! shown "ISO-8859-1"'
setup; SUDO_USER=root run 1 2 nobody_xyz - -; check "unknown user" 'shown "There is no user" && ! logged passwd'
setup; SUDO_USER=root run 1 2 root - -; check "password" 'logged "passwd root"'
setup; run 5 6 yes - -; check "disconnect the battery" 'logged "cloudkey-update --no-battery"'
setup; echo "root=x ck_gpio_battery.disconnect=1" > $W/r/proc/cmdline; run 5 6 yes - -; check "use the battery again" 'logged "cloudkey-update --battery"'
setup; run 5 2 - -; check "Bluetooth menu" 'logged cloudkey-blue'
setup; run 5 7 2 - -; check "LEDs dim" 'logged "cloudkey-led on 20" && shown "Front LEDs: on, brightness 128"'
setup; run 5 7 1 - -; check "LEDs off" 'logged "cloudkey-led off"'
setup; run 5 7 - - -; check "LEDs unchanged" '! logged cloudkey-led'
setup; run 5 8 yes - -; check "video turned on" 'logged "cloudkey-video"'
setup; run 5 8 - - -; check "video stays off" '! logged cloudkey-video'
setup; export VIDEO=1; run 5 8 - -; unset VIDEO; check "video is on" '! logged cloudkey-video && shown "Video: on"'
setup; run 3 4 1 - -; check "WiFi and storage call the other programs" 'logged cloudkey-wifi && logged "cloudkey-ssd --status" && logged "cloudkey-ssd" && [ "$(grep -c cloudkey-ssd $W/log)" = 3 ]'
setup; rm -r "$W/r/sys/class/net/eth0"; run 2 -; check "without a network card" 'shown "No network card found"'
OPT=--foo run; check "unknown option" '[ $RC = 2 ]'
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
