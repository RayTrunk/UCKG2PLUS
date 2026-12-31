# Debian 13 with Linux 7.3 for the UniFi Cloud Key Gen2 Plus

Plain Debian 13 "trixie" (arm64) with a mainline based 7.3 kernel for the Ubiquiti UCK-G2-PLUS,
replacing UniFi OS. No serial adapter and no opening of the case required.

Unofficial project, not affiliated with or endorsed by Ubiquiti. **Use at your own risk.**

![fastfetch on the Cloud Key: Debian 13, Linux 7.3.0, 8 cores, 2.73 GiB RAM](docs/images/fastfetch.png)

## Status

| Feature | Status |
|---|---|
| Ethernet, 2.5" SATA drive (UAS over USB 3) | works |
| eMMC, CPU frequency scaling, real-time clock, serial console | works |
| Debian on the SATA drive, emergency system on the eMMC | works |
| External USB-C port | works, USB 2.0 only |
| WiFi | works after [setup](#wifi-and-bluetooth), about 15-20 Mbit/s on 2.4 GHz; 5 GHz [reported working](docs/hardware.md#wifi-and-bluetooth) |
| Bluetooth | works after [setup](#wifi-and-bluetooth) |
| Hardware watchdog | works, see [limitation](docs/hardware.md#watchdog) |
| Thermal throttling | works, [slow under sustained full load](docs/hardware.md#temperature-limits) with passive cooling |
| PoE and USB-C power detection | PoE tested, USB-C untested |
| Backup battery, clean shutdown on power loss | implemented, untested with a good battery |
| Front LEDs | work, show the [state of the system](#front-leds) |
| Power button | a short press [halts the system](docs/hardware.md#buttons), then the power can be disconnected |
| Reset button | works as an input device, no function assigned |
| Video decoder and encoder | work after [setup](#video-decoder-and-encoder), except decoding HEVC; there is no video output |
| Front display | [text console](#front-display), confirmed on another device; the display of the test device stays dark |
| TRIM | not supported |
| Installer | tested on one device |

## Installation

> **This erases all data on the internal eMMC partition `appdata` and the current boot system.**
> Back up everything you need first. A drive in the SATA bay is only erased if you agree to it.

Only for the **Plus** model. The installer stops before writing anything if it finds another
model or a locked bootloader.

You need a computer in the same network, Python 3 and a telnet client (e.g. PuTTY).

1. Download all files of the [latest release](../../releases/latest) into one folder and start a
   web server there:

   ```sh
   python3 -m http.server 8000
   ```

   On Windows use `python` and allow access in the firewall prompt.
2. Disconnect the Cloud Key from power. Hold the reset button, reconnect power and keep holding
   until the recovery starts. The display shows the IP address (without DHCP: `192.168.1.30`).
3. Connect to this address with telnet (port 23) and log in as `root` with the Ubiquiti default
   password `ubnt`.
4. Start the installer, replacing `PC-IP` with the address of your computer:

   ```sh
   wget -O /tmp/i http://PC-IP:8000/install.sh && sh /tmp/i http://PC-IP:8000
   ```

   If the backup battery is defective, append ` nobatt` to keep it disconnected. The installer shows
   dialogs like the Debian installer (arrow keys, Tab and Enter). Append ` text` for plain questions
   instead; they are also used if the dialogs cannot be shown.
5. Choose a username and password. If there is a drive of at least 16 GB in the SATA bay, you can use
   it for Debian after typing `ERASE`, see [Debian on the SATA drive](#debian-on-the-sata-drive).
   Confirm the summary with *Install* (in text mode: type `YES`) and restart at the end.
6. Log in with `ssh USERNAME@IP`. The user may use `sudo`, `root` stays locked.
7. Run `sudo cloudkey-config` to set the time zone (the default is UTC) and, if you like, a fixed address,
   see [Settings](#settings).

If the installer prints `ERROR`, read the message before rebooting. The recovery is never
overwritten, so you can always return to it and install again.

Telnet and HTTP are not encrypted and the recovery password is public. Install only in a network
you trust and do not leave the device in recovery mode.

### Going back to UniFi OS

The recovery also has a web page (`http://IP`) for uploading the official firmware. This should
restore the original system, but it has not been tested with this project.

## Settings

```sh
sudo cloudkey-config
```

A menu for the device name, password, time zone, time servers and language, a fixed address for the
network cable, WiFi, the SATA drive, the front LEDs, the video decoder and encoder, kernel updates and the backup battery. A new fixed address must be
confirmed: without an answer within 3 minutes the previous setting returns, so a typo does not lock you
out. Confirm by running `sudo cloudkey-config` again at the new address.

## Debian on the SATA drive

Debian can run from an SSD or hard disk in the SATA bay, with a 4 GB swap partition. This gives more
space and spares the soldered eMMC. Select it in the installer or move an installed system later:

```sh
sudo cloudkey-ssd           # ERASES the drive, copies the system, then: sudo reboot
sudo cloudkey-ssd --status
```

The eMMC is still needed for booting and keeps the copied Debian as **emergency system**. It starts
when the drive is missing or its filesystem cannot be repaired, and shows a notice at login. Users and
passwords there are as old as the move. Damage inside the system on the drive is not detected: switch
the device off, remove the drive and start again to get to the emergency system.
`sudo cloudkey-ssd --disable` returns to the eMMC permanently.

## Front LEDs

| LED | Meaning |
|---|---|
| Blue | starting or shutting down |
| White | ready |
| Blue, blinking | a service has failed, `systemctl --failed` shows which one |

`sudo cloudkey-led off` turns them off, `sudo cloudkey-led on 20` turns them on with a brightness of 1 to 255.
Both are also in `cloudkey-config` under "Hardware and kernel". This needs a kernel newer than v0.3.0.

Systems installed with v0.3.0 or older also need the [new programs](#new-programs-for-older-installations).

## Front display

The display (160x60 pixels) shows the text console of the system. It turns off after one minute, because the
picture would burn in and the display warms the device. To turn it on again and to write to it:

```sh
sudo sh -c 'printf "\033[13]\033[2J\033[HHello" > /dev/tty1'
```

Programs can draw on `/dev/fb0` or through DRM (`/dev/dri/card*`). To leave the display on, change the time to
0 with `sudo sh -c 'printf "\033[9;0]" > /dev/tty1'`.

## Updates

`sudo apt update && sudo apt full-upgrade` updates Debian, but **not the kernel**. The kernel is
part of the releases of this project:

```sh
sudo cloudkey-update --check   # is there a newer kernel?
sudo cloudkey-update           # install it, then: sudo reboot
sudo cloudkey-update --rollback   # back to the previous kernel
```

The download is checked, the old kernel is saved and only the Linux image in the boot partition and
its modules in `/usr/lib/modules` are replaced. Data, settings and lk2nd are kept. `cloudkey-update --help` shows more options.

If you moved Debian to a partition of your own with a changed `root=` in the boot image, updates keep this
argument. `--default-root` returns to the standard. Systems moved with `cloudkey-ssd` do not need this.

The command of v0.2.0 does not install modules yet and v0.1.0 does not have it at all. On these
systems run this once before updating:

```sh
sudo apt update && sudo apt install -y curl
sudo curl -fLo /usr/local/sbin/cloudkey-update https://raw.githubusercontent.com/RayTrunk/UCKG2PLUS/main/rootfs/overlay/usr/local/sbin/cloudkey-update
sudo chmod 755 /usr/local/sbin/cloudkey-update
```

### New programs for older installations

`cloudkey-update` only replaces the kernel. Systems installed with v0.3.0 or older get the programs for the
LEDs, the video decoder and the power button with:

```sh
U=https://raw.githubusercontent.com/RayTrunk/UCKG2PLUS/main/rootfs/overlay
for f in cloudkey-update cloudkey-config cloudkey-led cloudkey-video; do
  sudo curl -fLo /usr/local/sbin/$f $U/usr/local/sbin/$f && sudo chmod 755 /usr/local/sbin/$f
done
for f in systemd/system/cloudkey-led.service systemd/logind.conf.d/10-power-button.conf; do
  sudo curl -fL --create-dirs -o /etc/$f $U/etc/$f && sudo chmod 644 /etc/$f
done
sudo systemctl daemon-reload && sudo systemctl enable cloudkey-led
```

Then install the new kernel with `sudo cloudkey-update` and reboot. Without the file for the power button, the
device starts again a few seconds after a press while PoE is connected.

If a new kernel does not start, boot into the recovery (see [Installation](#installation), steps 2
and 3) and restore the previous one. Your data is kept:

```sh
mkdir -p /tmp/d && mount -t ext4 /dev/mmcblk0p47 /tmp/d
dd if=/tmp/d/var/lib/cloudkey/boot-previous.img of=/dev/mmcblk0p42 bs=512k seek=1
umount /tmp/d && sync && reboot
```

## WiFi and Bluetooth

Both need proprietary firmware that must not be redistributed here. It is copied from the stock system,
which is still on the eMMC of your device.

**WiFi:** this opens a menu to copy the firmware, search for networks and connect:

```sh
sudo cloudkey-wifi
```

`--status` shows the connection, `--off` deletes it. The network cable has priority as long as it is
plugged in. WPA2 networks work, the built-in WiFi does not support WPA3. It is much slower than the
cable (about 15-20 Mbit/s download) and good enough for small services. USB WiFi adapters can be set up with the same menu.
The emergency system on the eMMC only knows the WiFi network if it was set up before the move to the drive.

**Bluetooth:** this opens a menu to copy the firmware, install the Bluetooth programs, search for devices,
pair, connect and remove them:

```sh
sudo cloudkey-blue
```

`--list` shows the paired devices. Without the menu: `sudo cloudkey-bluetooth` only copies the firmware
and starts the adapter (`--try`: until the next reboot), then use `bluetoothctl` of the package `bluez`.
`sudo cloudkey-bluetooth --remove` deletes the firmware for WiFi and Bluetooth again. Systems older than v0.3.0 need
the current kernel (see [Updates](#updates)) and the programs:

```sh
sudo apt install -y curl iw wpasupplicant whiptail wireless-regdb
for f in cloudkey-bluetooth cloudkey-blue cloudkey-wifi cloudkey-config; do
  sudo curl -fLo /usr/local/sbin/$f https://raw.githubusercontent.com/RayTrunk/UCKG2PLUS/main/rootfs/overlay/usr/local/sbin/$f
  sudo chmod 755 /usr/local/sbin/$f
done
```

## Video decoder and encoder

The SoC can decode and encode videos in hardware (Venus). The device has no video output, this is only
useful for programs that process videos, for example from network cameras.

```sh
sudo cloudkey-video            # downloads the firmware and starts it
sudo usermod -aG video USER    # then log in again
```

The firmware belongs to Qualcomm and is not part of this project. It is downloaded from Ubiquiti (0.6 MB).
`--status` shows if it is running, `--remove` deletes the firmware.

- **Decoding:** H.264 was tested. With `ffmpeg`, 32 buffers are needed, otherwise it can stop:
  `ffmpeg -num_capture_buffers 32 -c:v h264_v4l2m2m -i input.mp4 ...`
- **Encoding:** H.264 and HEVC were tested. The `ffmpeg` 7.1.6 of Debian 13 crashes with `h264_v4l2m2m` and
  `hevc_v4l2m2m` as encoder, this needs a corrected version.
- **Decoding HEVC** is disabled, see [docs/hardware.md](docs/hardware.md#video-decoder-and-encoder).

## Additional USB hardware

The external USB-C port only runs at USB 2.0 speed, also with the stock system. Use the SATA bay for
fast storage.

Serial adapters (Zigbee, Z-Wave, Thread) need no setup. Drivers for common USB WiFi, Bluetooth, LTE,
Ethernet, camera and audio devices are included as modules, but have not been tested individually.
WiFi and Bluetooth adapters mostly need firmware that is not part of the image:

```sh
sudo apt install firmware-realtek   # or firmware-mediatek, firmware-atheros
```

## Case with fan

[case/](case/) contains a 3D-printable case with a 120 mm fan. It is provided without any warranty.

## Building

Requires Debian 13 (WSL works) with arm64 and arm-none-eabi compilers, `mmdebstrap` and `qemu-user`.

1. **Kernel:** clone `kernel/UPSTREAM`, check out `kernel/BASE_COMMIT`, apply
   `git am kernel/patches/*.patch`, copy `kernel/config` to `.config`, then run
   `make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- Image.gz modules qcom/apq8053-ubnt-uck-g2-plus.dtb`
   and `tools/build-modules.sh KERNEL_TREE`. To change the configuration, edit `kernel/features.config`
   and run `kernel/reduce.sh`.
2. **lk2nd:** clone `lk2nd/UPSTREAM`, check out `lk2nd/BASE_COMMIT`, `git apply` the patch, then run
   `make TOOLCHAIN_PREFIX=arm-none-eabi- LK2ND_QCDTBS="" lk2nd-msm8953`
3. **Root filesystem:** `rootfs/build.sh release/modules.tar.gz` (optionally with your own `authorized_keys` file)
4. **Dialogs of the installer:** `tools/build-whiptail.sh` builds a static `whiptail` for the recovery
   from the Debian source (sources: `whiptail-SOURCES.txt` in the release)
5. **Release files:** `tools/build-release.sh KERNEL_TREE LK2ND_IMG ROOTFS_EXT4`

The scripts in `tests/` check the installer and all `cloudkey-*` programs against a simulated device.
Hardware details: [docs/hardware.md](docs/hardware.md)

## Credits and licenses

Built on [msm8953-mainline/linux](https://github.com/msm8953-mainline/linux),
[lk2nd](https://github.com/msm8916-mainline/lk2nd) and [Debian](https://www.debian.org).
The display, LED and button patches are by David Girard (DebKey), the idea of the LED states is from Craig O'Toole.
The scripts, the documentation and the 3D-printable case in this repository are under the
[MIT license](LICENSE). This does not cover `kernel/` (GPL-2.0, individual files as marked) and `lk2nd/` (license of lk2nd). The kernel,
lk2nd and the Debian packages in the released images keep their own licenses. The sources for the
released images are the upstream commits named above plus the patches in this repository.
