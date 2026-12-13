# PPSSPP BayTrail AppImage builder

Public GitHub Actions orchestration repository for a **PPSSPP v1.16.6 x86_64
AppImage** tuned for the **Intel Celeron N2807 (Bay Trail / Silvermont)**.

- Upstream: `https://github.com/hrydgard/ppsspp`, tag `v1.16.6`
- Source commit: `ba0ce344937d17e177ec8656ab957f6b82facdda`
- Artifact: `PPSSPP-1.16.6-BayTrail-x86_64.AppImage`
- Build host: GitHub-hosted `ubuntu-22.04` x86_64
- Backend: OpenGL initial/default; Vulkan compiled but not selected
- ISA: `-march=silvermont -mtune=silvermont`, no AVX, no `-march=native`

This is **not a fork**. It contains only the workflow, documentation and small
packaging/verification scripts. PPSSPP source is cloned inside the runner and is
never committed, uploaded as source, or included in the AppImage.

## Run the workflow

```bash
gh workflow run build.yml \
  -R Lauta-dev/ppsspp-baytrail-build \
  -f tag=v1.16.6

gh run list -R Lauta-dev/ppsspp-baytrail-build --workflow build.yml
gh run watch <run-id> -R Lauta-dev/ppsspp-baytrail-build --exit-status
```

Only `v1.16.6` is validated. To attempt another tag, pass
`-f allow_untested_tag=true`; the workflow still re-checks the upstream layout,
CMake options, backend enum and flags before building. If upstream changed,
the run fails instead of silently producing a different configuration.

## Download the artifact

```bash
gh run download <run-id> \
  -R Lauta-dev/ppsspp-baytrail-build \
  -n PPSSPP-1.16.6-BayTrail-x86_64 \
  -D ~/Downloads/PPSSPP-BayTrail
```

Verify and run:

```bash
cd ~/Downloads/PPSSPP-BayTrail
sha256sum -c PPSSPP-1.16.6-BayTrail-x86_64.AppImage.sha256
chmod +x PPSSPP-1.16.6-BayTrail-x86_64.AppImage
./PPSSPP-1.16.6-BayTrail-x86_64.AppImage --version
./PPSSPP-1.16.6-BayTrail-x86_64.AppImage
```

If FUSE is unavailable, use `--appimage-extract-and-run` or extract it:
`./PPSSPP-1.16.6-BayTrail-x86_64.AppImage --appimage-extract`.

### If an earlier build crashed at startup

PPSSPP records `FailedGraphicsBackends = OPENGL` in
`~/.config/ppsspp/PSP/SYSTEM/ppsspp.ini` when a run dies before its first 10
frames. A later run then refuses OpenGL without retrying it. If you tested the
earlier AppImage that failed with `Couldn't find matching GLX visual`, remove
that line (or delete `ppsspp.ini`) before launching the fixed build. A fresh
profile also works. This is upstream crash-recovery behavior, not a backend
fallback.

## What CI validates

- upstream tag/commit, CMake option names and `GPUBackend::OPENGL = 0`;
- every C/C++ compile command uses Silvermont flags and no native/AVX flags;
- Release build, `PPSSPPSDL --version`, and `PPSSPPUnitTest ALL`;
- AppImage x86-64 identity, SHA-256, executable permissions and extracted payload;
- `ldd` dependency closure and absence of bundled Mesa/OpenGL/Vulkan/DRI drivers;
- absence of bundled `libstdc++`, `libgcc_s` and `zlib` (host-provided);
- OpenGL startup under Xvfb with Mesa llvmpipe (software GL, not the N2807 GPU).

The built AppImage was also started manually on the target Celeron N2807 and
reached `NativeInitGraphics completed` with `Mesa Intel(R) HD Graphics (BYT)`
OpenGL 4.2. That physical test found and fixed a host-runtime bundling bug that
CI alone could not reproduce. Actual game rendering, audio, input, saves and
performance measurements on the N2807 are still pending.

The source is cloned fresh on every run, but compiled objects are reused through
`ccache` + `actions/cache` when the tag, workflow and scripts are unchanged, so
reruns do not recompile the whole emulator. The cache never contains PPSSPP
source or the artifact. See [BUILD_CONFIG.md](BUILD_CONFIG.md#41-compiler-cache-ccache).

See [BUILD_CONFIG.md](BUILD_CONFIG.md) for the full rationale and
[BUILD_REPORT.md](BUILD_REPORT.md) for the actual run, checksums and test
results. Physical N2807 gameplay/performance testing remains a user-side test.

## Runtime expectations

The AppImage uses the host graphics/audio/font stack, as required. A normal
x86_64 Linux desktop with glibc >= 2.35, libstdc++ >= `GLIBCXX_3.4.30`,
X11/Wayland, OpenGL and ALSA/PulseAudio is expected. `libstdc++`, `libgcc_s`
and `zlib` are deliberately **not** bundled: Mesa/LLVM on newer distros are
built against the host C++ runtime, and bundling older copies breaks driver
loading. No Mesa or GPU driver is bundled; Mesa 26.3.1 reports OpenGL 4.2
on the target Bay Trail GPU. PPSSPP's OpenGL backend needs a much lower level,
so the host stack is sufficient in principle; actual gameplay is for the owner
to verify.

No performance claims are made for the `-march=silvermont` build until it is
measured on the actual N2807.
