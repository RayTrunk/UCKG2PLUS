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

## Video decoder and encoder

Venus works with the driver `venus` (`qcom,msm8953-venus`), as `/dev/video*`. Its firmware (`venus.mdt`,
`venus.b00` to `venus.b04`) is not in the stock system of the test device. Craig O'Toole found it in the
[firmware package v4.4.3](https://fw-update.ui.com/api/firmware/0377c850-87d8-4b98-865f-4a8f7d3414ea) of the
Cloud Key Gen2 (without Plus). It is signed with test keys of Qualcomm and accepted by the Plus.
`cloudkey-video` loads only the compressed blocks with these files from the package and checks them with SHA-256.

Measured with generated videos of 3 to 4 seconds, 1920x1080, one device:

| | Venus | CPU time | Software (8 cores) | CPU time |
|---|---|---|---|---|
| Decode H.264, 120 frames | 70 fps | 0.1 s | 70 fps | 5.9 s |
| Encode H.264, 90 frames | 50 fps | 0.5 s | 18 fps (`libx264 -preset veryfast`) | 28.1 s |
| Encode HEVC, 90 frames | 56 fps | 0.5 s | not measured | |

- Decoded H.264 frames are identical to those of the software decoder.
- H.264 to H.264, 52 s of video: 31 s with one busy core (a corrected `ffmpeg`), up to 78 °C.
- **HEVC decoding** reports errors and loses frames, and sometimes the core hangs. Then no codec works until the
  next reboot. Patch 0023 disables it.
- Decoder and encoder share one video core. In v0.4.0 (kernel ck16) an encoder could stop when the decoder was
  switched off two seconds after its last use, then no codec worked until the next reboot. Patch 0024 fixes this:
  16 encodes with different delays and decoding while encoding ran without errors on one device.
- The smallest width for encoding is 82 for H.264 and 162 for HEVC, the smallest height is 16. The firmware reports 82
  for all codecs and fails below these limits. With patches 0025 and 0026 the driver uses the smallest possible size
  instead, so the video gets a border.
- The other formats that the firmware offers (VP8, VP9, MPEG-2, MPEG-4, VC-1, H.263) are untested.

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
| 35, 87, 10 | OLED (sp8110) on SPI3: reset, D/C, CS; supplies L5 (1.8 V) and L10 (2.85 V) |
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

## Temperature limits

| Temperature | Effect |
|---|---|
| CPU 80 °C | the CPU frequency goes down step by step |
| CPU 85 °C or GPU 83 °C | the CPU frequency drops to 845 MHz or less at once |
| CPU 88 °C | idle time is injected in addition (10 to 60 %) |
| GPU 90 °C or CPU 100 °C | emergency shutdown |

Every core has its own sensor, but all eight share one frequency. Up to v0.3.0 only the sensor of
core 0 could reduce it, and there were no limits between 80 °C and the emergency shutdown. Patches
0021 and 0022 change this.

Full load on all eight cores (ChaCha20) in the original case with passive cooling, one device:

| | Fixed at 1.0 GHz, before | With patches 0021 and 0022 |
|---|---|---|
| Result | stopped by the test at 92 °C after 584 s | completed 600 s |
| Highest CPU temperature | 92.2 °C | 89.3 °C, in the first 23 s |
| CPU temperature at the end | 92.2 °C | 83.1 °C |

- **Sustained full load is slow:** after about 5 minutes the CPU ran at 653 MHz, the lowest
  frequency. After the load the full 2.0 GHz were available again.
- **Longer load is untested:** at the end the temperature still rose by about 0.4 °C per minute.
  The injected idle time was only active for moments, not under sustained load.
- The idle temperature in the original case is about 66 to 68 °C.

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
