// Hand-written replacement for rlottie's CMake-generated config.h.
#ifndef RLOTTIE_CONFIG_H
#define RLOTTIE_CONFIG_H

// Images embedded in Lottie files are decoded by the bundled stb_image (no plugin module).
#define LOTTIE_IMAGE_MODULE_PLUGIN ""

#define LOTTIE_THREAD_SUPPORT
#define LOTTIE_CACHE_SUPPORT

#endif
