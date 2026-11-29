# rlottie (vendored)

Source: https://github.com/Samsung/rlottie at commit `ea06d2f29ba01b8d06c00a838d107f5e484ae59b`.

Copied `inc/`, `src/` (minus `src/wasm`, build files and the ARM NEON assembly), `COPYING` and `licenses/`.
`config/config.h` replaces the CMake-generated header; `inc/module.modulemap` exposes only the C API to Swift.

## Local patch

rlottie's NEON fast path calls hand-written 32-bit ARM assembly (`pixman-arm-neon-asm.S`) whenever the
compiler defines `__ARM_NEON__`, which Apple's arm64 clang always does. That assembly doesn't build for arm64,
so the three guards in `src/vector/vdrawhelper{,_common,_neon}.cpp` test `RLOTTIE_USE_ARM_NEON_ASM` instead
(never defined), keeping the portable C path, which clang auto-vectorizes. Re-apply after updating.

To update: re-copy those folders from a newer commit, repeat the deletions above and update the hash here.
