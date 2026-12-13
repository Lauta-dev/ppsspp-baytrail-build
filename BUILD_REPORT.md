# Build report — PPSSPP v1.16.6 BayTrail AppImage

Status: **complete — AppImage built in GitHub Actions, downloaded and started with
OpenGL on the physical Celeron N2807. Gameplay/performance testing remains pending.**

## Result

| Item | Value |
| --- | --- |
| Orchestration repo | https://github.com/Lauta-dev/ppsspp-baytrail-build |
| Successful Actions run | https://github.com/Lauta-dev/ppsspp-baytrail-build/actions/runs/49146869222 |
| Run commit | `f2a679d2ca1262aec07dd6f03a60b20f83564752` |
| Upstream repo | https://github.com/hrydgard/ppsspp |
| Upstream tag | `v1.16.6` |
| Upstream commit | `ba0ce344937d17e177ec8656ab957f6b82facdda` (2023-10-12) |
| Artifact | `PPSSPP-1.16.6-BayTrail-x86_64.AppImage` |
| Local path | `~/Downloads/PPSSPP-BayTrail/PPSSPP-1.16.6-BayTrail-x86_64.AppImage` |
| SHA-256 | `e273755973a11302d713c039167a0f4e0f6576ea32f6baa5542b743cfdb5218d` |
| Size | 23,681,528 bytes (22.6 MiB) |
| Architecture | x86-64 ELF, executable (`-rwxr-xr-x`) |
| Version output | `v1.16.6` |
| Initial graphics backend | OpenGL (`GraphicsBackend = 0 (OPENGL)`) |
| Vulkan | Compiled in; detected by the host, not selected as initial backend |
| Build time (cached run) | job 2m48s; `Build Release` 33s with 100% ccache hits |

The SHA-256 file next to the AppImage validates with `sha256sum -c`.

## Physical verification on the target N2807

This is the test CI cannot perform. It changed the packaging result.

### First artifact: OpenGL failed, then SIGSEGV

The first downloaded AppImage (from run `49145116381`) failed on the N2807:

```text
Failed graphics backends: OPENGL
SDL_CreateWindow failed for GL 4.6: Couldn't find matching GLX visual
... (every version down to 3.0) ...
GL init error ''
SIGSEGV
```

The host itself was healthy: Mesa 26.3.1 reported
`Mesa Intel(R) HD Graphics (BYT)`, OpenGL 4.2 core/compat and 208 GLX visuals
including depth-24/stencil-8 double-buffered RGBA8 configs.

### Diagnosis

The AppImage bundled Ubuntu 22.04's `libstdc++.so.6`, `libgcc_s.so.1` and
`libz.so.1`. The host Arch Mesa/LLVM stack is built against the host C++ runtime.
`LD_LIBRARY_PATH` made the older bundled copies shadow it, so Mesa's driver could
not initialize (GLX visual failure with X11, `Could not get EGL display` when
forcing Wayland). The same AppImage passed CI because the runner's Mesa 23.2
matches its own Ubuntu 22.04 runtime.

Controlled runs on the N2807, extracting the same AppImage and changing only
`LD_LIBRARY_PATH`:

| Bundled set | Result |
| --- | --- |
| all six libraries (original artifact) | SIGSEGV, OpenGL fails |
| SDL2 + SDL2_ttf + libpng + **libstdc++/libgcc** | SIGSEGV, OpenGL fails |
| SDL2 + SDL2_ttf + libpng + zlib (host C++ runtime) | stays running |
| SDL2 + SDL2_ttf + libpng only (host C++ runtime + zlib) | stays running |

All three libraries are on the official AppImage excludelist. The fix is to let
the host provide them; no PPSSPP source patch is involved.

### Fixed artifact: OpenGL starts on the real GPU

The rebuilt AppImage (run `49146869222`, commit `f2a679d`) was run on the N2807
with a fresh profile, on a Wayland session (XWayland available), for 20 seconds:

```text
GPU Vendor : Intel ; renderer: Mesa Intel(R) HD Graphics (BYT)
             version str: 4.2 (Core Profile) Mesa 26.3.1-arch1.3
NativeInitGraphics completed
Config saved (clearFailedGPUBackends)
```

- process still alive when the timeout sent SIGTERM (exit 124), no SIGSEGV;
- saved profile: `GraphicsBackend = 0 (OPENGL)`, `FailedGraphicsBackends = `;
- bundled libraries now only `libSDL2-2.0.so.0`, `libSDL2_ttf-2.0.so.0`,
  `libpng16.so.16`; `libstdc++`, `libgcc_s` and `libz` resolve from the host;
- `ldd` with the bundled directory reports no missing libraries;
- Vulkan was detected on the host but the initial backend remained OpenGL.

The run was repeated from the final `~/Downloads/PPSSPP-BayTrail/` path with the
same result.

### Important for profiles created by the broken build

Upstream PPSSPP writes `FailedGraphicsBackends = OPENGL` at startup and expects a
successful run to clear it. After the broken build crashed, the existing profile
kept that marker, so PPSSPP refuses OpenGL without retrying it. Before using the
fixed AppImage, remove the line or delete the profile:

```bash
sed -i '/^FailedGraphicsBackends =/d' ~/.config/ppsspp/PSP/SYSTEM/ppsspp.ini
# or, to reset everything:
rm ~/.config/ppsspp/PSP/SYSTEM/ppsspp.ini
```

This is crash-recovery bookkeeping, not graphics fallback. The fixed build clears
the marker by itself when it reaches normal rendering.

## GitHub Actions runs

| Run | Commit | Result | Notes |
| --- | --- | --- | --- |
| [49144097733](https://github.com/Lauta-dev/ppsspp-baytrail-build/actions/runs/49144097733) | `0c828cd` | failure | Build/tests/packaging passed; verification rejected the real ini enum format (`0 (OPENGL)`) and over-bundled host audio transitives |
| [49145116381](https://github.com/Lauta-dev/ppsspp-baytrail-build/actions/runs/49145116381) | `4b1d9d6` | success | First usable artifact; later found to bundle `libstdc++/libgcc/libz` |
| [49146206089](https://github.com/Lauta-dev/ppsspp-baytrail-build/actions/runs/49146206089) | `3d8dd2a` | success | ccache added; cold run, 849 misses |
| [49146869222](https://github.com/Lauta-dev/ppsspp-baytrail-build/actions/runs/49146869222) | `f2a679d` | success | Fixed host-runtime packaging; **849/849 ccache hits**; final artifact |

All successful runs performed the full upstream clone, submodules, Release build,
compile-flag audit, `PPSSPPUnitTest ALL`, AppImage packaging, extraction,
dependency/graphics-isolation checks and the Xvfb OpenGL smoke test.

## Compiler cache

- `ccache` + `actions/cache/restore`/`save`, `CCACHE_DIR=$GITHUB_WORKSPACE/.ccache`,
  `CCACHE_MAXSIZE=2G`, `CCACHE_COMPILERCHECK=content`.
- Source is still cloned fresh each run; only compiled objects are cached.
- Key: `ccache-<os>-<tag>-<hash(workflow, scripts)>`, with restore keys by OS/tag.
- Cold run: 849/849 misses, cache ~20 MB.
- Cached run: **849/849 hits (100%)**, 1698/1700 primary-storage hits,
  `Build Release` 33 seconds, whole job 2m48s.
- The cache is saved immediately after the build, even if a later test fails, so
  packaging/test failures do not force a full recompile.

## Build configuration (summary)

Full rationale: [BUILD_CONFIG.md](BUILD_CONFIG.md).

- Runner: `ubuntu-22.04` x86_64, GCC 11.4.0, CMake 3.31.6, Ninja 1.13.2.
- Target: SDL desktop `PPSSPPSDL`, Release, no Qt.
- Flags: `-O2` (upstream Release) plus `-march=silvermont -mtune=silvermont`
  on every C/C++ unit; no native/AVX/AVX2 flags; LTO intentionally disabled.
- CMake: `USING_QT_UI=OFF`, `HEADLESS=OFF`, `UNITTEST=ON`,
  `USING_GLES2/EGL/FBDEV=OFF`, FFmpeg on, system SDL2/libpng on.
- Install prefix `/opt/ppsspp-appimage` so the exe-relative `assets/` directory
  wins; assets are placed at `usr/bin/assets`.
- Vulkan compiled in, OpenGL remains the Linux default (`GPUBackend::OPENGL = 0`).
- JIT untouched; AVX use is runtime-gated by `cpu_info.bAVX` (N2807 has no AVX).
- AppImage tooling pinned to appimagetool 1.9.1 with SHA-256 verification.

## Validation performed

| Check | Where | Result |
| --- | --- | --- |
| Upstream layout/options/backend enum | CI | pass |
| Every compile unit uses Silvermont and no AVX/native flags | CI | pass |
| `PPSSPPSDL --version` | CI + local | `v1.16.6` |
| `PPSSPPUnitTest ALL` | CI | pass |
| AppImage extraction, assets, checksum, permissions | CI + local | pass |
| `ldd` closure, no Mesa/OpenGL/Vulkan/DRI drivers bundled | CI + local | pass |
| No `libstdc++`/`libgcc_s`/`libz` bundled | CI + local | pass |
| OpenGL startup under Xvfb + llvmpipe | CI | pass (software GL) |
| OpenGL startup on physical Bay Trail GPU | N2807, manual | pass (OpenGL 4.2, Mesa 26.3.1) |
| Game rendering, audio, input, saves | N2807, manual | **pending** |
| Performance/FPS measurements | N2807, manual | **pending — no claims made** |

## Limitations

- CI's Xvfb test uses Mesa **llvmpipe**, not the N2807 GPU. Physical GPU behavior
  is covered only by the manual startup test above.
- The AppImage requires host glibc >= 2.35 and libstdc++ with
  `GLIBCXX_3.4.30` or newer (implied by the glibc baseline). This is deliberate:
  Mesa/LLVM must use the host C++ runtime and zlib.
- No Mesa, DRI driver, Vulkan ICD, X11/Wayland client or audio stack is bundled.
- Vulkan is available on this host but is not the initial backend; no fallback
  from OpenGL to Vulkan was introduced.
- No performance benefit is claimed for the Silvermont build until it is measured
  on the N2807 with the same workload against a reference build.
