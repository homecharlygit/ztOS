# ztOS device layer: Samsung Galaxy S7 edge (SM-G935F, hero2lte)

**Status: boots ztOS on an SM-G935F** (board rev 9, S-Boot G935FXXS8ETCM,
2026-12-09): the TWRP zip installs it into USERDATA, the first boot grows the
root to the whole partition (22 GB), greetd starts ztMETRO, and ztOS's USB
link comes up (ssh on 172.16.42.1). ztMETRO draws on the Mali-T880 MP12
through panfrost (OpenGL ES 3.1, Mesa 26.3), scanning out 1440x2560 on
S-Boot's framebuffer (simpledrm): wlroots renders on the GPU's render node
and copies to the display. It takes the touchscreen (S6SA552, a new driver)
as its touch device.

What the kernel drives: the 4 A53 cores, 4 GB of RAM, simpledrm, the GPU,
the touchscreen, the S2MPS16 PMIC and RTC, the MAX77854's fuel gauge
(MAX17050-compatible), the keys, the microSD slot, the internal UFS storage
(Toshiba THGBF7G8K4LBATRA, 32 GB, HS-G3 rate B, one lane), and USB device
mode once the initramfs has closed the MAX77854 MUIC's switch.
Keep TWRP in RECOVERY.

Only the Exynos SM-G935F (and probably G935FD, untested). The US SM-G935U/V/T
are Snapdragon 820 phones and cannot use any of this.

## Where the hardware support comes from

The Exynos 8890 is not in mainline Linux yet. What exists is
**Ivaylo Ivanov's** (ivoszbg) upstream work, posted to the kernel lists in
September and October 2025:

| In mainline 7.3 already | Only on the lists (in `kernel/patches`) |
|---|---|
| pinctrl, chip ID, PMU; bindings for UART, HSI2C, MMC, PWM, DWC3, Mali | the SoC and Galaxy S7 (herolte) device trees (v1), the CMU clock driver and its PLLs (v2), the USB DRD PHY (v2), the S2MPS16 PMIC: MFD, regulators, clock, RTC (v1), the MCT binding |

None of it is in a public git tree, so the patches come from
patchwork.kernel.org (series 1002186, 1002209, 1012973, 1002211, 1002166), with
the binding documents left out where they no longer applied, and the driver
hunks rebased by hand onto 7.3 (`clk-pll`, `sec-common`, `sec-i2c`,
`clk-s2mps11`, `rtc-s5m`, `s2mps11`). Authorship is kept: 13 of the 28 patches
are Ivaylo's.

The whole tree, with authorship, is published as
[samsung-hero2lte-mainline](https://github.com/homecharlygit/samsung-hero2lte-mainline).

ztOS adds fifteen:

- `0014`: mainline's `sec-common` now passes the RTC alarm IRQ as a resource;
  the S2MPS16 cell is given it like the S2MPS13-15.
- `0016`: mainline's `s2mps11` finds each regulator's node through
  `.of_match`/`.regulators_node`; the v1 S2MPS16 descriptors set neither, so
  none of its regulators got its DT node, and the SD card (`vqmmc` = ldo2) and
  USB (`vdd10`/`vdd33` = ldo4/ldo6) deferred forever (seen on the first boot).
- `0017`: enables `hsi2c_1`, the MAX77854's bus: the USB data lines go
  through its MUIC, which S-Boot leaves open, and the initramfs closes it.
- `0018`: the 8890's UFS host and PHY nodes (one lane; the PHY isolation
  register, PMU 0x724, through `samsung,pmu-syscon`).
- `0019`: the 8890's UFS host. Its UFS Protector belongs to the secure world
  (writing it from Linux raised an SError on the first try), so the 8890
  makes Samsung's two SIP calls instead; and its link setup follows Samsung's
  universal8890 driver and hero board tables, not the 7420's.
- `0020`: the 8890's UFS PHY: the Exynos7's driver with Samsung's 8890
  values (with the 7420's, the link came up but every power mode change
  failed) and the CDR lock status at 0x6e.
- `0021`: a driver for the S6SA552 touchscreen, which Ivaylo's herolte tree
  already describes (`samsung,s6sa552` on hsi2c_7). It is Samsung's `sec_ts`
  protocol (not the S6SY761's, whose opcodes differ): power vdd then avdd,
  wait for the boot-complete event, SENSE_ON, then one 8-byte event per
  READ_ONE_EVENT on each interrupt. The controller runs its own firmware.
- `0022`: `simpledrm` offers S-Boot's ARGB8888 framebuffer as XRGB8888, and
  converted every frame through a line buffer: 30 ms per full frame on the
  A53s. The copy now sets the alpha byte while writing straight into the
  framebuffer, two pixels per store; ztMETRO's opening animation went from
  45 to 28 ms a frame.
- `0023`: with no vblank, the flip event came only after that copy, and
  ztMETRO waited for it before drawing the next frame, so drawing (GPU) and
  copying (CPU) took turns. The event is now sent before the copy (the next
  commit still waits for this copy), and they overlap: launch and back
  animations run at about 14 ms a frame. Nothing paces the copy to the
  panel's refresh, so a fast change can tear.
- `0024`: the touchscreen's I2C bus at 400 kHz, as on Samsung's kernel
  (mainline's hsi2c defaults to 100 kHz without `clock-frequency`).
- `0025`: `simpledrm` gets a 60 Hz vblank from the DRM helpers' timer, and
  the flip event `0023` moved before the copy is armed for the next vblank.
  Without it ztMETRO drew about 70 frames a second against a 60 Hz panel,
  and a frame was skipped every few refreshes (choppy, though every frame
  was on time); now it draws one per refresh, about 17 ms apart.

- `0026`: DECON at 60 Hz (`drivers/soc/samsung/exynos8890-decon-vclk.c`,
  bound from the hero2lte DT, `CONFIG_EXYNOS8890_DECON_VCLK`). S-Boot leaves
  DECON_F in command mode, started by the panel's TE (`gpb0-1`, 60 Hz), with
  its video clock (VCLK) on the oscillator: one transfer to the panel
  (S6E3HF4, DSC with two encoders) takes 24 ms (DECON's line counter,
  `0x13960000 + 0x8c`), so every other TE is missed and the panel shows 30
  frames a second, whatever ztMETRO draws. The driver runs VCLK from DISP_PLL
  at 42 MHz, as Samsung's kernel does for this panel, switching between two
  transfers (in the middle of one, DECON hangs): a transfer takes 11.4 ms and
  the panel updates at 60 Hz. It also sets the display's and GPU's bus QoS to
  Samsung's BTS values. The DSI link was already at stock's 897 Mbps per lane.

  With the faster clock the panel sometimes leaves 60 Hz around when the shell
  takes over (about 17 s into boot): its TE drops to 30 Hz, or stops and the
  screen freezes. The cause isn't known. A sleep-in, sleep-out cycle over DSI
  (`28 10 11 35 29`, written to DSIM's packet header at `0x13900000 + 0x3c`)
  brings it back, and the panel keeps its settings through sleep, so the
  driver counts DECON's frames every 500 ms and does that when the panel falls
  behind: the screen blanks once, briefly. Two of five test boots needed it;
  all five ended at 60 Hz. DCS reads don't work yet (the panel answers the
  first one with a protocol-violation error report).
- `0027`: the switch waits until boot has settled (`samsung,switch-delay-ms`,
  30 s), so the first half minute is at 30 Hz. The panel only ever tripped
  16.6-17.7 s after boot, never at runtime and never while still at 30 Hz;
  what trips it isn't known (not the splash, the deferred-probe timeout, the
  USB link, CPU or GPU load, or zrnperfd). In 12 boots switching at 30-40 s it
  never tripped; the watchdog stays as a safety net.
- `0015`: `exynos8890-hero2lte.dts`. Samsung's own universal8890 kernel builds
  the S7 and S7 edge from the same `exynos8890-herolte_common.dtsi`; their board
  files only differ in touch-ID pins, camera clock drive strengths and the
  battery. So the edge's tree includes herolte's and sets the model,
  compatible, S-Boot's reboot reasons (PMU INFORM3, as on the 8895) and the
  boot shim's S-Boot mode placeholder.
- `0028`: the MAX77854's fuel gauge node on `hsi2c_1` (a MAX17050-compatible
  gauge at 0x36 with a 10 mOhm sense resistor): mainline's `max17042` driver
  reports capacity, voltage, current and temperature. Without a charger driver
  its status stays unknown.

What that gives, on paper: the 4 Cortex-A53 cores (the Mongoose cores are left
off upstream: their TLB erratum), S-Boot's framebuffer through simpledrm, the
keys, the PMICs, the microSD card, USB device mode, the watchdog, pstore.

**Missing:** a display driver (DECON: no brightness or screen off; simpledrm
only), Wi-Fi, Bluetooth, audio, modem, sensors, the charger (MAX77854: no
charging status or current limits yet), CPU frequency scaling, the big
(Mongoose) cores.

## What is in this folder

| File | What it does |
|---|---|
| `kernel/patches/` | the 28 patches above, on mainline `a804c5742bff` (7.3, the start of the 7.4 merge window; the same base as dream2lte) |
| `kernel/hero2lte.fragment` | the board config: only Exynos, simpledrm, pstore, reboot modes, S2MPS16 + MAX77838, SD card, USB gadget; hangs and oopses reboot |
| `kernel/ztos.fragment` | the GSI's kernel contract, as for the S8+, with module version `-ztos-hero2lte` |
| `kernel/init` | the initramfs: closes the MAX77854 MUIC's USB switch, then finds the root: `ztos.root=`, USERDATA or an ext4 labelled `ztos-root` (an SD card partition). Without one it stays up: logs on the screen, and a USB NCM link with a shell on 172.16.42.1 (the same IDs and addresses as `zboot-usb-gadget`), after pointing the MAX77854 MUIC's switch at the AP (S-Boot leaves it open; no mainline driver), with a shell on port 23 (`nc`); the devices still waiting on probe deferral are printed on the screen, and any button reboots to TWRP |
| `vendor/ztos/manifest.toml` | ztOSIAL: generic Power1, Perf1, Display1, Sleep1 (required by the GSI) and Accel1; `none` for the rest, which this kernel cannot drive yet |
| `layer.sh` | run by the installer: manifest, overlay, the kernel's modules, ztOSCOR-U's list; enables `zboot-firstboot` and `zboot-usb-gadget` |
| `overlay/etc/fstab` | root by label `ztos-root` |
| `twrp/make-zip.sh`, `twrp/update-binary` | a TWRP zip of the built system and boot image: checks the phone is an SM-G935F, formats USERDATA, unpacks the root, writes BOOT and checks it |
| `kernel/build-boot.sh` | applies the patches, merges the config, checks the GSI's kernel contract, builds Image, modules and DTB, and packs `out/ztos-hero2lte-boot.img` with dream2lte-mainline's boot shim retargeted at the 8890 |

## Building

```bash
BUSYBOX=/path/to/busybox.static D2L_SRC=/path/to/dream2lte-mainline STOCK_BOOT=stock/hero2lte/BOOT.img devices/samsung-hero2lte/kernel/build-boot.sh --dev-recovery
```

`build-boot.sh` also accepts `BUILD_DIR`, `OUT_IMG`, and `D2L_ALLOW_UNPINNED=1`; `layer.sh` accepts `HERO2LTE_BUILD`; and `installer/ztos` + `twrp/make-zip.sh` accept `ZTOS_WORK` (useful when building on native ext4 inside WSL2 while keeping this repo on Windows).

Then the system and the zip:

```bash
installer/ztos build --target hero2lte --ssh-key ~/.ssh/id_ed25519.pub
BUSYBOX=/path/to/busybox.static devices/samsung-hero2lte/twrp/make-zip.sh
# -> out/ztOS-hero2lte-<version>-<date>.zip
```

`--ssh-key` lets that key log in over USB: there is no screen keyboard
before ztMETRO is up. The user is `ztos`, password `ztos` unless
`--user`/`--password` say otherwise.

- `STOCK_BOOT`: a BOOT backup from this phone (TWRP → Backup → Boot, or
  `dd` of `/dev/block/by-name/BOOT` in TWRP's shell). S-Boot only boots an
  image carrying a DTBH table (the `dt` section) it recognises for the board
  revision; the builder copies it from there. Without it, the kernel is built
  but not the boot image.
- `--dev-recovery`: any reset or panic of the new kernel lands in TWRP, so a
  failed boot cannot loop. Use it until the kernel is known to boot.

## The boot shim on the 8890

S-Boot loads the boot image's kernel at 0x80080000 and jumps to it. As on the
S8+, that is dream2lte-mainline's shim, which moves the Image to a 2 MiB
boundary and enters it with our DTB. `build-boot.sh` patches a copy of it for
the 8890:

| | 8895 (S8+) | 8890 (S7 edge) | Source |
|---|---|---|---|
| DECON-F HW/SW trigger | 0x12860070 = 0x1281 | 0x13960070 = 0x1010 | uniLoader `board-herolte.c` |
| PMU INFORM2/3 (reboot reason) | 0x16480808/0c | 0x105c0808/0c | `exynos8890.dtsi` (PMU at 0x105c0000) |
| framebuffer | 0xcc000000 | 0xe2a00000 | herolte DTS, uniLoader |

S-Boot on the 8890 hands its DTB at 0x8a000000 like the 8895's: the first
boot reported the boot mode `none`, not `no-dtb`.

## Installing

TWRP: Install, the zip (or `adb push` it to `/tmp` and
`adb shell twrp install /tmp/<zip>`), then Reboot, System. This **erases
internal storage** (USERDATA). EFS, RECOVERY and the rest are left alone.
Then `ssh ztos@172.16.42.1` over USB. To go back to Android, restore BOOT
from `stock/hero2lte/BOOT.img` and format Data in TWRP.

If ztOS does not come up, the kernel was built with `--dev-recovery`: a panic
lands in TWRP, and the next boot of the ztOS kernel shows the crash's last
lines on the screen for 20 s (ramoops at 0x92000000).

## Credits

- **Ivaylo Ivanov** (ivoszbg): the Exynos 8890 and S2MPS16 mainline series,
  the herolte device tree, and uniLoader's herolte board support.
- **proshiv85-byte**: dream2lte-mainline, whose boot shim and tools this uses.
- LineageOS's universal8890 kernel, for comparing the S7 and S7 edge boards.
