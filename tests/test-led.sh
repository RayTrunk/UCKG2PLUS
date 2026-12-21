#!/bin/bash
# Tests cloudkey-led against simulated LEDs and system states.
set -u
S=$(realpath "$(dirname "$0")/../rootfs/overlay/usr/local/sbin/cloudkey-led")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAIL=0; export W
systemctl() {
	echo "systemctl $*" >> "$W/log"
	case "$1" in
		is-system-running) cat "$W/state"; [ "$(cat "$W/state")" = running ] ;;
		is-active) [ -e "$W/active" ] ;;
	esac
}
export -f systemctl
setup() {
	rm -rf "$W/r" "$W/log" "$W/active"; export CK_TESTROOT=$W/r; L=$W/r/sys/class/leds; C=$W/r/etc/default/cloudkey-led
	mkdir -p "$L"/{blue,white}/device "$W/r/etc/default"; echo running > "$W/state"; : > "$W/log"
	for l in blue white; do echo DRIVER=lp5562 > "$L/$l/device/uevent"; echo 0 > "$L/$l/brightness"; echo none > "$L/$l/trigger"; done
}
run() { OUT=$(bash "$S" "$@" 2>&1); RC=$?; }
leds() { echo "$(cat "$L/blue/brightness") $(cat "$L/blue/trigger") $(cat "$L/white/brightness") $(cat "$L/white/trigger")"; }
until_leds() { for _ in $(seq 50); do [ "$(leds)" = "$1" ] && return 0; sleep 0.1; done; return 1; }
start() { bash "$S" run > "$W/out" 2>&1 & P=$!; }
stop() { kill "$P" 2>/dev/null; wait "$P"; RC=$?; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (rc=${RC:-})"; leds; cat "$W/log" | tail -4; echo "${OUT:-}"; FAIL=1; fi; }

setup; echo starting > "$W/state"; start
check "blue while the system starts" 'until_leds "128 none 0 none"'
echo running > "$W/state"; check "white when it is ready" 'until_leds "0 none 128 none"'
echo degraded > "$W/state"; check "blinking blue after an error" 'until_leds "128 timer 0 none"'
echo running > "$W/state"; check "white again when it is solved" 'until_leds "0 none 128 none"'
echo garbage > "$W/state"; sleep 0.5; check "an unknown state changes nothing" '[ "$(leds)" = "0 none 128 none" ]'
echo running > "$W/state"; echo 5 > "$L/white/brightness"; sleep 0.5; check "LEDs are written only when the state changes" '[ "$(cat $L/white/brightness)" = 5 ]'
echo stopping > "$W/state"; stop; check "blue while the system shuts down" '[ $RC = 0 ] && [ "$(leds)" = "128 none 0 none" ]'
setup; start; until_leds "0 none 128 none"; stop; check "off when only the service is stopped" '[ $RC = 0 ] && [ "$(leds)" = "0 none 0 none" ]'
setup; echo degraded > "$W/state"; start; until_leds "128 timer 0 none"; stop; check "blinking ends as well" '[ "$(leds)" = "0 none 0 none" ]'
setup; echo BRIGHTNESS=20 > "$C"; start; check "brightness from the settings" 'until_leds "0 none 20 none"'; stop
setup; printf 'BRIGHTNESS=$(touch %s/evil)\n' "$W" > "$C"; start; check "invalid settings: default, nothing is executed" 'until_leds "0 none 128 none" && [ ! -e $W/evil ]'; stop
setup; rm -r "$L"; mkdir -p "$L"; run run; check "kernel without LEDs: ends without an error" '[ $RC = 0 ] && grep -q "no front LEDs" <<< "$OUT"'
setup; echo DRIVER=other > "$L/white/device/uevent"; run run; check "LEDs of other devices are not touched" '[ $RC = 0 ] && [ "$(leds)" = "0 none 0 none" ]'
setup; rm -r "$L/white"; (sleep 0.6; mkdir -p "$L/white/device"; echo 0 > "$L/white/brightness"; echo none > "$L/white/trigger"; echo DRIVER=lp5562 > "$L/white/device/uevent") & start
check "waits for the driver" 'until_leds "0 none 128 none"'; stop
setup; run on; check "on" '[ $RC = 0 ] && grep -q "^systemctl enable -q cloudkey-led" $W/log && grep -q "^systemctl restart cloudkey-led" $W/log && [ ! -e $C ]'
setup; run on 20; check "on with brightness" '[ $RC = 0 ] && grep -qx BRIGHTNESS=20 $C'
setup; run off; check "off" '[ $RC = 0 ] && grep -q "^systemctl disable -q --now cloudkey-led" $W/log'
for v in 0 256 -1 abc 1234 "1 2" 08; do setup; run on "$v"; check "brightness \"$v\" is refused" '[ $RC = 2 ] && [ ! -e $C ] && [ ! -s $W/log ]'; done
setup; run; check "status: off" '[ $RC = 0 ] && [ "$OUT" = "LEDs: off" ]'
setup; touch "$W/active"; echo BRIGHTNESS=20 > "$C"; run; check "status: on" '[ "$OUT" = "LEDs: on, brightness 20" ]'
setup; rm -r "$L"; run; check "status: not supported" '[ $RC = 0 ] && [ "$OUT" = "LEDs: not supported by this kernel" ]'
setup; run foo; check "unknown command" '[ $RC = 2 ]'
[ $FAIL = 0 ] && echo "ALL TESTS OK"; exit $FAIL
