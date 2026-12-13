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
		# C++/compiler runtime and zlib: host-provided. Mesa/LLVM drivers on
		# newer distros are built against the host libstdc++/libgcc (and link
		# host zlib). Bundling Ubuntu 22.04's older copies shadows them and
		# makes OpenGL init fail on e.g. Arch + Mesa 26 ("Couldn't find
		# matching GLX visual" / "Could not get EGL display"). Both are on the
		# AppImage excludelist for this reason.
		libstdc++.so.*|libgcc_s.so.*|libz.so.*)
			return 0 ;;
		# Mesa / OpenGL / EGL / Vulkan / GPU drivers -- MUST stay on the host
		libGL.so.*|libGLU.so.*|libEGL.so.*|libGLX.so.*|libGLdispatch.so.*|libOpenGL.so.*|libglapi.so.*|libgbm.so.*|libdrm.so.*|libvulkan.so.*|libGLESv2.so.*|libGLESv1_CM.so.*)
			return 0 ;;
		# X11 / Wayland client libraries (host desktop)
		libX*.so.*|libxcb*.so.*|libwayland-*.so.*|libxkbcommon*.so.*)
			return 0 ;;
		# Audio stack
		libasound.so.*|libpulse*|libjack.so.*|libpipewire*.so.*)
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

# Follow only each ELF's direct NEEDED entries. Using flattened `ldd` output
# would also pull transitive dependencies of host-provided libraries (for
# example PulseAudio private helpers), mixing host and bundled audio stacks.
declare -A COPIED=()
QUEUE=("$APPDIR/usr/bin/PPSSPPSDL")
COUNT=0
while ((${#QUEUE[@]} > 0)); do
	ELF="${QUEUE[0]}"
	QUEUE=("${QUEUE[@]:1}")

	LDD_OUT="$(ldd "$ELF" 2>/dev/null || true)"
	if grep -q 'not found' <<< "$LDD_OUT"; then
		echo "ERROR: unresolved dependency while deploying $ELF:" >&2
		echo "$LDD_OUT" >&2
		exit 1
	fi

	while IFS= read -r NEEDED; do
		[[ -n "$NEEDED" ]] || continue
		if is_host_library "$NEEDED"; then
			echo "host-provided: $NEEDED"
			continue
		fi
		if [[ -n "${COPIED[$NEEDED]:-}" ]]; then
			continue
		fi
		LIB_PATH="$(awk -v n="$NEEDED" '$1 == n && $2 == "=>" {print $3}' <<< "$LDD_OUT")"
		if [[ -z "$LIB_PATH" || "$LIB_PATH" == "not" || ! -f "$LIB_PATH" ]]; then
			echo "ERROR: could not resolve $NEEDED while deploying $ELF" >&2
			echo "$LDD_OUT" >&2
			exit 1
		fi
		cp -L "$LIB_PATH" "$APPDIR/usr/lib/$NEEDED"
		chmod 0644 "$APPDIR/usr/lib/$NEEDED"
		COPIED[$NEEDED]=1
		QUEUE+=("$APPDIR/usr/lib/$NEEDED")
		COUNT=$((COUNT + 1))
		echo "bundled: $NEEDED <- $LIB_PATH"
	done < <(readelf -d "$ELF" 2>/dev/null \
		| sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')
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
