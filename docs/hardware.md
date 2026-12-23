# Hardware notes: UniFi Cloud Key Gen2 Plus (UCK-G2-PLUS)

SoC APQ8053 (MSM8953), PMICs PM8953 and PMI8950. The correct stock DTB is in `recovery.img`
("CloudKey Plus", board-id `<0xfa 0x00>`), not in `boot.img`.

## Boot chain

PBL → SBL1 → stock LK → lk2nd (start of `boot`) → Linux image (`boot` + 512 KiB).
The stock LK cannot load the large mainline kernel itself, hence lk2nd.

**Never write to** `sbl1`, `rpm`, `tz`, `devcfg`, `aboot` (and their `bak` copies) or `persist`.
Leave `recovery` alone as well, it is the way back.

## USB 3, Ethernet, SATA

A TUSB8044 hub is attached to the SoC, with an AX88179 (Ethernet, port 1) and an ASM1153E
(SATA, port 2) behind it.

- The USB3 PHY (QMP, `0x78000`) is not supported by mainline, see patch 2.
- TCSR `0x193f244` (VLS clamp): `0` = released, `1` = PHY clamped and the port stays in RxDetect.
- Power: GPIO125 (level shifter), GPIO102 (USB), GPIO101 (SATA).
- Measured with a SanDisk SSD PLUS 240 GB: up to 367 MB/s read, 114–157 MB/s write.
- TRIM does not work: the bridge reports no UNMAP support (VPD B0: max unmap 0, B2 missing).
  Do not force it.
- The external USB-C port is port 3 of the hub and only reaches USB 2.0 (480 Mbit/s), also with the stock
  recovery. The SuperSpeed side stays in Rx.Detect, the pairs are probably not wired. The second
  USB-C port is for power only.

## WiFi and Bluetooth

The WCNSS core of the SoC works with `qcom_wcnss_pil`, `wcnss_ctrl` and `btqcomsmd` (patch 8). The radio chip
is probably a WCN3660B, which fits the stock register and the firmware banner. The firmware (`wcnss.*`,
`WCNSS_qcom_wlan_nv.bin`) is in the stock `rootfs` partition and is copied from there by `cloudkey-bluetooth`.
Bluetooth: scanning and pairing were tested.

WiFi uses `wcn36xx` (patch 9) and the same firmware. Measured on 2.4 GHz, 40 MHz channel, -47 to -53 dBm,
WPA2: 15-18 Mbit/s download, 9-15 Mbit/s upload. With power saving the response time to the router was
65 ms instead of 1.2 ms (median), therefore it is off by default (`CONFIG_CFG80211_DEFAULT_PS`). Turning
Bluetooth off makes no difference. Single connections still take up to a second. The driver does not
support WPA3 (no management frame protection). The access point mode is untested.

5 GHz was tested by [Craig O'Toole](https://github.com/RayTrunk/UCKG2PLUS/issues/2) on a second device: WPA2 on
channels 36 and 44, reconnecting after a reboot. Speed and range were not measured, and it is unknown whether
the antenna is made for 5 GHz. About five seconds after the start of the firmware the kernel reports
`expected cold boot completion`. This was seen on both devices, WiFi and Bluetooth work anyway.

## GPIOs

| GPIO | Function |
|---|---|
| 94 | PoE present (active low) → `charger-poe` |
| 105 | USB-C power supply plugged (active low) → `charger-usbc` |
| 100 | QuickCharge, unused |
| 104 | Connect backup battery (high while running, low on power off) |
| 103 | Battery booster (high only without external power) |
| 50 | Regulator `eldo2`, only used by the audio codec in the stock DTB; enabling it made no difference for USB |
| 139 | SS mux; the hog is probably not needed, not verified |
| 35, 87, 10 | OLED (sp8110): reset, D/C, CS; no driver yet |
| 93 | Reset button, reports `BTN_0` (`gpio-keys`) |
| 18, 19 | I2C5 of the LED controller LP5562 at 0x30: channel 2 blue, channel 3 white |

Some GPIOs are locked by TrustZone (`gpio-reserved-ranges`). **Never access the TLMM
(`0x1000000`) with `devmem`**, even a read can reset the device.

## Buttons

| Button | Connected to | Function |
|---|---|---|
| Power | Power key input of the PMIC (`pm8941-pwrkey`) | `KEY_POWER`; a short press halts the system |
| Reset (recessed, next to it) | GPIO 93 (`gpio-keys`) | `BTN_0`, no function assigned |

Up to v0.3.0 the power button was disabled by mistake. The key was tested on two devices.

A short press halts the system (`/etc/systemd/logind.conf.d/10-power-button.conf`). Everything is
stopped and written to the drive, but the board keeps its power. Wait about 15 seconds, then
disconnect the power. Connect it again to start the device.
The watchdog does not restart a halted device (checked for one minute).

**`poweroff` does not keep the device off while PoE is connected** (tested on one device, battery
disconnected): it starts again after about 5 seconds. Both PMICs shut down (`POFF_REASON1` =
PS_HOLD), and both are switched on again by their `PON1` input (`PON_REASON1` = `0x20`). The
signal on `PON1` probably follows the external supply, this was not measured. Don't disable this
trigger: the device might not start after a power failure any more. Before patches 0018 to 0020
the second PMIC (PMI8950) only did a warm reset instead of a shutdown.

On Craig O'Toole's device the system stayed down after the shutdown, but the button did not start
it again, the power supply had to be disconnected.

To ignore the power button, create `/etc/systemd/logind.conf.d/20-power-button.conf` and reboot:

```
[Login]
HandlePowerKey=ignore
```

## Display connector

The display cable belongs into J21, at the front edge of the board next to the white LED frame. Pin 1 is
at the triangle beside R503. According to the pin numbers the gold contacts of the cable face the board;
this is not confirmed, the display of the test device stays dark, also with the stock recovery.

## Backup battery

The behaviour was derived from the stock `gpio-battery` driver and reimplemented in patch 3.
On the test device the battery does not bridge anything, not even with the stock GPIO levels;
it is probably defective. **A real power loss is therefore untested**, only the trigger logic
has been checked. Charge level and battery health are not measured.

## Watchdog

`qcom_wdt`, 30 s, fed by systemd (`RuntimeWatchdogSec=20s`). A reset under load was tested.
The counter mostly stops while the CPUs are in deep sleep, so a hang with all cores asleep is
not detected.
