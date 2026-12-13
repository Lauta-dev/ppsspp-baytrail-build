# Build configuration — PPSSPP v1.16.6 for Celeron N2807 (Bay Trail / Silvermont)

This document records the exact choices behind `.github/workflows/build.yml`.
Everything here was verified against the upstream tag before the first build.

## 1. Inspected build host (not used for compilation)

The workstation is only used to orchestrate GitHub Actions, inspect upstream,
download and verify the artifact. **No PPSSPP code is compiled locally.**

| Item | Observed value |
| --- | --- |
| CPU | Intel Celeron N2807 @ 1.58 GHz, family 6 model 55 (0x37), 2 cores / 2 threads |
| CPU flags | `sse`, `sse2`, `ssse3`, `sse4_1`, `sse4_2`, `popcnt`, `movbe`, `rdrand`; **no AVX/AVX2/FMA** |
| RAM | 3.7 GiB (4.0 GiB swap) |
| Disk | 59 GiB free on `/`, 54 GiB free on `/home` |
| GPU | Intel Atom Processor Z36xxx/Z37xxx Graphics & Display (Bay Trail, `0xf31`) |
| OpenGL | Mesa 26.3.1, `Mesa Intel(R) HD Graphics (BYT)`, core/compat 4.2, GLES 3.0, accelerated |
| Distro | Arch Linux rolling, kernel 6.18.67 LTS, x86_64 |
| Git | 2.56.1 |
| GitHub CLI | 2.107.0, authenticated as `Lauta-dev` with `repo`/`workflow` scopes |

The N2807 is Silvermont. `-march=silvermont` is valid for this core and does not
imply AVX. The workstation OpenGL 4.2 result is evidence about the host Mesa
stack, not about the emulator's runtime performance.

## 2. Upstream source

| Item | Value |
| --- | --- |
| Repository | `https://github.com/hrydgard/ppsspp` |
| Tag | `v1.16.6` (annotated tag object `6af991b8e15bd6c46bfe5e05c3ce133775fae8ca`) |
| Commit | `ba0ce344937d17e177ec8656ab957f6b82facdda` |
| License | GPL-2.0-or-later (upstream `LICENSE.TXT`) |

The tag was inspected read-only. The orchestrator repository is **not a fork**
and never stores or uploads PPSSPP source; the runner clones it into
`$RUNNER_TEMP/ppsspp-src`.

### Upstream Linux workflow review

`.github/workflows/build.yml` at `v1.16.6` has Windows, UWP, Android, Qt,
libretro, macOS and Linux matrix entries. The Linux desktop entry:

- runs on `ubuntu-latest`;
- installs `libsdl2-dev libgl1-mesa-dev libglu1-mesa-dev libsdl2-ttf-dev libfontconfig1-dev`;
- builds with `./b.sh --headless --unittest`, Release configuration;
- uploads `PPSSPPSDL`, `PPSSPPHeadless` and `PPSSPPUnitTest`;
- has a separate `test` job that runs `PPSSPPUnitTest ALL` and
  `python test.py -g --graphics=software`.

There is **no official Linux AppImage job or packaging script** in `v1.16.6`.
The pipeline therefore reuses the official Linux dependency set, target names,
CMake defaults and unit tests, and adds its own AppDir/AppImage packaging.
The upstream `tarball.yml`, Android, Windows, UWP, Qt, libretro and macOS jobs
are intentionally not reused because they produce different platforms.

### Relevant upstream CMake defaults (v1.16.6)

- CMake >= 3.8, C++17; Linux SDL target is `PPSSPPSDL`.
- `USE_SYSTEM_LIBSDL2=ON` on Linux, `USE_SYSTEM_LIBPNG=ON`.
- `USE_FFMPEG=ON` with the bundled prebuilt `ffmpeg/linux/x86_64` submodule.
- `USE_DISCORD=ON`, `USE_MINIUPNPC=ON`, `USE_ARMIPS=ON` (bundled submodules).
- `USING_QT_UI=OFF` by default; Qt is not required for the SDL frontend.
- `VULKAN=ON` for Unix; Vulkan is compiled in but not selected by default.
- Release flags append `-O2 -D_NDEBUG` to CMake's Release flags, so the
  effective optimization level is `-O2`.
- `-msse2` is already added for x86/x86_64.
- On Linux, upstream sets `HTTPS_NOT_AVAILABLE` (no naett/libcurl), so the
  desktop build does not link the HTTP stack. This is upstream behavior and is
  preserved, not patched.

### Submodules

`git submodule update --init --recursive` is required (FFmpeg prebuilts,
glslang, SPIRV-Cross, rapidjson, armips, discord-rpc, miniupnp, zstd,
cpu_features, rcheevos, naett, freetype prebuilt, debugger assets). All stay in
the runner. They are not uploaded.

## 3. Build configuration

| Setting | Value | Reason |
| --- | --- | --- |
| Runner | `ubuntu-22.04` x86_64 | glibc 2.35 baseline; runs on the newer Arch glibc |
| Generator | Ninja | Faster, same CMake configuration |
| Build type | `Release` | Upstream default; effective `-O2` |
| Frontend | SDL desktop (`PPSSPPSDL`) | Requested Linux x86_64 SDL; Qt disabled |
| `USING_QT_UI` | `OFF` | Avoid unnecessary Qt dependency |
| `HEADLESS` | `OFF` | Not shipped; unit tests do not need the headless host |
| `UNITTEST` | `ON` | Builds `PPSSPPUnitTest` for CI |
| `USING_GLES2` / `USING_EGL` / `USING_FBDEV` | `OFF` | Desktop OpenGL, not mobile/EGL/fbdev |
| `USE_FFMPEG` | `ON`, `USE_SYSTEM_FFMPEG=OFF` | Bundled upstream FFmpeg prebuilts |
| `USE_SYSTEM_LIBSDL2` | `ON` | Links Ubuntu SDL2, later bundled into the AppImage |
| `USE_SYSTEM_LIBPNG` | `ON` | Matches upstream Linux CI |
| `USE_SYSTEM_LIBZIP/ZSTD/MINIUPNPC/SNAPPY` | `OFF` | Bundled static copies; no runner-specific linking |
| `USE_DISCORD` | `ON` | Upstream desktop feature set |
| `USE_MINIUPNPC` | `ON` | Upstream desktop feature set |
| `USE_ARMIPS` | `ON` | Upstream debugger/API feature set |
| `CMAKE_INSTALL_PREFIX` | `/opt/ppsspp-appimage` | Keeps compile-time `ASSETS_DIR` away from host `/usr/local` so the AppImage's exe-relative assets are used |
| `CMAKE_EXPORT_COMPILE_COMMANDS` | `ON` | CI proves every compile unit has the intended flags |

Debug sanitizers are off. Vulkan remains compiled in (`VULKAN=ON` is forced by
upstream for Unix); it is **not** the initial backend.

## 4. Compiler flags and CPU compatibility

Applied to **every** C and C++ compile unit through `CMAKE_C_FLAGS` and
`CMAKE_CXX_FLAGS`:

```text
-march=silvermont -mtune=silvermont
```

- `-march=silvermont`: generate code for the N2807's Silvermont core
  (SSE4.2, POPCNT, no AVX).
- `-mtune=silvermont`: schedule for Silvermont without changing the ISA level.
- `-O2`: effective Release optimization, matching upstream's appended flag.
- **No** `-march=native`, `-mtune=native`, `-mavx`, `-mavx2`, `-mavx512` or
  `-mfma` anywhere. This is enforced twice: the workflow refuses upstream build
  files containing those flags, and `verify-compile-flags.py` checks every entry
  in `compile_commands.json`.
- **LTO is not enabled.** Upstream Release does not use it; it raises build
  time/memory and changes code layout. There is no measurement on the target
  N2807 showing a benefit, and the task forbids claiming unmeasured gains.
  `-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON` would be the standard knob if a
  future measured experiment is desired, but it is not part of this artifact.

JIT preservation: PPSSPP's x86_64 JIT is compiled normally. Its use of AVX is
decided at runtime from `cpu_info.bAVX` (see `Core/MIPS/x86/X64IRCompFPU.cpp`),
not from the compile-time `-march`; the N2807 reports no AVX, while the JIT and
IR JIT remain available. No JIT/interpreter option is disabled.

## 4.1 Compiler cache (ccache)

Repeated runs reuse compiled objects through `ccache` and `actions/cache`:

- The upstream source is **still cloned fresh on every run**. Only compiler
  outputs are cached; no PPSSPP source or built AppImage is stored in the cache.
- CMake uses `CMAKE_C_COMPILER_LAUNCHER=ccache` and
  `CMAKE_CXX_COMPILER_LAUNCHER=ccache`; compilation flags are unchanged.
- `CCACHE_DIR` is `$GITHUB_WORKSPACE/.ccache`, `CCACHE_MAXSIZE=2G`, and
  `CCACHE_COMPILERCHECK=content` so entries are validated against the exact
  compiler binaries.
- `actions/cache/restore` runs before configuring with key
  `ccache-<os>-<tag>-<hash of workflow + scripts>`. The key changes when flags
  or build logic change, and `restore-keys` allow a warm start otherwise.
- The cache is saved with `actions/cache/save` right after the build, even if a
  later test fails, so a failing packaging step does not force a full rebuild.
- ccache validates each entry against the compiler content and full command
  line; a stale entry is a miss, not a wrong object. The produced binary is
  therefore equivalent to a clean build with the same toolchain and flags.
- First run after a key change is cold (full compile); subsequent runs report
  hit/miss counts in `logs/ccache-stats.log`.


## 5. Graphics backend selection (no patch)

Upstream `Core/ConfigValues.h` at `v1.16.6`:

```text
enum class GPUBackend {
    OPENGL = 0,
    DIRECT3D9 = 1,
    DIRECT3D11 = 2,
    VULKAN = 3,
};
```

`Core/Config.cpp::DefaultGPUBackend()` reaches its final Linux path and returns
`(int)GPUBackend::OPENGL` (the only non-Windows/non-Android/non-macOS return).
On a fresh profile, `GraphicsBackend` is therefore written as `OPENGL`.

`SDL/SDLMain.cpp` creates `SDLGLGraphicsContext` when the backend is `OPENGL`;
it only creates `SDLVulkanGraphicsContext` when the backend is `VULKAN`. If
Vulkan initialization fails, that code falls back to OpenGL. There is no
OpenGL-to-Vulkan fallback, so the initial OpenGL selection is not silently
replaced. No source patch is needed or applied.

The AppImage keeps Vulkan compiled but leaves the initial selection at OpenGL.
On Bay Trail there is normally no usable Vulkan driver; keeping the optional
backend does not affect OpenGL startup.

## 6. AppImage packaging

Name: `PPSSPP-1.16.6-BayTrail-x86_64.AppImage`.

- `AppDir/usr/bin/PPSSPPSDL`, with `assets/` next to the executable. Upstream
  `UI/NativeApp.cpp` registers `File::GetExeDirectory()/assets`, so no absolute
  host asset path is needed.
- `AppRun` prepends `usr/lib` to `LD_LIBRARY_PATH` and execs `PPSSPPSDL`.
- Desktop file and `ppsspp.png` icon come from upstream packaging metadata/icon.
- `linuxdeploy` is **not** used; bundling is explicit so no Mesa/ICD can slip in.
- Bundled: PPSSPP, SDL2/SDL2_ttf and libpng (exact list is emitted by CI).
- Host-provided by design: Mesa/OpenGL/EGL/Vulkan/DRM/GBM and DRI drivers,
  X11/Wayland clients, ALSA/Pulse/PipeWire, fontconfig/freetype/harfbuzz,
  glibc, **libstdc++/libgcc_s**, **zlib** and desktop base libraries. Mesa and
  LLVM on the host are built against the host C++ runtime; bundling Ubuntu
  22.04's older copies shadows it and broke OpenGL/EGL on Arch + Mesa 26
  (`Couldn't find matching GLX visual` / `Could not get EGL display`). The
  AppImage excludelist marks `libstdc++.so.6`, `libgcc_s.so.1` and
  `libz.so.1` as host-provided for this reason, and CI now rejects them.
- Consequence: the host must provide glibc >= 2.35 and libstdc++ with
  `GLIBCXX_3.4.30` or newer (Ubuntu 22.04+, current Arch/Fedora). This is
  already implied by the glibc baseline.
- `appimagetool` is pinned to release `1.9.1`, SHA-256
  `ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0`.
- The AppImage is built from an Ubuntu 22.04 build (glibc 2.35 symbol baseline),
  so it is compatible with the newer Arch glibc on the N2807.

## 7. Tests: CI vs physical hardware

| Test | Where | GPU required |
| --- | --- | --- |
| Upstream layout/backend/option checks | GitHub Actions | No |
| Every compile unit has Silvermont flags | GitHub Actions | No |
| `PPSSPPSDL --version` | GitHub Actions | No |
| `PPSSPPUnitTest ALL` | GitHub Actions | No |
| AppImage extraction, payload, assets, SHA-256 | GitHub Actions | No |
| `ldd` closure and no bundled Mesa/ICD | GitHub Actions | No |
| No bundled libstdc++/libgcc_s/zlib | GitHub Actions | No |
| Startup with OpenGL under Xvfb + Mesa llvmpipe | GitHub Actions | No (software GL) |
| OpenGL 4.2 capability of the real Bay Trail GPU | N2807 host (`glxinfo`) | Yes |
| AppImage startup on physical N2807 (OpenGL) | N2807, manual | Yes, pass |
| Actual game rendering/audio/controls/performance on N2807 | Pending user run | Yes |

The Xvfb test is explicitly a **software-rendering CI smoke test**. It does not
prove performance or driver correctness on the N2807's physical GPU.
