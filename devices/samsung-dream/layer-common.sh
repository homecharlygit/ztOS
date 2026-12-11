# Shared layer logic for Samsung Galaxy S8 (dreamlte) and S8+ (dream2lte).
# Sourced by devices/samsung-dream*/layer.sh with DREAM_DEVICE and DREAM_NAME set.
D=$DEVSRC
COMMON=$DEVROOT/devices/samsung-dream
K=$DEVROOT/build/$DREAM_DEVICE

step "adding the $DREAM_NAME ($DREAM_DEVICE) device layer"
if ! ls -d "$K"/modules/lib/modules/*/ > /dev/null 2>&1 || [ ! -x "$K/kfw" ]; then
	echo "no $DREAM_DEVICE kernel build in $K:" \
		"run devices/samsung-$DREAM_DEVICE/kernel/build-boot.sh first" >&2
	exit 1
fi

# ztOSIAL: the manifest (every backend is a GSI one: no vendor module yet)
install -d "$R/vendor/ztos"
cp -a "$D/vendor/ztos/." "$R/vendor/ztos/"
if [ -f "$D/README.md" ]; then
	install -m644 "$D/README.md" "$R/vendor/ztos/README-$DREAM_DEVICE.md"
fi
chown -R 0:0 "$R/vendor"

cp -a "$COMMON/overlay/." "$R/"             # fstab, firmware copy, Bluetooth address, audio route
if [ -f "$R/etc/fstab" ]; then
	sed -i 's/\([[:space:]]\)default\([,[:space:]]\)/\1defaults\2/g' "$R/etc/fstab"
fi
chmod 755 "$R"/usr/local/sbin/ztos-d2l-*

# kfw finds the CPU frequency plugin inside a Samsung kernel (ztos-d2l-firmware)
install -Dm755 "$K/kfw" "$R/usr/local/libexec/ztos-d2l/kfw"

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

# ztOSCOR-U: the MAX77865 PMIC driver (vibration motor and notification LED),
# no hotplug module (the kernel powers idle cores down), no sensor hub driver,
# sound from the ABOX card through PipeWire, and s2idle SoC sleep.
install -d "$R/etc/ztoscoru" "$R/var/lib/zrn-sleep"
: > "$R/var/lib/zrn-sleep/enabled"
cat > "$R/etc/ztoscoru/components" <<COMP
# ztOSCOR-U on the $DREAM_NAME ($DREAM_DEVICE). kind|id|argument|title
module|max77865_pmic|max77865-pmic|Vibration motor and notification light
unit|zrn-sleepd.service||SoC sleep
unit|zrnperfd.service||Performance
session|ztapps||App list
COMP

# zboot-firstboot and zboot-usb-gadget are every phone's (rootfs/overlay):
# grow the root to USERDATA, make the user; NCM + serial on 172.16.42.1.
DEVICE_UNITS="zboot-firstboot zboot-usb-gadget ztos-d2l-firmware ztos-d2l-btaddr ztos-d2l-audio bluetooth zrn-sleepd"

# Mesa with the Mali-G71 derivative fix (devices/samsung-dream2lte/mesa/build-mesa.sh),
# in /opt so the system's Mesa package stays as it is.
MESA=$DEVROOT/build/dream2lte/mesa-g71/stage/opt/mesa-g71
if [ -f "$MESA/share/glvnd/egl_vendor.d/50_mesa.json" ]; then
	have=$(cat "$MESA/VERSION" 2>/dev/null)
	want=$(ls -d "$R"/var/lib/pacman/local/mesa-[0-9]*-* | sed -E 's#.*/mesa-([0-9]+:)?([0-9.]+)-[0-9.]+$#\2#' | head -1)
	if [ "$have" = "$want" ]; then
		rm -rf "$R/opt/mesa-g71"
		install -d "$R/opt"
		cp -a "$MESA" "$R/opt/mesa-g71"
		chown -R 0:0 "$R/opt/mesa-g71"
		install -d "$R/etc/ztos"
		cat > "$R/etc/ztos/mesa-g71.env" <<'ENV'
# Mesa with the Mali-G71 derivative fix (devices/samsung-dream2lte/mesa),
# for as long as it matches the system's Mesa: after a Mesa update the
# system's is used until /opt/mesa-g71 is rebuilt for it.
m=/opt/mesa-g71
v=$(pacman -Q mesa 2>/dev/null | sed -E 's/.* ([0-9]+:)?([0-9.]+)-.*/\2/')
if [ -f $m/share/glvnd/egl_vendor.d/50_mesa.json ] && [ "$v" = "$(cat $m/VERSION 2>/dev/null)" ]; then
	case ":$LD_LIBRARY_PATH:" in
	*":$m/lib:"*) ;;
	*) export LD_LIBRARY_PATH=$m/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} ;;
	esac
	export GBM_BACKENDS_PATH=$m/lib/gbm
	export __EGL_VENDOR_LIBRARY_FILENAMES=$m/share/glvnd/egl_vendor.d/50_mesa.json
fi
unset m v
ENV
		grep -qs mesa-g71.env "$R/etc/ztos/session.env" ||
			echo '[ -f /etc/ztos/mesa-g71.env ] && . /etc/ztos/mesa-g71.env' >> "$R/etc/ztos/session.env"
		ln -sf /etc/ztos/mesa-g71.env "$R/etc/profile.d/ztos-mesa-g71.sh"
		echo "Mesa $have with the G71 fix in /opt/mesa-g71"
	else
		echo "build/dream2lte/mesa-g71 is Mesa ${have:-?}, the system has $want:" \
			"not installed (run devices/samsung-dream2lte/mesa/build-mesa.sh again)"
	fi
else
	echo "no Mesa with the G71 fix (devices/samsung-dream2lte/mesa/build-mesa.sh): the system's is used"
fi
