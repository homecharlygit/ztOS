# The Galaxy S8+ (SM-G955F, dream2lte) device layer, run by the installer
# inside the build namespace after the GSI part. Shared logic lives in
# devices/samsung-dream/layer-common.sh.
DREAM_DEVICE=dream2lte
DREAM_NAME="Samsung Galaxy S8+"
. "$DEVROOT/devices/samsung-dream/layer-common.sh"


# Mesa with the Mali-G71 derivative fix (mesa/build-mesa.sh), in /opt so the
# system's Mesa package stays as it is; the ztMETRO session (and the apps it
# starts) and logins use it. Without it, GTK4 and Firefox draw rounded and
# antialiased edges as half transparent blocks. ztMETRO itself needs no fix:
# it does not use derivatives on the G71.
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
