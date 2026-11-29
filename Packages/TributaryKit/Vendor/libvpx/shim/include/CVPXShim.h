#ifndef CVPXSHIM_H
#define CVPXSHIM_H

#include <stddef.h>
#include <stdint.h>

// A tiny C facade over libvpx's VP9 decoder: its init entry point is a macro Swift can't call,
// and keeping libvpx's headers out of Swift keeps the module boundary simple.

typedef struct TributaryVP9 TributaryVP9;

typedef struct {
    const uint8_t *planes[3];   // Y, U, V
    int strides[3];
    int width;
    int height;
    int chromaShiftX;
    int chromaShiftY;
    int colorRange;             // 0: studio (video) range, 1: full range (vpx_color_range_t)
    int colorSpace;             // vpx_color_space_t: 0 unknown, 1 BT.601, 2 BT.709, ...
} TributaryVP9Frame;

TributaryVP9 *tributary_vp9_create(void);
void tributary_vp9_destroy(TributaryVP9 *decoder);
/// Returns 0 on success.
int tributary_vp9_decode(TributaryVP9 *decoder, const uint8_t *data, size_t size);
/// Fills `frame` with the most recently decoded 8-bit 4:2:0 frame. Returns 1 if there is one.
/// Plane pointers stay valid until the next decode call.
int tributary_vp9_frame(TributaryVP9 *decoder, TributaryVP9Frame *frame);
/// The most recently decoded image's vpx_img_fmt_t, or -1 if there is none (diagnostics).
int tributary_vp9_image_format(TributaryVP9 *decoder);

#endif
