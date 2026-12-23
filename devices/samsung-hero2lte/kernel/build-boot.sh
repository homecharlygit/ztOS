#!/bin/bash
# Build ztOS's bring-up boot image for the Galaxy S7 edge (SM-G935F, hero2lte,
# Exynos 8890): mainline Linux 7.3 (the same base commit as dream2lte) with
# Ivaylo Ivanov's Exynos 8890 series (kernel/patches), a small initramfs
# (kernel/init), the config in kernel/hero2lte.fragment + kernel/ztos.fragment,
# wrapped in dream2lte-mainline's boot shim retargeted at the 8890 and packed
# as a Samsung boot image.
#
#   devices/samsung-hero2lte/kernel/build-boot.sh [--dev-recovery] [--lz4]
#     --dev-recovery   every reset or panic of the new kernel lands in TWRP
#                      (RECOVERY) instead of boot-looping: use for bring-up
#     --lz4            carry the Image LZ4-compressed (needs lz4)
#
# Environment:
#   BUSYBOX       a static aarch64 busybox for the initramfs (required)
#   D2L_SRC       dream2lte-mainline checkout, for the shim and the boot image
#                 tools (default: third_party/dream2lte-mainline, then
#                 ../dream2lte-mainline next to this checkout)
#   STOCK_BOOT    a boot image of this phone's Samsung kernel (stock or TWRP),
#                 for the DTBH S-Boot insists on (default:
#                 stock/hero2lte/BOOT.img). Without it, everything but the
#                 boot image is built.
#   CROSS_COMPILE aarch64 cross toolchain prefix (default aarch64-linux-gnu-)
#
# Output: build/hero2lte/{out,modules} and out/ztos-hero2lte-boot.img
# (+ .sha256). Nothing is flashed. Not yet booted on a phone.
set -euo pipefail
LAYER=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=$(cd "$LAYER/../.." && pwd)
B=${BUILD_DIR:-$ROOT/build/hero2lte}
D2L=${D2L_SRC:-$ROOT/third_party/dream2lte-mainline}
D2L_COMMIT=01355fe5e10c2be963154aeddc28d20fef0e9e12
[ -d "$D2L" ] || D2L=$(cd "$ROOT/.." && pwd)/dream2lte-mainline
# mainline at the start of the 7.4 merge window, as for dream2lte
BASE=a804c5742bff224d4cb4d25dd383554d598be32b
STOCK_BOOT=${STOCK_BOOT:-$ROOT/stock/hero2lte/BOOT.img}
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}
OUT=${OUT_IMG:-$ROOT/out/ztos-hero2lte-boot.img}
GSI_JSON=$ROOT/ial/gsi.json
DTB_NAME=exynos/exynos8890-hero2lte.dtb

DEV_RECOVERY=0 LZ4=
while [ $# -gt 0 ]; do
	case "$1" in
	--dev-recovery) DEV_RECOVERY=1 ;;
	--lz4) LZ4=1 ;;
	*) echo "unknown option $1" >&2; exit 2 ;;
	esac
	shift
done

die() { echo "build-boot: $*" >&2; exit 1; }
say() { echo "build-boot: $*"; }

# ---- inputs -------------------------------------------------------------------
[ -f "$D2L/shim/shim.S" ] || die "no dream2lte-mainline at $D2L (set D2L_SRC):
  git clone https://github.com/proshiv85-byte/dream2lte-mainline $D2L
  git -C $D2L checkout $D2L_COMMIT"
have=$(git -C "$D2L" rev-parse HEAD 2>/dev/null || echo unknown)
if [ "$have" != "$D2L_COMMIT" ]; then
	[ "${D2L_ALLOW_UNPINNED:-0}" = 1 ] ||
		say "note: dream2lte-mainline is at $have (tested commit: $D2L_COMMIT)"
fi
[ -n "${BUSYBOX:-}" ] && [ -f "$BUSYBOX" ] || die "set BUSYBOX to a static aarch64 busybox"
for tool in "${CROSS}gcc" git make python3 fdtput bc flex bison; do
	command -v "$tool" > /dev/null || die "missing $tool"
done

# ---- the kernel tree: mainline at BASE plus kernel/patches ----------------------
PATCHES=$(ls "$LAYER"/kernel/patches/*.patch)
stamp=$( { echo "$BASE"; cat $PATCHES; } | sha256sum | cut -d' ' -f1)
SRC=$B/linux
if [ -e "$SRC/.git" ]; then
	[ "$(cat "$B/linux.stamp" 2>/dev/null)" = "$stamp" ] ||
		die "$SRC was made from other patches: remove it (rm -rf $SRC $B/linux.stamp) to start again"
else
	say "fetching mainline $BASE (shallow) and applying $(echo $PATCHES | wc -w) patches"
	mkdir -p "$B"
	rm -rf "$SRC"
	git init -q "$SRC"
	git -C "$SRC" fetch -q --depth 1 https://github.com/torvalds/linux.git "$BASE"
	git -C "$SRC" checkout -q -b hero2lte FETCH_HEAD
	git -C "$SRC" -c user.name=ztos-build -c user.email=ztos-build@localhost am -q $PATCHES
	echo "$stamp" > "$B/linux.stamp"
fi

# ---- the initramfs ---------------------------------------------------------------
T=$B/initramfs
mkdir -p "$T"
${CROSS}gcc -Os -static -nostdlib -fno-stack-protector -o "$T/rbt" "$D2L/tools/rbt.c"
${CROSS}gcc -O2 -static -o "$T/devmem" "$D2L/tools/devmem.c"
${CROSS}gcc -O2 -static -Wall -o "$T/i2c" "$D2L/tools/i2c.c"
cat > "$T/list.txt" <<EOF
dir /bin 755 0 0
dir /dev 755 0 0
dir /proc 755 0 0
dir /sys 755 0 0
dir /tmp 755 0 0
dir /mnt 755 0 0
nod /dev/console 600 0 0 c 5 1
nod /dev/kmsg 644 0 0 c 1 11
file /bin/busybox $(realpath "$BUSYBOX") 755 0 0
file /bin/rbt $T/rbt 755 0 0
file /bin/devmem $T/devmem 755 0 0
file /bin/i2c $T/i2c 755 0 0
file /init $LAYER/kernel/init 755 0 0
EOF

# ---- configure: defconfig + hero2lte + ztOS ------------------------------------
K=$B/out
M=(make -C "$SRC" O="$K" ARCH=arm64 CROSS_COMPILE="$CROSS" LOCALVERSION= -j"$(nproc)")
mkdir -p "$K"
echo "CONFIG_INITRAMFS_SOURCE=\"$T/list.txt\"" > "$B/local.fragment"
"${M[@]}" defconfig > /dev/null
"$SRC/scripts/kconfig/merge_config.sh" -m -O "$K" "$K/.config" \
	"$LAYER/kernel/hero2lte.fragment" "$LAYER/kernel/ztos.fragment" "$B/local.fragment" > /dev/null
"${M[@]}" olddefconfig > /dev/null

# every =y the fragments ask for must have survived olddefconfig
missing=$(grep -h '^CONFIG_.*=y$' "$LAYER/kernel/hero2lte.fragment" "$LAYER/kernel/ztos.fragment" |
	sort -u | while read -r want; do grep -qx "$want" "$K/.config" || echo "$want"; done)
[ -z "$missing" ] || say "note: not set as asked (dependency missing?): $(echo $missing)"

# the GSI's kernel contract: hard options must be built in, soft ones are noted
python3 -I - "$GSI_JSON" "$K/.config" <<'PY'
import json, sys
contract = json.load(open(sys.argv[1]))['kernel_contract']
config = {}
for line in open(sys.argv[2]):
    if line.startswith('CONFIG_') and '=' in line:
        key, _, value = line.strip().partition('=')
        config[key[len('CONFIG_'):]] = value
hard = [o for o in contract['hard'] if config.get(o) != 'y']
soft = [o for o in contract['soft'] if config.get(o) not in ('y', 'm')]
for o in soft:
    print(f'build-boot: note: kernel contract (soft): CONFIG_{o} is off')
if hard:
    sys.exit('build-boot: kernel contract (hard) not met: ' + ', '.join('CONFIG_' + o for o in hard))
PY

# ---- build ----------------------------------------------------------------------
say "building the kernel, its modules and the device tree"
"${M[@]}" Image modules "$DTB_NAME"
rm -rf "$B/modules"
"${M[@]}" INSTALL_MOD_PATH="$B/modules" INSTALL_MOD_STRIP=1 modules_install > /dev/null
KVER=$(cat "$K/include/config/kernel.release")
say "kernel $KVER, modules in $B/modules/lib/modules/$KVER"

# ---- the boot shim, retargeted at the 8890 ----------------------------------------
# dream2lte-mainline's shim is written for the 8895; only its register
# addresses differ here:
#   DECON-F HW/SW trigger: 0x13960070, TRIG_AUTO_MASK | HW_TRIG_EN (0x1010),
#     as uniLoader's board-herolte.c sets it to keep S-Boot's framebuffer live
#   PMU INFORM2/3 (reboot reason): PMU at 0x105c0000
# S-Boot on the 8890 loads the kernel at 0x80080000 like on the 8895 (Samsung's
# 3.18 kernels use TEXT_OFFSET 0x80000 there too).
IMAGE=$K/arch/arm64/boot/Image
DTB=$K/arch/arm64/boot/dts/$DTB_NAME
rm -rf "$B/shim"
cp -a "$D2L/shim" "$B/shim"
sed -i -e 's/^\(#define DECON_F_HW_SW_TRIG\s*\)0x12860070$/\10x13960070/' \
	-e 's/^\(#define DECON_TRIG_VAL\s*\)0x1281$/\10x1010/' \
	-e 's/^\(#define PMU_INFORM2\s*\)0x16480808$/\10x105c0808/' \
	-e 's/^\(#define PMU_INFORM3\s*\)0x1648080c$/\10x105c080c/' "$B/shim/shim.S"
for want in 'DECON_F_HW_SW_TRIG\s*0x13960070' 'DECON_TRIG_VAL\s*0x1010' \
	'PMU_INFORM2\s*0x105c0808' 'PMU_INFORM3\s*0x105c080c'; do
	grep -q "^#define $want\$" "$B/shim/shim.S" ||
		die "the shim in $D2L changed: could not set $want"
done

if [ ! -f "$STOCK_BOOT" ]; then
	say "no $STOCK_BOOT: the kernel and modules are built, but not the boot" \
		"image. Back up BOOT from TWRP (stock or TWRP's own) and set STOCK_BOOT."
	exit 0
fi
python3 -I "$D2L/tools/extract-dtbh.py" "$STOCK_BOOT" "$B/dt-stock.img" > /dev/null

# BOOT is 40 MiB (hero-common BOARD_BOOTIMAGE_PARTITION_SIZE 41943040)
if [ -z "$LZ4" ] && [ "$(stat -c %s "$IMAGE")" -gt $((38 * 1024 * 1024)) ]; then
	say "the Image is over 38 MiB: carrying it LZ4-compressed"
	LZ4=1
fi
[ -z "$LZ4" ] || command -v lz4 > /dev/null || die "missing lz4"
make -C "$B/shim" CROSS_COMPILE="$CROSS" IMAGE="$IMAGE" DTB="$DTB" \
	DEV_RECOVERY="$DEV_RECOVERY" LZ4="${LZ4:-0}" > /dev/null
mkdir -p "$(dirname "$OUT")"
python3 -I "$D2L/tools/mkbootimg.py" --kernel "$B/shim/shim.bin" --dt "$B/dt-stock.img" -o "$OUT"
[ "$(stat -c %s "$OUT")" -le 41943040 ] || die "$OUT is bigger than BOOT (40 MiB)"
sha256sum "$OUT" | cut -d' ' -f1 > "$OUT.sha256"
say "$OUT ($KVER, dev-recovery=$DEV_RECOVERY, lz4=${LZ4:-0}); not flashed"
