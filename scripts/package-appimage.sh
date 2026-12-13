#!/usr/bin/env bash
# Build a portable-ish AppImage from an already built PPSSPPSDL.
# The host desktop stack (Mesa/OpenGL/EGL/Vulkan, X11/Wayland, audio, fontconfig)
# is deliberately NOT bundled. The PPSSPP/SDL2/C++ runtime pieces are bundled.
set -euo pipefail

BUILD_DIR=${1:?usage: package-appimage.sh <build-dir> <source-dir> <version> <output-dir> <appimagetool>}
SRC_DIR=${2:?}
VERSION=${3:?}
OUT_DIR=${4:?}
APPIMAGETOOL=${5:?}

APPIMAGE_NAME="PPSSPP-${VERSION}-BayTrail-x86_64.AppImage"

for path in "$BUILD_DIR/PPSSPPSDL" "$BUILD_DIR/assets" "$SRC_DIR/icons/hicolor/256x256/apps/ppsspp.png"; do
	[[ -e "$path" ]] || { echo "ERROR: missing $path" >&2; exit 1; }
done
[[ -x "$APPIMAGETOOL" ]] || { echo "ERROR: $APPIMAGETOOL is not executable" >&2; exit 1; }
mkdir -p "$OUT_DIR"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
APPDIR="$WORK_DIR/AppDir"

mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib"
install -m 0755 "$BUILD_DIR/PPSSPPSDL" "$APPDIR/usr/bin/PPSSPPSDL"
cp -a "$BUILD_DIR/assets" "$APPDIR/usr/bin/assets"
cp "$SRC_DIR/icons/hicolor/256x256/apps/ppsspp.png" "$APPDIR/ppsspp.png"

cat > "$APPDIR/ppsspp.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=PPSSPP
GenericName=PSP Emulator
Comment=PPSSPP PSP emulator (Bay Trail / Silvermont build)
Exec=PPSSPPSDL
Icon=ppsspp
Terminal=false
Categories=Game;Emulator;
Keywords=PSP;PlayStation;emulator;
MimeType=application/x-cd-image;application/x-iso9660-image;application/x-compressed-iso;application/zip;
EOF

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE=$(dirname "$(readlink -f "$0")")
export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$HERE/usr/bin/PPSSPPSDL" "$@"
EOF
chmod 0755 "$APPDIR/AppRun"

# Libraries provided by the host desktop/base system. This list is intentionally
# explicit: bundling Mesa, a Vulkan ICD, X11 or audio clients is what breaks
# AppImages on the target machine.
is_host_library() {
	case "$1" in
		# glibc / dynamic loader
		ld-linux*|libc.so.*|libm.so.*|libmvec.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libresolv.so.*|libutil.so.*|libnsl.so.*|libanl.so.*|libthread_db.so.*)
			return 0 ;;
		# Mesa / OpenGL / EGL / Vulkan / GPU drivers -- MUST stay on the host
		libGL.so.*|libGLU.so.*|libEGL.so.*|libGLX.so.*|libGLdispatch.so.*|libOpenGL.so.*|libglapi.so.*|libgbm.so.*|libdrm.so.*|libvulkan.so.*|libGLESv2.so.*|libGLESv1_CM.so.*)
			return 0 ;;
		# X11 / Wayland client libraries (host desktop)
		libX11.so.*|libX11-xcb.so.*|libXext.so.*|libXau.so.*|libXdmcp.so.*|libxcb*.so.*|libXrandr.so.*|libXi.so.*|libXfixes.so.*|libXcursor.so.*|libXrender.so.*|libXss.so.*|libwayland-*.so.*|libxkbcommon*.so.*)
			return 0 ;;
		# Audio stack
		libasound.so.*|libpulse*.so.*|libjack.so.*|libpipewire*.so.*)
			return 0 ;;
		# System services / desktop base
		libdbus-1.so.*|libsystemd.so.*|libudev.so.*|libselinux.so.*|libmount.so.*|libblkid.so.*|libusb-1.0.so.*|libcap.so.*|libffi.so.*|libdecor-*.so.*)
			return 0 ;;
		# Font stack (host fontconfig caches/fonts)
		libfontconfig.so.*|libfreetype.so.*|libharfbuzz.so.*|libexpat.so.*|libbrotli*.so.*|libfribidi.so.*)
			return 0 ;;
	esac
	return 1
}

declare -A COPIED=()
QUEUE=("$APPDIR/usr/bin/PPSSPPSDL")
COUNT=0
while ((${#QUEUE[@]} > 0)); do
	ELF="${QUEUE[0]}"
	QUEUE=("${QUEUE[@]:1}")

	if ldd "$ELF" 2>/dev/null | grep -q 'not found'; then
		echo "ERROR: unresolved dependency while deploying $ELF:" >&2
		ldd "$ELF" >&2 || true
		exit 1
	fi

	while IFS= read -r LIB; do
		[[ -n "$LIB" ]] || continue
		BASE="$(basename "$LIB")"
		if is_host_library "$BASE"; then
			echo "host-provided: $BASE"
			continue
		fi
		if [[ -n "${COPIED[$BASE]:-}" ]]; then
			continue
		fi
		cp -L "$LIB" "$APPDIR/usr/lib/$BASE"
		chmod 0644 "$APPDIR/usr/lib/$BASE"
		COPIED[$BASE]=1
		QUEUE+=("$APPDIR/usr/lib/$BASE")
		COUNT=$((COUNT + 1))
		echo "bundled: $BASE <- $LIB"
	done < <(ldd "$ELF" 2>/dev/null | awk '$2 == "=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}')
done

if ((COUNT == 0)); then
	echo "ERROR: no libraries were bundled; packaging is suspicious" >&2
	exit 1
fi
if [[ ! -e "$APPDIR/usr/lib/libSDL2-2.0.so.0" ]]; then
	echo "ERROR: libSDL2-2.0.so.0 was not bundled" >&2
	exit 1
fi

echo "Bundled library count: $COUNT"
echo "Bundled libraries:"
find "$APPDIR/usr/lib" -maxdepth 1 -type f -printf '%f\n' | sort

echo "AppDir size before squashfs: $(du -sh "$APPDIR" | cut -f1)"

export ARCH=x86_64
export APPIMAGE_EXTRACT_AND_RUN=1
"$APPIMAGETOOL" --no-appstream "$APPDIR" "$OUT_DIR/$APPIMAGE_NAME"

chmod 0755 "$OUT_DIR/$APPIMAGE_NAME"
(
	cd "$OUT_DIR"
	sha256sum "$APPIMAGE_NAME" > "$APPIMAGE_NAME.sha256"
)
ls -lh "$OUT_DIR/$APPIMAGE_NAME" "$OUT_DIR/$APPIMAGE_NAME.sha256"
