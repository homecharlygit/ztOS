#!/bin/bash
# Make a TWRP-flashable zip of ztOS for the Galaxy S7 edge (SM-G935F, hero2lte):
# the root filesystem the installer built, ztOS's boot image, and an
# installer (update-binary) that formats USERDATA, unpacks the root there
# and flashes BOOT. No Samsung firmware goes in (nothing on this kernel
# needs any yet).
#
#   devices/samsung-hero2lte/twrp/make-zip.sh
#
# The zip's staging folder sits with the built root (build/ztos, which may
# be a link to a roomier disk): the root's tarball is over 1.5 GB.
#
# Needs, built first:
#   devices/samsung-hero2lte/kernel/build-boot.sh  -> out/ztos-hero2lte-boot.img
#   installer/ztos build --target hero2lte         -> build/ztos/hero2lte/root
#
# Environment:
#   BUSYBOX  a static aarch64 busybox for the installer (with unzip, unxz,
#            tar, sha256sum, blockdev, chroot), the one build-boot.sh used
#   XZ_OPT   xz settings (default: -6 -T0)
#   PASSWORD_HINT  the password the installer shows at the end (release
#            builds: the documented default); unset, it shows none, so a
#            personal password never goes into a zip
#
# Output: out/ztOS-hero2lte-<version>-<date>.zip (+ .sha256)
set -euo pipefail
LAYER=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=$(cd "$LAYER/../.." && pwd)
WORK=${ZTOS_WORK:-$ROOT/build/ztos}
R=$WORK/hero2lte/root
BOOTIMG=${BOOT_IMG:-$ROOT/out/ztos-hero2lte-boot.img}
VERSION=$(cat "$ROOT/VERSION")
DATE=$(date +%Y%m%d)
OUT=${OUT_ZIP:-$ROOT/out/ztOS-hero2lte-$VERSION-$DATE.zip}
STAGE=$WORK/hero2lte/twrp-zip

die() { echo "make-zip: $*" >&2; exit 1; }
say() { echo "make-zip: $*"; }

[ -x "$R/usr/lib/systemd/systemd" ] || die "no system at $R: run installer/ztos build --target hero2lte"
[ -f "$BOOTIMG" ] || die "no $BOOTIMG: run devices/samsung-hero2lte/kernel/build-boot.sh"
[ -n "${BUSYBOX:-}" ] && [ -f "$BUSYBOX" ] || die "set BUSYBOX to a static aarch64 busybox"
for tool in unshare xz python3 sha256sum getcap; do
	command -v "$tool" > /dev/null || die "missing $tool"
done
# the kernel's modules must be the ones in the root
KVER=$(strings "$BOOTIMG" | grep -m1 -o 'Linux version [^ ]*' | cut -d' ' -f3 || true)
if [ -n "$KVER" ] && [ ! -d "$R/usr/lib/modules/$KVER" ]; then
	die "the boot image is $KVER, but the root has no modules for it: build the system again"
fi
USERNAME=$(sed -n 's/^ZTOS_USER=//p' "$R/etc/ztos/user.conf" 2>/dev/null || true)

rm -rf "$STAGE"
mkdir -p "$STAGE/META-INF/com/google/android" "$STAGE/ztos"
Z=$STAGE/ztos

# The root, as root owns it: tarred inside the build's user namespace, where
# the files' owners are the system's own. GNU format for long names
# (busybox tar reads it); capabilities are listed apart, as busybox tar
# does not restore them.
say "packing the root filesystem (several minutes)"
export XZ_OPT=${XZ_OPT:--6 -T0}
unshare --map-auto --map-root-user sh -c '
	set -e
	cd "$1"
	getcap -r . 2>/dev/null | sed -E "s#^\./#/#; s# = # #; s#^([^ ]+) ([^=]+)=#\1 \2=#" > "$2/caps.txt"
	tar --format=gnu --numeric-owner --one-file-system -cpf - \
		--exclude=./var/cache/pacman/pkg/* --exclude=./tmp/* --exclude=./proc/* \
		--exclude=./sys/* --exclude=./dev/* --exclude=./run/* . | xz -c > "$2/rootfs.tar.xz"
' sh "$R" "$Z"
[ -s "$Z/rootfs.tar.xz" ] || die "packing the root failed"
say "$(wc -l < "$Z/caps.txt") files with capabilities"

cp "$BOOTIMG" "$Z/boot.img"
cp "$BUSYBOX" "$Z/busybox"
cp "$LAYER/twrp/update-binary" "$STAGE/META-INF/com/google/android/update-binary"
echo "# dummy: the installer is update-binary" > "$STAGE/META-INF/com/google/android/updater-script"
printf 'ZTOS_VERSION="%s"\nBUILD_DATE=%s\nKERNEL_VERSION="%s"\nZTOS_USER="%s"\nZTOS_PASSWORD_HINT="%s"\n' \
	"$VERSION" "$DATE" "${KVER:-?}" "${USERNAME:-ztos}" "${PASSWORD_HINT:-}" > "$Z/build-info"
(cd "$Z" && sha256sum boot.img rootfs.tar.xz > sha256sums)

# stored, not deflated: the root is xz already, and TWRP streams it. Never
# ZIP64: the installer unpacks with busybox unzip, which cannot read it (it
# takes ZIP64's placeholder sizes and runs on into the next file: "cannot
# unpack the installer's files"). Info-ZIP's zip wrote ZIP64 headers for the
# 1.6 GB root, so Python writes the zip, and the result is checked.
rm -f "$OUT"
python3 -I - "$STAGE" "$OUT" <<'PY'
import os, sys, zipfile
stage, out = sys.argv[1:]
with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED, allowZip64=False) as z:
    for top in ("META-INF", "ztos"):
        for d, _, files in sorted(os.walk(os.path.join(stage, top))):
            for f in sorted(files):
                path = os.path.join(d, f)
                z.write(path, os.path.relpath(path, stage))
with zipfile.ZipFile(out) as z:
    bad = [i.filename for i in z.infolist() if i.extract_version > 20 or i.compress_type]
    if bad:
        sys.exit("make-zip: not a plain stored zip (busybox unzip cannot read it): " + " ".join(bad))
PY
sha256sum "$OUT" | cut -d' ' -f1 > "$OUT.sha256"
say "$OUT ($(( $(stat -c %s "$OUT") / 1024 / 1024 )) MiB)"
