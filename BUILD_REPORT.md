# Build report — PPSSPP v1.16.6 BayTrail AppImage

Status: **in progress — awaiting first GitHub Actions run.**

This report will be replaced with the actual run evidence after the workflow
succeeds: run URL, upstream commit built, toolchain, compile/test output,
AppImage SHA-256 and size, downloaded artifact path, local verification and
remaining physical-N2807 tests.

## Planned evidence

- Repository: `https://github.com/Lauta-dev/ppsspp-baytrail-build`
- Workflow: `.github/workflows/build.yml`
- Artifact: `PPSSPP-1.16.6-BayTrail-x86_64.AppImage`
- CI: compile-flag audit, unit tests, AppImage extraction/ldd/asset checks,
  OpenGL startup under Xvfb + llvmpipe.
- Local: SHA-256, architecture, permissions, `--version`, dependency check.
- Pending on physical N2807: actual OpenGL game rendering, audio, input,
  save compatibility and performance measurements.
