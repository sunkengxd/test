#include "CVPXShim.h"

#include <stdlib.h>
#include <vpx/vp8dx.h>
#include <vpx/vpx_decoder.h>

struct TributaryVP9 {
    vpx_codec_ctx_t context;
    vpx_image_t *image;
};

TributaryVP9 *tributary_vp9_create(void) {
    TributaryVP9 *decoder = calloc(1, sizeof(TributaryVP9));
    if (!decoder) return NULL;
    vpx_codec_dec_cfg_t config = { .threads = 1, .w = 0, .h = 0 };
    if (vpx_codec_dec_init(&decoder->context, vpx_codec_vp9_dx(), &config, 0) != VPX_CODEC_OK) {
        free(decoder);
        return NULL;
    }
    return decoder;
}

void tributary_vp9_destroy(TributaryVP9 *decoder) {
    if (!decoder) return;
    vpx_codec_destroy(&decoder->context);
    free(decoder);
}

int tributary_vp9_decode(TributaryVP9 *decoder, const uint8_t *data, size_t size) {
    decoder->image = NULL;
    if (vpx_codec_decode(&decoder->context, data, (unsigned int)size, NULL, 0) != VPX_CODEC_OK) return -1;
    vpx_codec_iter_t iterator = NULL;
    vpx_image_t *image;
    while ((image = vpx_codec_get_frame(&decoder->context, &iterator)) != NULL) {
        decoder->image = image;
    }
    return 0;
}

int tributary_vp9_frame(TributaryVP9 *decoder, TributaryVP9Frame *frame) {
    vpx_image_t *image = decoder->image;
    if (!image || image->fmt != VPX_IMG_FMT_I420) return 0;
    for (int plane = 0; plane < 3; plane++) {
        frame->planes[plane] = image->planes[plane];
        frame->strides[plane] = image->stride[plane];
    }
    frame->width = (int)image->d_w;
    frame->height = (int)image->d_h;
    frame->chromaShiftX = (int)image->x_chroma_shift;
    frame->chromaShiftY = (int)image->y_chroma_shift;
    frame->colorRange = (int)image->range;
    frame->colorSpace = (int)image->cs;
    return 1;
}

int tributary_vp9_image_format(TributaryVP9 *decoder) {
    if (!decoder || !decoder->image) return -1;
    return (int)decoder->image->fmt;
}
