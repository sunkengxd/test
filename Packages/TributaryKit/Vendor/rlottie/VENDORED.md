# rlottie (vendored, Telegram's fork)

Source: https://github.com/TelegramMessenger/rlottie at commit `53c9679069eb6b6513ccc3c892ef4f4a760658da`.

Telegram's fork, not upstream Samsung/rlottie: Telegram's animated emoji, stickers and reaction animations
are made against it, and upstream renders many of them wrong (missing fills and whole layers; measured in
this repo's history: upstream drew about half of the hand-wave emoji and nothing of others mid-animation).

Copied `inc/`, `src/` (minus build files, the 32-bit ARM NEON assembly, and `stb_image.cpp`; image
layers are disabled via `LOTTIE_IMAGE_MODULE_DISABLED` in `src/vector/config.h`), `COPYING`, `licenses/`.
`inc/module.modulemap` exposes only the C API to Swift.

## Local patches (re-apply after updating)

- `src/vector/vdrawhelper_neon.cpp`: guard is `__ARM_NEON__ && !LOTTIE_DISABLE_ARM_NEON` like the rest of
  the fork, so the NEON assembly (which isn't built for arm64) is never referenced. The package defines
  `LOTTIE_DISABLE_ARM_NEON`; the portable C path is auto-vectorized by clang.
- `src/vector/pixman/vregion.cpp`: the region self-check is gated on `VREGION_SELFCHECK` instead of `DEBUG`
  (Xcode defines `DEBUG` in Debug builds; the function it would call is compiled out).
- `src/vector/vrle.cpp`: `#include <limits>` (only pulled in indirectly by some standard libraries).
