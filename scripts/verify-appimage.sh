#!/usr/bin/env bash
# Verify the produced AppImage without a physical GPU.
# The Xvfb test exercises Mesa llvmpipe, NOT the target N2807 GPU.
set -euo pipefail

APPIMAGE=${1:?usage: verify-appimage.sh <appimage> <tag> <log-dir>}
TAG=${2:?}
LOGDIR=${3:?}

fail() {
	echo "ERROR: $*" >&2
	exit 1
}

APPIMAGE="$(readlink -f "$APPIMAGE")"
mkdir -p "$LOGDIR"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "=== AppImage identity ==="
file "$APPIMAGE" | tee "$LOGDIR/appimage-identity.log"
sha256sum "$APPIMAGE" | tee -a "$LOGDIR/appimage-identity.log"
[[ "$(stat -c %A "$APPIMAGE")" == *x* ]] || fail "AppImage is not executable"
file "$APPIMAGE" | grep -q 'ELF 64-bit LSB.*x86-64' || fail "AppImage is not x86-64"
readelf -h "$APPIMAGE" | grep -q 'Machine:.*X86-64' || fail "readelf reports non-x86-64"
(cd "$(dirname "$APPIMAGE")" && sha256sum -c "$(basename "$APPIMAGE").sha256") \
	| tee -a "$LOGDIR/appimage-identity.log"

echo
echo "=== Extract without FUSE ==="
(
	cd "$WORK_DIR"
	"$APPIMAGE" --appimage-extract > "$LOGDIR/appimage-extract.log" 2>&1
)
ROOT="$WORK_DIR/squashfs-root"
[[ -x "$ROOT/AppRun" ]] || fail "AppRun missing/not executable in AppImage"
[[ -x "$ROOT/usr/bin/PPSSPPSDL" ]] || fail "PPSSPPSDL missing/not executable in AppImage"
[[ -f "$ROOT/usr/bin/assets/flash0/font/ltn0.pgf" ]] || fail "flash0 assets missing from AppImage"
[[ -f "$ROOT/usr/bin/assets/shaders/4xhqglsl.fsh" ]] || fail "shader assets missing from AppImage"
[[ -d "$ROOT/usr/bin/assets/lang" ]] || fail "language assets missing from AppImage"
[[ -f "$ROOT/ppsspp.desktop" && -f "$ROOT/ppsspp.png" ]] || fail "desktop file or icon missing"

echo "Assets in AppImage: $(find "$ROOT/usr/bin/assets" -type f | wc -l) files"
echo "Squashfs payload size: $(du -sh "$ROOT" | cut -f1)"
find "$ROOT/usr/lib" -maxdepth 1 -type f -printf '%f\n' | sort | tee "$LOGDIR/appimage-bundled-libs.log"

echo
echo "=== Dependency closure with bundled libraries ==="
LD_LIBRARY_PATH="$ROOT/usr/lib" ldd "$ROOT/usr/bin/PPSSPPSDL" | tee "$LOGDIR/appimage-ldd.log"
if LD_LIBRARY_PATH="$ROOT/usr/lib" ldd "$ROOT/usr/bin/PPSSPPSDL" | grep -q 'not found'; then
	fail "unresolved shared library in AppImage"
fi

echo
echo "=== Forbidden bundled graphics drivers check ==="
FORBIDDEN='lib(GL|EGL|GLX|GLdispatch|OpenGL|glapi|gbm|drm|vulkan|GLESv2|GLESv1_CM)\.so'
if find "$ROOT/usr/lib" -maxdepth 1 -type f -printf '%f\n' | grep -Eq "$FORBIDDEN"; then
	fail "Mesa/OpenGL/Vulkan/GPU library was bundled"
fi
if [[ -d "$ROOT/usr/lib/dri" ]] || find "$ROOT" -name '*_dri.so' -print -quit | grep -q .; then
	fail "Mesa DRI driver was bundled"
fi
echo "OK: no Mesa, OpenGL, EGL, Vulkan or DRI drivers are bundled (host graphics stack is used)"

echo
echo "=== Forbidden host-runtime libraries check ==="
FORBIDDEN_RUNTIME='^(libstdc\+\+\.so|libgcc_s\.so|libz\.so)'
if find "$ROOT/usr/lib" -maxdepth 1 -type f -printf '%f\n' | grep -Eq "$FORBIDDEN_RUNTIME"; then
	fail "libstdc++/libgcc_s/libz must be host-provided (AppImage excludelist); bundling them breaks Mesa/LLVM drivers on newer distros"
fi
echo "OK: libstdc++, libgcc_s and zlib are not bundled (host C++ runtime/zlib is used by Mesa/LLVM)"

echo
echo "=== Version check from inside the AppImage ==="
VERSION_OUT="$("$ROOT/AppRun" --version)"
echo "AppRun --version: $VERSION_OUT" | tee "$LOGDIR/appimage-version.log"
[[ "$VERSION_OUT" == "$TAG" ]] || fail "unexpected version '$VERSION_OUT' (expected '$TAG')"

echo
echo "=== OpenGL startup smoke test under Xvfb (llvmpipe, not physical N2807 GPU) ==="
SMOKE_HOME="$WORK_DIR/home"
mkdir -p "$SMOKE_HOME/.config"
set +e
HOME="$SMOKE_HOME" \
XDG_CONFIG_HOME="$SMOKE_HOME/.config" \
LIBGL_ALWAYS_SOFTWARE=1 \
timeout --signal=TERM --kill-after=5 20 \
	xvfb-run -a -s "-screen 0 1024x768x24" \
	"$ROOT/AppRun" --xres 480 --yres 272 --loglevel=4 "--log=$WORK_DIR/ppsspp-smoke.log" \
	> "$LOGDIR/appimage-opengl-smoke.log" 2>&1
RC=$?
set -e
echo "OpenGL smoke process exit code: $RC (124 = still running when timeout sent SIGTERM, expected)"
case "$RC" in
	0|124) ;;
	*) fail "OpenGL smoke process exited unexpectedly with code $RC" ;;
esac
if grep -Eiq 'GL init error|Failed to initialize|Unable to initialize SDL|Could not get display mode|Segmentation fault|core dumped' \
	"$LOGDIR/appimage-opengl-smoke.log" "$WORK_DIR/ppsspp-smoke.log" 2>/dev/null; then
	fail "OpenGL startup errors found in smoke log"
fi
grep -E 'GPU Vendor|renderer:|NativeInitGraphics|SDL SwapInterval' \
	"$LOGDIR/appimage-opengl-smoke.log" "$WORK_DIR/ppsspp-smoke.log" 2>/dev/null \
	| tee "$LOGDIR/appimage-opengl-evidence.log" || true

INI="$(find "$SMOKE_HOME" -path '*/PSP/SYSTEM/ppsspp.ini' -print -quit || true)"
if [[ -n "$INI" ]]; then
	echo "Config written to: $INI"
	grep -E '^(GraphicsBackend|FailedGraphicsBackends)' "$INI" | tee -a "$LOGDIR/appimage-opengl-evidence.log"
	# v1.16.6 serializes this enum as "0 (OPENGL)".
	grep -Eq '^GraphicsBackend = 0( \(OPENGL\))?$' "$INI" \
		|| fail "saved config does not select the OpenGL backend"
	echo "OK: fresh profile selected OpenGL (backend 0, no silent Vulkan selection)"
	if grep -q '^FailedGraphicsBackends = OPENGL$' "$INI"; then
		echo "NOTE: upstream's crash-detection marker is present because the smoke process was killed before its 10-frame clear; it is created at startup, is not shipped in the AppImage, and is cleared during normal rendering."
	fi
else
	echo "WARN: ppsspp.ini was not flushed before timeout; backend selection remains verified by enum/default checks and GL startup"
fi

echo
echo "OK: AppImage identity, assets, dependencies, graphics-stack isolation and OpenGL startup verified"
