#!/bin/bash
# Tests cloudkey-wifi against simulated adapters and answers.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-wifi")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0; export W
whiptail() {	# answers come from $W/answers, "-" = cancel
	local a="$*" ans
	echo "$a" >> "$W/shown"
	case "$a" in *--msgbox*|*--infobox*) return 0 ;; esac
	read -r ans < "$W/answers" || { echo "no answer left for: $a" >> "$W/shown"; return 9; }
	sed -i 1d "$W/answers"
	[ "$ans" != - ] || return 1
	case "$a" in *--yesno*) return 0 ;; esac
	printf '%s' "$ans" >&2
}
iw() {
	case "$*" in
		*" scan") cat "$W/scan" ;;
		*" info") echo "$CIPHERS" ;;
		*" link") if [ -f "$W/up" ]; then printf 'Connected to 00 (on wlan0)\n\tSSID: %s\n\tfreq: 2472.0\n\tsignal: -50 dBm\n\ttx bitrate: 90.0 MBit/s\n' "$(cat "$W/up")"; else echo "Not connected."; fi ;;
	esac
}
ip() { case "$*" in *"-o addr"*) [ ! -f "$W/up" ] || [ -n "${NOIP:-}" ] || echo "3: wlan0 inet 10.0.0.5/24 brd x" ;; esac; }
systemctl() {
	echo "$*" >> "$W/sys"
	case "$*" in
		restart*) rm -f "$W/up"; ! grep -q "$GOOD" "$W/r/etc/wpa_supplicant/wpa_supplicant-wlan0.conf" || echo Net > "$W/up" ;;
		disable*) rm -f "$W/up" ;;
	esac
}
journalctl() { [ -z "${WRONG:-}" ] || echo "reason=WRONG_KEY"; }
networkctl() { :; }
sleep() { :; }
cloudkey-bluetooth() { mkdir -p "$W/r/sys/class/net/wlan0/phy80211"; echo 0 > "$W/r/sys/class/net/wlan0/phy80211/index"; }
command -v wpa_passphrase > /dev/null || wpa_passphrase() {
	echo "# reading passphrase from stdin" >&2	# like the real one
	python3 -c 'import sys,hashlib,os
p=sys.stdin.buffer.readline().rstrip(b"\n")
print("network={\n\t#psk=\"x\"\n\tpsk="+hashlib.pbkdf2_hmac("sha1",p,os.fsencode(sys.argv[1]),4096,32).hex()+"\n}")' "$1"
}
export -f whiptail iw ip systemctl journalctl networkctl sleep cloudkey-bluetooth
! declare -F wpa_passphrase > /dev/null || export -f wpa_passphrase
bss() {	# signal, SSID, capability, authentication suites
	printf 'BSS 00:00:00:00:00:00(on wlan0)\n\tfreq: 2412.0\n\tcapability: ESS %s(0x1)\n\tsignal: %s.00 dBm\n\tSSID: %s\n\tCountry: DE\tEnvironment: x\n' "$3" "$1" "$2"
	[ -z "$4" ] || printf '\tRSN:\t * Version: 1\n\t\t * Authentication suites: %s\n' "$4"
}
{
	bss -70 Home Privacy PSK; bss -40 Home Privacy PSK; bss -50 Cafe "" ""; bss -55 New Privacy SAE
	bss -60 Both Privacy "PSK SAE"; bss -61 Corp Privacy "IEEE 802.1X"; bss -62 Old Privacy ""
	bss -63 'M\xc3\xbcller \x1b[31m\x5c$(id)' Privacy PSK; bss -64 '\x00\x00\x00' Privacy PSK; bss -65 "" Privacy PSK
} > "$W/scan"
setup() {
	rm -rf "$W/r" "$W/up" "$W/shown" "$W/sys"; export CK_TESTROOT=$W/r CIPHERS="* CCMP-128 (00-0f-ac:4)" GOOD=ssid=
	mkdir -p "$W/r/sys/class/net/eth0"; cloudkey-bluetooth
	C=$W/r/etc/wpa_supplicant/wpa_supplicant-wlan0.conf; N=$W/r/etc/systemd/network/30-wifi-wlan0.network
}
run() { printf '%s\n' "$@" > "$W/answers"; OUT=$(TERM=linux bash "$S" ${OPT:-} 2>&1 < /dev/null); RC=$?; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (rc=$RC)"; tail -5 "$W/shown" 2>/dev/null; tail -3 <<< "$OUT"; FAIL=1; fi; }
shown() { grep -qF -- "$1" "$W/shown"; }
psk() { wpa_passphrase "$1" <<< "$2" | sed -n 's/^\tpsk=//p'; }
ESC=$'\x1b'

setup; run 1 1 geheim123 -
check "connect to the strongest network" '[ $RC = 0 ] && grep -qx "	ssid=486f6d65" $C && grep -qx "	psk=$(psk Home geheim123)" $C && shown "Address: 10.0.0.5/24"'
check "password not stored or shown, file only for root" '! grep -rq geheim123 $W/r $W/shown && [ "$(stat -c %a $C)" = 600 ]'
check "no messages behind the menu" '! grep -q "reading passphrase" <<< "$OUT"'
check "country from the beacons" 'grep -qx country=DE $C'
check "cable has priority, no waiting at boot" 'grep -q RouteMetric=2048 $N && grep -q RequiredForOnline=no $N && grep -qx Name=wlan0 $N'
check "starts at boot" 'grep -qx "enable wpa_supplicant@wlan0" $W/sys'
check "every network once, hidden ones not listed" '[ "$(grep -F "Choose a network" $W/shown | grep -oE " [0-9]+%" | wc -l)" = 7 ]'
check "security types" 'shown "Open        Cafe" && shown "WPA3        New" && shown "WPA2        Both" && shown "Enterprise  Corp" && shown "WEP         Old"'
check "names cannot contain control characters" 'shown "Müller [31m\\\$(id)" && ! grep -qF "$ESC" $W/shown'
OPT=--status run; check "status" 'grep -q "^Network:  Net" <<< "$OUT" && grep -q "^Address:  10.0.0.5/24" <<< "$OUT"'
OPT=--off run; check "off deletes everything" '[ $RC = 0 ] && [ ! -e $C ] && [ ! -e $N ] && grep -q "disable --now" $W/sys'
setup; run 1 7 geheim123 -; check "special characters in the name" 'grep -qx "	ssid=4dc3bc6c6c6572201b5b33316d5c2428696429" $C && shown "Connected to"'
setup; run 1 1 kurz geheim123 -; check "short password is asked again" 'shown "8 to 63" && [ -f $C ]'
PW='a"b $(id) `x'; setup; run 1 1 "$PW" -; check "special characters in the password" 'grep -qx "	psk=$(psk Home "$PW")" $C'
setup; run 1 2 yes -; check "open network after a warning" 'shown "not encrypted" && grep -q key_mgmt=NONE $C'
setup; run 1 2 - - -; check "open network declined" '[ ! -e $C ]'
setup; run 1 3 - -; check "WPA3 only: adapter without support" 'shown "only accepts WPA3" && [ ! -e $C ]'
setup; CIPHERS="* CMAC (00-0f-ac:6)"; run 1 3 geheim123 -; check "WPA3 with a suitable adapter" 'grep -q key_mgmt=SAE $C && grep -qx "	sae_password=\"geheim123\"" $C && [ "$(stat -c %a $C)" = 600 ]'
setup; run 1 5 - -; check "enterprise network is rejected" 'shown "does not support" && [ ! -e $C ]'
setup; run 1 H 'ver steckt' WPA2 geheim123 -; check "hidden network" 'grep -qx "	scan_ssid=1" $C && grep -qx "	ssid=76657220737465636b74" $C'
setup; export WRONG=1 GOOD=nothing; run 1 1 geheim123 - -; check "wrong password: nothing is left" 'shown "password is probably wrong" && [ ! -e $C ] && [ ! -e $N ]'
setup; unset WRONG; run 1 1 geheim123 -; cp -p "$C" "$W/old"; export WRONG=1 GOOD=486f6d65; run 1 4 falsch123 - -; unset WRONG
check "failure restores the previous network" 'cmp -s $C $W/old && [ -f $W/up ] && shown "previous network was restored"'
setup; export NOIP=1; run 1 1 geheim123 - -; unset NOIP; check "no address" 'shown "did not assign an IP" && [ ! -e $C ]'
setup; rm -r "$W/r/sys/class/net/wlan0"; run yes 1 1 geheim123 -; check "firmware is offered and installed" '[ -f $C ]'
setup; rm -r "$W/r/sys/class/net/wlan0"; OPT=--status run; check "no adapter" '[ $RC = 1 ]'
OPT=--foo run; check "unknown option" '[ $RC = 2 ]'
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
