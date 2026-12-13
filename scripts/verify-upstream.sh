#!/usr/bin/env bash
# Fail early if the upstream tag does not have the layout/options/backend
# semantics this pipeline was validated against.
set -euo pipefail

SRC_DIR=${1:?usage: verify-upstream.sh <source-dir> <tag>}
TAG=${2:?usage: verify-upstream.sh <source-dir> <tag>}

fail() {
	echo "ERROR: $*" >&2
	exit 1
}

echo "Verifying upstream $TAG at $SRC_DIR"

for path in \
	CMakeLists.txt \
	SDL/SDLMain.cpp \
	Core/ConfigValues.h \
	Core/Config.cpp \
	UI/NativeApp.cpp \
	.github/workflows/build.yml; do
	[[ -f "$SRC_DIR/$path" ]] || fail "missing $path; upstream layout changed"
done

# Backend identifiers are persisted in ppsspp.ini. Do not silently build a
# binary where the numeric value of OPENGL changed.
grep -A10 'enum class GPUBackend' "$SRC_DIR/Core/ConfigValues.h" \
	| grep -Eq 'OPENGL = 0,' \
	|| fail "GPUBackend::OPENGL is not 0; backend compatibility changed"
grep -A10 'enum class GPUBackend' "$SRC_DIR/Core/ConfigValues.h" \
	| grep -Eq 'VULKAN = 3,' \
	|| fail "GPUBackend::VULKAN is not 3; backend compatibility changed"
grep -q 'return (int)GPUBackend::OPENGL;' "$SRC_DIR/Core/Config.cpp" \
	|| fail "Linux default GPU backend is no longer clearly OpenGL"

# Options used by .github/workflows/build.yml must exist in this tag.
for option in \
	USING_QT_UI HEADLESS UNITTEST USING_GLES2 USING_EGL USING_FBDEV \
	USE_FFMPEG USE_SYSTEM_FFMPEG USE_SYSTEM_LIBSDL2 USE_SYSTEM_LIBPNG \
	USE_SYSTEM_LIBZIP USE_SYSTEM_ZSTD USE_SYSTEM_MINIUPNPC USE_SYSTEM_SNAPPY \
	USE_DISCORD USE_MINIUPNPC USE_ARMIPS; do
	grep -q "option(${option} " "$SRC_DIR/CMakeLists.txt" \
		|| fail "CMake option $option is missing; build configuration is incompatible"
done

grep -q 'set(TargetBin PPSSPPSDL)' "$SRC_DIR/CMakeLists.txt" \
	|| fail "SDL target PPSSPPSDL not found"
grep -q 'File::GetExeDirectory() / "assets"' "$SRC_DIR/UI/NativeApp.cpp" \
	|| fail "portable exe-relative assets lookup is missing"

# The pipeline never allows host-CPU optimizations. Guard upstream changes.
if grep -RInE -- '-march=native|-mtune=native|-mavx|-mavx2|-mavx512' \
	"$SRC_DIR/CMakeLists.txt" "$SRC_DIR/cmake" >/tmp/upstream-native-flags.txt 2>/dev/null; then
	cat /tmp/upstream-native-flags.txt >&2
	fail "upstream build files contain native/AVX flags; refusing to build"
fi

echo "OK: tag/layout/CMake options/backend checks passed"
echo "  tag:    $TAG"
echo "  commit: $(git -C "$SRC_DIR" rev-parse HEAD)"
echo "  OPENGL=0, VULKAN=3, Linux default=OPENGL"
echo "  exe-relative assets lookup present"
echo "  no -march=native / -mtune=native / AVX flags in build files"
