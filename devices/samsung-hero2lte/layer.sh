# The Galaxy S7 edge (SM-G935F, hero2lte) device layer, run by the installer
# inside the build namespace after the GSI part, with $R (the root), $DEVSRC
# (this folder), $DEVROOT (the device repository), step and ch (run in the
# root). Everything here is the S7 edge's own: the GSI carries none of it.
#
# The kernel is mainline 7.3 with Ivaylo Ivanov's Exynos 8890 series and
# ztOS's patches, built by kernel/build-boot.sh into $DEVROOT/build/hero2lte
# (the boot image is flashed on its own; this layer installs its modules).
D=$DEVSRC
K=${HERO2LTE_BUILD:-$DEVROOT/build/hero2lte}

step "adding the Galaxy S7 edge device layer"
if ! ls -d "$K"/modules/lib/modules/*/ > /dev/null 2>&1; then
	echo "no hero2lte kernel build in $K:" \
		"run devices/samsung-hero2lte/kernel/build-boot.sh first" >&2
	exit 1
fi

# ztOSIAL: the manifest (every backend is a GSI one or none)
install -d "$R/vendor/ztos"
cp -a --no-preserve=ownership "$D/vendor/ztos/." "$R/vendor/ztos/"
install -m644 "$D/README.md" "$R/vendor/ztos/README-hero2lte.md"
chown -R 0:0 "$R/vendor"

cp -a --no-preserve=ownership "$D/overlay/." "$R/"
[ -d "$D/overlay/usr/local/sbin" ] && chmod 755 "$R"/usr/local/sbin/ztos-h2l-* 2>/dev/null || true

# the kernel's modules, for the version(s) build-boot.sh made
for moddir in "$K"/modules/lib/modules/*/; do
	kver=$(basename "$moddir")
	rm -rf "$R/usr/lib/modules/$kver"
	install -d "$R/usr/lib/modules"
	cp -a "$moddir" "$R/usr/lib/modules/$kver"
	rm -f "$R/usr/lib/modules/$kver/build" "$R/usr/lib/modules/$kver/source"
	ch depmod -a "$kver" > /dev/null 2>&1 || true
done
chown -R 0:0 "$R/usr/lib/modules"

# ztOSCOR-U: none of the S9's modules, no modem, no sensor hub, no audio.
install -d "$R/etc/ztoscoru"
cat > "$R/etc/ztoscoru/components" <<'COMP'
# ztOSCOR-U on the Galaxy S7 edge (hero2lte). kind|id|argument|title
unit|zrnperfd.service||Performance
session|ztapps||App list
COMP

# zboot-firstboot (grow the root to USERDATA, make the user) and
# zboot-usb-gadget (NCM + serial on 172.16.42.1) are every phone's.
DEVICE_UNITS="zboot-firstboot zboot-usb-gadget"
