#!/bin/bash
# Build Mesa (Panfrost only) with the Mali-G71 derivative fix, for
# /opt/mesa-g71 in the Galaxy S8+'s image (layer.sh installs it, and
# /etc/ztos/session.env points the ztMETRO session at it).
#
#   devices/samsung-dream2lte/mesa/build-mesa.sh
#
# On the G71, Panfrost's CLPER reads zero from every lane, so dFdx/dFdy/
# fwidth were +/- the value itself and fwidth()-based antialiasing (GTK4,
# Firefox's rounded clips) drew half transparent blocks. The patch (from
# dream2lte-mainline tools/mesa-g71, rebased onto Mesa 26.3) returns a tiny
# positive derivative there instead: hard edges, correct shapes. ztMETRO
# itself does not use derivatives on the G71 (it works the edges out on the
# CPU), so this is for the apps.
#
# Builds against the system the installer made (build/ztos/dream2lte/root),
# at the Mesa version installed there, so run it after `ztos build --target
# dream2lte`, and build the system once more to put it in the image.
#
# Needs on the computer: meson, ninja, clang, llvm, libclc,
# spirv-llvm-translator (Mesa's CL kernel compiler is built for the
# computer), python3 (mako is put in a venv), curl and an aarch64-linux-gnu
# cross toolchain.
#
# Output: build/dream2lte/mesa-g71/stage/opt/mesa-g71
set -euo pipefail
LAYER=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=$(cd "$LAYER/../.." && pwd)
R=${ZTOS_ROOT:-$ROOT/build/ztos/dream2lte/root}
W=$ROOT/build/dream2lte/mesa-g71
PATCH=$LAYER/mesa/0001-pan-bi-fix-derivatives-on-Mali-G71-and-the-v6-CLPER-.patch
CROSS=${CROSS_COMPILE:-aarch64-linux-gnu-}

die() { echo "build-mesa: $*" >&2; exit 1; }
say() { echo "build-mesa: $*"; }

[ -d "$R/var/lib/pacman/local" ] || die "no system at $R: run ztos build --target dream2lte first"
for tool in meson ninja clang llvm-config curl python3 "${CROSS}gcc"; do
	command -v "$tool" > /dev/null || die "missing $tool"
done
V=$(ls -d "$R"/var/lib/pacman/local/mesa-[0-9]*-* 2>/dev/null | sed -E 's#.*/mesa-([0-9]+:)?([0-9.]+)-[0-9.]+$#\2#' | head -1)
[ -n "$V" ] || die "no mesa package in $R"
say "Mesa $V (the image's)"
mkdir -p "$W" && cd "$W"

# the sources, patched
if [ ! -d mesa-$V ]; then
	curl -fL "https://archive.mesa3d.org/mesa-$V.tar.xz" | tar -xJf -
	patch -d mesa-$V -p1 < "$PATCH"
fi

# a sysroot from the image: headers and libraries. The cross linker has no
# sysroot support, so linker scripts get relative paths and absolute
# library links are made relative.
S=$W/sysroot
if [ ! -d "$S/usr/lib" ] || [ "$(cat "$S/.mesa" 2>/dev/null)" != "$V" ]; then
	say "making a sysroot from $R"
	rm -rf "$S" && mkdir -p "$S/usr/share"
	cp -a "$R/usr/include" "$S/usr/"
	(cd "$R/usr" && tar -cf - --ignore-failed-read --exclude=lib/firefox --exclude='lib/python3*' \
		--exclude=lib/modules --exclude=lib/firmware --exclude=lib/gcc \
		--exclude='lib/libLLVM*' --exclude='lib/libgallium*' --exclude=lib/jvm \
		--exclude='lib/qt6' --exclude=lib/waydroid lib) | tar -C "$S/usr" -xf -
	for d in pkgconfig wayland-protocols wayland; do
		[ -d "$R/usr/share/$d" ] && cp -a "$R/usr/share/$d" "$S/usr/share/"
	done
	ln -sfn usr/lib "$S/lib"; ln -sfn usr/lib "$S/lib64"; ln -sfn lib "$S/usr/lib64"
	find "$S/usr/lib" -maxdepth 1 -name '*.so' -size -4k -type f -print0 |
		xargs -0 grep -lZ 'GROUP\|INPUT' 2>/dev/null |
		xargs -0 -r sed -i -E 's#(/usr)?/lib(64)?/##g'
	find "$S/usr/lib" -maxdepth 1 -type l -lname '/*' | while read -r l; do
		ln -sfn "$(basename "$(readlink "$l")")" "$l"
	done
	echo "$V" > "$S/.mesa"
fi

# mako and yaml for Mesa's code generators, without touching the system Python
[ -x venv/bin/python ] || { python3 -m venv --system-site-packages venv && venv/bin/pip install -q mako pyyaml; }
export PATH=$W/native-install/bin:$W/venv/bin:$PATH

# build-time tools for the computer: Mesa's CL compiler and Panfrost's
# kernel precompiler, at the same version
if [ "$(cat native-install/.mesa 2>/dev/null)" != "$V" ]; then
	say "building Mesa's build tools for this computer"
	rm -rf native native-install
	meson setup native mesa-$V --prefix="$W/native-install" --buildtype=release \
		-Dplatforms= -Dgallium-drivers=panfrost -Dvulkan-drivers= -Degl=disabled \
		-Dgbm=disabled -Dglx=disabled -Dgles1=disabled -Dgles2=disabled -Dopengl=false \
		-Dglvnd=disabled -Dllvm=enabled -Dmesa-clc=enabled -Dinstall-mesa-clc=true \
		-Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true -Dvideo-codecs= \
		-Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled -Dbuild-tests=false \
		-Dgallium-va=disabled -Dgallium-rusticl=false -Dtools= > native-setup.log
	ninja -C native install > native-build.log
	echo "$V" > native-install/.mesa
fi

cat > cross.ini <<EOF
[binaries]
c = '${CROSS}gcc'
cpp = '${CROSS}g++'
ar = '${CROSS}ar'
strip = '${CROSS}strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-isystem', '$S/usr/include']
cpp_args = ['-idirafter', '$S/usr/include']
c_link_args = ['-L$S/usr/lib', '-Wl,-rpath-link,$S/usr/lib']
cpp_link_args = ['-L$S/usr/lib', '-Wl,-rpath-link,$S/usr/lib']

[properties]
sys_root = '$S'
pkg_config_libdir = '$S/usr/lib/pkgconfig:$S/usr/share/pkgconfig'
needs_exe_wrapper = true

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF
if [ "$(cat build/.mesa 2>/dev/null)" != "$V" ]; then
	rm -rf build
	meson setup build mesa-$V --cross-file cross.ini \
		--prefix=/opt/mesa-g71 --libdir=lib --buildtype=release -Db_ndebug=true \
		-Dplatforms=wayland -Dgallium-drivers=panfrost -Dvulkan-drivers= -Degl=enabled \
		-Dgbm=enabled -Dglx=disabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true \
		-Dglvnd=enabled -Dllvm=disabled -Dmesa-clc=system -Dprecomp-compiler=system \
		-Dvideo-codecs= -Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled \
		-Dbuild-tests=false -Dgallium-va=disabled -Dgallium-rusticl=false -Dtools= > setup.log
	echo "$V" > build/.mesa
fi
say "building Mesa for the phone"
ninja -C build > build.log
rm -rf stage && DESTDIR=$W/stage ninja -C build install > install.log
J=stage/opt/mesa-g71/share/glvnd/egl_vendor.d/50_mesa.json
sed -i 's#"library_path" : "libEGL_mesa.so.0"#"library_path" : "/opt/mesa-g71/lib/libEGL_mesa.so.0"#' "$J"
grep -q /opt/mesa-g71/lib/libEGL_mesa.so.0 "$J" || die "could not point $J at /opt/mesa-g71"
echo "$V" > stage/opt/mesa-g71/VERSION
say "$W/stage/opt/mesa-g71 (Mesa $V with the G71 fix)"
