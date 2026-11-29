# rlottie (vendored)

Source: https://github.com/Samsung/rlottie at commit `ea06d2f29ba01b8d06c00a838d107f5e484ae59b`.

Copied `inc/`, `src/` (minus `src/wasm`, build files and the ARM NEON assembly), `COPYING` and `licenses/`.
`config/config.h` replaces the CMake-generated header; `inc/module.modulemap` exposes only the C API to Swift.

To update: re-copy those folders from a newer commit, repeat the deletions above and update the hash here.
