# ztOS device layer: Samsung Galaxy S8+ (SM-G955F, dream2lte)

**Status: boots and runs ztOS on an SM-G955F** (tested 2026-12-03): display,
touch, ztMETRO, speaker and headphones, WiFi, Bluetooth, vibration, the
notification LED, charging and battery, CPU and GPU scaling, s2idle. Not yet:
the modem, calls, sensors (see the end). Keep TWRP in RECOVERY and a backup of
BOOT and EFS before trying it.

Only the Exynos SM-G955F (and probably G955FD/N, untested). The US SM-G955U is
a Snapdragon 835 phone and cannot use any of this.

<table>
<tr>
<td align="center"><img src="../../docs/screenshots/dream2lte/start.png" width="180"><br><b>Start</b></td>
<td align="center"><img src="../../docs/screenshots/dream2lte/app-list.png" width="180"><br><b>App list</b></td>
<td align="center"><img src="../../docs/screenshots/dream2lte/about.png" width="180"><br><b>About</b></td>
<td align="center"><img src="../../docs/screenshots/dream2lte/bluetooth.png" width="180"><br><b>Bluetooth</b></td>
<td align="center"><img src="../../docs/screenshots/dream2lte/action-center.png" width="180"><br><b>Action center</b></td>
</tr>
</table>

Screenshots: `scripts/s8p-grab.sh shot.png` over the USB link (ffmpeg's
kmsgrab on the phone, so it is exactly what the display shows).

## Where the hardware support comes from

The kernel is **mainline Linux at the base of
[dream2lte-mainline](https://github.com/proshiv85-byte/dream2lte-mainline)**
(7.3 / the start of the 7.4 merge window, `patches/BASE`) with its ~60 patches,
pinned to commit `01355fe5e10c2be963154aeddc28d20fef0e9e12`. That project
reports on its own ARMtix (Artix) system: CPUs with frequency scaling and core
idle, Mali-G71 (panfrost), display and brightness, touch, UFS, WiFi and
Bluetooth (BCM4361), USB device and host, charging, fuel gauge, RTC, microSD,
MFC video decoding, headphone and loudspeaker playback, s2idle, LTE data, and
the front camera. Missing there: deep sleep, earpiece and microphones, calls
and SMS, the rear camera, vibration, the notification LED, sensors, NFC.

This layer adds what ztOS needs on top: the ztOSIAL manifest, the boot flow
into ztOS's root, firmware handling, and ztOS's kernel config.

## What is in this folder

| File | What it does |
|---|---|
| `vendor/ztos/manifest.toml` | ztOSIAL: generic backends for Power1, Perf1, Display1, Sleep1 (all required by the GSI), Accel1, AudioDevice1, Haptics1, Lights1; `none` for what this kernel cannot drive |
| `layer.sh` | run by the installer: manifest, overlay, kernel modules, `kfw`; enables the units below |
| `packages.txt` | bluez, bluez-utils |
| `kernel/build-boot.sh` | fetches mainline at BASE, applies dream2lte-mainline's patches and then ztOS's (`kernel/patches/`), merges `kernel/ztos.fragment`, checks the GSI's kernel contract, builds the Image, modules and DTB, and packs `out/ztos-dream2lte-boot.img` with dream2lte-mainline's boot shim |
| `kernel/ztos.fragment` | the GSI's kernel contract (cgroups, PSI, namespaces, binderfs, zram...) and module version `-ztos-dream2lte` |
| `overlay/etc/fstab` | root by label `ztos-root` |
| `ztos-d2l-firmware` (+ .service) | first boot: copies WiFi, Bluetooth, audio DSP and MFC firmware from VENDOR, and the CPU frequency plugin out of the Samsung kernel in RECOVERY/BOOT; reboots once if it copied anything |
| `ztos-d2l-btaddr` (+ .service) | sets the BCM4361's real address from EFS before bluetoothd |
| `mesa/build-mesa.sh`, `mesa/0001-…patch` | Panfrost's derivatives are wrong on the G71 (CLPER reads zero from every lane): stock Mesa draws `fwidth()`-antialiased edges in GTK4 and Firefox as half transparent blocks. This builds the image's Mesa version, Panfrost only, with dream2lte-mainline's `tools/mesa-g71` fix (rebased onto Mesa 26.3), against the built system; `layer.sh` puts it in `/opt/mesa-g71` and `/etc/ztos/session.env` points the session at it while it matches the system's Mesa. ztMETRO itself turns derivatives off on the G71 and works its edges out on the CPU |
| `ztos-d2l-audio` (+ .service) | sets the output route (`Speaker`, or `OUTPUT=Headphones` in `/etc/ztos/d2l-audio.conf`) |
| `kernel/patches/0001-…abox-start-the-UAIFs-before-….patch` | the ABOX started its DMA before the I2S port (UAIF) that paces it was running; the DMA then free-ran and a stream drained dozens of times too fast (a shriek). The UAIFs now start in prepare, 5 ms before the trigger |
| `overlay/etc/wireplumber/…/51-ztos-d2l-alsa.conf` | PipeWire plays to the card in S16LE on period interrupts (2 x 2048 frames): in S32 and with timer scheduling the speaker screeched |
| `kernel/patches/0002-Input-add-a-Maxim-MAX77865-….patch` | the vibration motor (PWM1, a force-feedback input device) and the RGB notification LED (`red/green/blue:status`) of the MAX77865 PMIC at I2C 0x66, plus the SoC PWM block and the board nodes |
| `kernel/patches/0003-…`, `0004-…` | the PWM's timers count from OSCCLK (26 MHz), not the PERIC0 bus clock (66.625 MHz) the node named: every period was 2.56 times too long and the motor was driven at 63 Hz instead of its 160 Hz (weak and odd). The node now names OSCCLK; the clock driver keeps the PWM's register clock on. Also in dream2lte-mainline (0063, 0064) |
| `kernel/patches/0005-…`, `0006-…` | the camera PMIC (S2MPB02)'s bucks, buck-boost and flash LED as `white:torch` (0005, from the Galaxy S8 port by WollyDev24), and the S8+'s torch and flash GPIOs (gpc0-2, gpc0-1) with buck1 and the buck-boost always on, as in the stock device tree (0006). `overlay/etc/udev/rules.d/90-ztos-torch.rules` lets the `video` group switch it. The Camera app takes the front camera's raw Bayer frames from the `exynos8895-csis` driver (also from the S8 port) |
| `twrp/make-zip.sh`, `twrp/update-binary` | a TWRP-flashable zip of the built system and boot image (see Installing from TWRP) |
| `/etc/ztoscoru/components` (written by `layer.sh`) | ztOSCOR-U's list for this phone: the MAX77865 driver, ztOSCoreNetworking, zrnperfd, the app list; none of the S9's modules (`zrn-led`, `zrn-haptic`, `zrn-hotplug`), Cirrus audio or sensor hub |

The GSI's own `zboot-firstboot` (grows the root into USERDATA, keeping
Samsung's crypto footer clear, and makes the user) and `zboot-usb-gadget`
(NCM network at 172.16.42.1 and a serial console over USB) are enabled too.

## Building

```sh
git clone https://github.com/proshiv85-byte/dream2lte-mainline third_party/dream2lte-mainline
git -C third_party/dream2lte-mainline checkout 01355fe5e10c2be963154aeddc28d20fef0e9e12

# a boot image of this phone's Samsung kernel, for the DTBH S-Boot needs
# (from TWRP: adb pull /dev/block/platform/11120000.ufs/by-name/BOOT stock/dream2lte/BOOT.img)

BUSYBOX=/path/to/static/aarch64/busybox \
    devices/samsung-dream2lte/kernel/build-boot.sh --dev-recovery
./installer/ztos build --target dream2lte
devices/samsung-dream2lte/mesa/build-mesa.sh    # Mesa with the G71 fix, then:
./installer/ztos build --target dream2lte       # again, to put it in the image
```

Needs an `aarch64-linux-gnu-` toolchain, `fdtput` (dtc), `bc`, `flex`,
`bison`, `git`, python3, and `lz4` if the Image is over 38 MiB. The first run
fetches mainline (shallow) into `build/dream2lte/linux`.

`--dev-recovery` makes every reset or panic of the new kernel land in TWRP
instead of boot-looping: use it until the phone boots ztOS reliably.

`ztos install --target dream2lte` prints the flashing steps and stops: the
installer never writes to a phone. `ztos guide` prints them too.

## Installing from TWRP (zip)

```sh
BUSYBOX=/path/to/static/aarch64/busybox devices/samsung-dream2lte/twrp/make-zip.sh
# -> out/ztOS-dream2lte-<version>-<date>.zip
```

TWRP: Install, the zip (or `adb sideload` it), then Reboot, System. It
checks the phone is an SM-G955F, **formats USERDATA** as ext4 (`ztos-root`,
1 MiB short of the end, as `zboot-firstboot` expects), unpacks the root
there, restores file capabilities (busybox tar does not) and writes BOOT,
checking it. RECOVERY is left alone; the zip holds no Samsung firmware (the
first boot copies it from VENDOR). The root goes in as a tarball, so only
the used blocks are written: much quicker than `dd` of `root.img`.

## Installing by hand

From TWRP, with the phone on USB. This **erases internal storage**.
Some TWRP builds have no `/dev/block/by-name/`; the links are always under
`/dev/block/platform/11120000.ufs/by-name/` (`P` below). USERDATA is `sda27`
on most units and `sda28` on some: go by name, never by number.

```sh
P=/dev/block/platform/11120000.ufs/by-name

# 0. back up BOOT, RECOVERY and EFS first (keep them off the phone)
for p in BOOT RECOVERY EFS; do adb pull $P/$p stock/dream2lte/$p.img; done

# 1. the root filesystem into USERDATA (TWRP must not have /data mounted)
adb shell umount /data
adb exec-in "dd of=$P/USERDATA bs=4M" < build/ztos/dream2lte/root.img
adb shell "head -c $(stat -c %s build/ztos/dream2lte/root.img) $P/USERDATA | sha256sum"
sha256sum build/ztos/dream2lte/root.img          # the two must match

# 2. the kernel into BOOT (pushed first: piped through exec-in, the end of
#    the image was lost once and BOOT did not match)
adb push out/ztos-dream2lte-boot.img /tmp/boot.img
adb shell "dd if=/tmp/boot.img of=$P/BOOT bs=1M && sync"
adb shell "head -c $(stat -c %s out/ztos-dream2lte-boot.img) $P/BOOT | sha256sum"
cat out/ztos-dream2lte-boot.img.sha256           # the two must match
```

To go back: `adb push stock/dream2lte/BOOT.img /tmp/boot.img && adb shell "dd if=/tmp/boot.img of=$P/BOOT bs=1M"`.

Keep TWRP in RECOVERY: once ztOS's kernel is in BOOT, TWRP's kernel is where
`ztos-d2l-firmware` finds the CPU frequency plugin.

Then reboot to system. The first boot copies the firmware and reboots once;
after that, `ssh` to 172.16.42.1 over USB.

## Not done yet

| Area | State |
|---|---|
| Modem (Modem1) | not started by ztOSCOR-U (the S9's start script mounts EFS read-write; cbd must get a copy). The kernel gives LTE data with Samsung's `cbd` from VENDOR; ztOSCoreNetworking speaks the S9's IPC; a dream2lte backend (AT on `/dev/umts_router`, rmnet0) is to be written |
| Calls (CallAudio1) | no earpiece, microphones or CP voice path in the kernel |
| Sensors (Sensors1) | behind Samsung's sensor hub MCU; no mainline driver |
| Audio formats | the card offers S32 but it screeches (amp BCLK ratio, untested path); PipeWire is pinned to S16LE. Fix the driver or drop S32 from it |

## Credits

- **ztOS** (ztMETRO, ztOSIAL, the GSI, the installer, the Galaxy S9 port):
  [Zerone Laboratories](https://github.com/Zerone-Laboratories/ztOS).
- **dream2lte-mainline**: the S8+'s mainline kernel patches, device tree,
  S-Boot shim, initramfs, `kfw` and the hardware notes this layer is built on,
  by [proshiv85-byte](https://github.com/proshiv85-byte/dream2lte-mainline).
- **The S8+ port**: this device layer, the ABOX start fix (kernel patch 0001),
  the MAX77865 vibration motor and LED driver (0002), PipeWire settings and
  first-boot firmware copy, by [homecharlygit](https://github.com/homecharlygit),
  written with Claude (Anthropic).
- **The Galaxy S8 port** (`samsung-dreamlte` branch): the S2MPB02 torch and
  bucks (kernel patch 0005) and the Camera app's CSIS capture, by
  [WollyDev24](https://github.com/WollyDev24).
- Linux, Arch Linux ARM, PipeWire, BlueZ and the rest of the free software
  ztOS runs on, under their own licences.
