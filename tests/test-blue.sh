#!/bin/bash
# Tests cloudkey-blue against a simulated bluetoothctl and answers.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-blue")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0; export W
whiptail() {	# answers come from $W/answers, "-" = No/Cancel
	local a="$*" ans
	echo "$a" >> "$W/shown"
	case "$a" in *--msgbox*|*--infobox*) return 0 ;; esac
	read -r ans < "$W/answers" || { echo "no answer left for: $a" >> "$W/shown"; return 9; }
	sed -i 1d "$W/answers"
	[ "$ans" != - ] || return 1
	case "$a" in *--yesno*) return 0 ;; esac
	printf '%s' "$ans" >&2
}
log() { echo "$*" >> "$W/log"; }
has() { grep -qx "$2" "$W/bt/$1" 2>/dev/null; }
del() { sed -i "/^$2/d" "$W/bt/$1" 2>/dev/null; }
bluetoothctl() {	# state in $W/bt: known (MAC name), paired, connected, nearby, pairable, powered
	while [ "${1:-}" = --timeout ] || [ "${1:-}" = --agent ]; do shift 2; done
	log "bt $*"
	case "$1" in
		show) echo "Controller 00:11:22:33:44:55 (public)"; echo "	Powered: $(cat "$W/bt/powered")" ;;
		power) echo "${2/on/yes}" | sed 's/off/no/' > "$W/bt/powered" ;;
		devices) while read -r m n; do { [ -z "${2:-}" ] || has paired "$m"; } && echo "Device $m $n"; done < "$W/bt/known" ;;
		info) echo "Device $2"; has paired "$2" && echo "	Paired: yes" || echo "	Paired: no"; has connected "$2" && echo "	Connected: yes" || echo "	Connected: no" ;;
		scan) cat "$W/bt/nearby" >> "$W/bt/known" ;;
		pair) has pairable "$2" && { echo "$2" >> "$W/bt/paired"; echo "Pairing successful"; } || echo "Failed to pair" ;;
		connect) has paired "$2" && echo "$2" >> "$W/bt/connected" ;;
		disconnect) del connected "$2" ;;
		remove) del paired "$2"; del connected "$2"; del known "$2" ;;
	esac
}
timeout() { shift; "$@"; }
sh() { if [ "$1" = -c ]; then shift; bash -c "$@"; else command sh "$@"; fi; }
systemctl() { log systemctl "$@"; }
apt-get() { log apt-get "$@"; }
clear() { :; }
sleep() { :; }
cloudkey-bluetooth() { log cloudkey-bluetooth; mkdir -p "$W/r/sys/class/bluetooth/hci0"; }
export -f whiptail log has del bluetoothctl timeout sh systemctl apt-get clear sleep cloudkey-bluetooth
A=AA:BB:CC:00:00:01; B=AA:BB:CC:00:00:02; C=AA:BB:CC:00:00:03
setup() {
	rm -rf "$W/r" "$W/bt" "$W/shown" "$W/log"; mkdir -p "$W/r/sys/class/bluetooth/hci0" "$W/bt"; export CK_TESTROOT=$W/r
	printf '%s Sensor\n' $A > "$W/bt/known"; echo $A > "$W/bt/paired"; echo yes > "$W/bt/powered"
	printf '%s Speaker\n%s Evil \033[31mname\n' $B $C > "$W/bt/nearby"; printf '%s\n%s\n' $B $C > "$W/bt/pairable"
	touch "$W/bt/connected"
}
run() { printf '%s\n' "$@" > "$W/answers"; OUT=$(bash "$S" ${OPT:-} 2>&1 < /dev/null); RC=$?; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (rc=$RC)"; tail -4 "$W/shown" 2>/dev/null; tail -5 "$W/log" 2>/dev/null; tail -3 <<< "$OUT"; FAIL=1; fi; }
shown() { grep -qF -- "$1" "$W/shown"; }
logged() { grep -qsF -- "$1" "$W/log"; }
ESC=$'\x1b'

setup; run -; check "paired devices are listed" '[ $RC = 0 ] && shown "$A paired     Sensor" && shown "Bluetooth is on"'
check "bluetooth service is checked" 'logged "systemctl is-active -q bluetooth"'
setup; run S $B -; check "search and pair" 'has paired $B && has connected $B && logged "bt trust $B" && shown "\"Speaker\" is paired and connected"'
check "the search lists only new devices" '! grep "Devices found" $W/shown | grep -q $A && grep "Devices found" $W/shown | grep -q $B'
check "names without control characters" 'shown "Evil [31mname" && ! grep -qF "$ESC" $W/shown'
setup; : > "$W/bt/pairable"; run S $B -; check "failed pairing" '! has paired $B && ! logged "bt trust $B"'
setup; : > "$W/bt/nearby"; run S -; check "nothing found" 'shown "No new devices found"'
setup; run $A 1 -; check "connect" 'has connected $A && shown "\"Sensor\" is connected"'
run $A 1 -; check "disconnect" '! has connected $A && shown "is disconnected"'
setup; run $A 2 yes -; check "remove" '! has paired $A && shown "was removed"'
setup; run $A 2 - -; check "remove only after confirmation" 'has paired $A'
setup; run P -; check "turn off" '[ "$(cat $W/bt/powered)" = no ]'
setup; echo no > "$W/bt/powered"; run -; check "switched on at the start" '[ "$(cat $W/bt/powered)" = yes ]'
setup; echo $A >> "$W/bt/connected"; OPT=--list run; check "list" '[ $RC = 0 ] && grep -q "$A  connected  Sensor" <<< "$OUT"'
setup; rm -r "$W/r/sys/class/bluetooth/hci0"; run yes -; check "firmware is offered" 'logged cloudkey-bluetooth && [ $RC = 0 ]'
setup; rm -r "$W/r/sys/class/bluetooth/hci0"; run -; check "without firmware nothing happens" '[ $RC = 1 ] && ! logged cloudkey-bluetooth'
setup; printf 'yes\n' > "$W/answers"; OUT=$(env -u 'BASH_FUNC_bluetoothctl%%' bash "$S" 2>&1 < /dev/null); RC=$?
check "bluez is installed after the package lists" '[ "$(grep -n apt-get $W/log | head -1 | grep -c "update -q")" = 1 ] && logged "apt-get install -y bluez"'
OPT=--foo run; check "unknown option" '[ $RC = 2 ]'
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
