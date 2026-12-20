#include <stdint.h>
#include <stdlib.h>
#include "glorp_shim.h"
#include "yuv_bt709.h"

#define FRAME_W 192
#define FRAME_H 128
#define Y_STRIDE 208
#define UV_STRIDE 104
#define RGBA_STRIDE (FRAME_W * 4)

static inline uint64_t fnv1a64_u64(uint64_t h, uint64_t v) {
    for (uint32_t s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211ULL;
    }
    return h;
}

static int abs_i(int x) { return x < 0 ? -x : x; }

static int verify_kat(void) {
    uint8_t y[4], u[1], v[1], rgba[16];
    Yuv420Frame f = { .y = y, .u = u, .v = v, .width = 2, .height = 2, .y_stride = 2, .uv_stride = 1 };

    // 1. Limited-range Black (16, 128, 128) -> (0, 0, 0, 255)
    for (int i = 0; i < 4; i++) y[i] = 16;
    u[0] = 128; v[0] = 128;
    yuv420_to_rgba_bt709(&f, rgba, 8, YUV_RANGE_LIMITED, YUV_CHROMA_NEAREST);
    if (rgba[0] != 0 || rgba[1] != 0 || rgba[2] != 0 || rgba[3] != 255) return 0;

    // 2. Limited-range White (235, 128, 128) -> (255, 255, 255, 255)
    for (int i = 0; i < 4; i++) y[i] = 235;
    yuv420_to_rgba_bt709(&f, rgba, 8, YUV_RANGE_LIMITED, YUV_CHROMA_BILINEAR);
    if (rgba[0] != 255 || rgba[1] != 255 || rgba[2] != 255 || rgba[3] != 255) return 0;

    // 3. Limited-range BT.709 Primary Red (Y=63, Cb=102, Cr=240) -> (~255, ~0, ~0, 255)
    for (int i = 0; i < 4; i++) y[i] = 63;
    u[0] = 102; v[0] = 240;
    yuv420_to_rgba_bt709(&f, rgba, 8, YUV_RANGE_LIMITED, YUV_CHROMA_NEAREST);
    if (abs_i((int)rgba[0] - 255) > 2 || abs_i((int)rgba[1]) > 2 || abs_i((int)rgba[2]) > 2) return 0;

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) return 0xDEAD0001ULL;

    uint8_t *y_buf = (uint8_t *)malloc((size_t)Y_STRIDE * FRAME_H);
    uint8_t *u_buf = (uint8_t *)malloc((size_t)UV_STRIDE * (FRAME_H / 2));
    uint8_t *v_buf = (uint8_t *)malloc((size_t)UV_STRIDE * (FRAME_H / 2));
    uint8_t *rgba_nearest = (uint8_t *)malloc((size_t)RGBA_STRIDE * FRAME_H);
    uint8_t *rgba_bilinear = (uint8_t *)malloc((size_t)RGBA_STRIDE * FRAME_H);

    if (!y_buf || !u_buf || !v_buf || !rgba_nearest || !rgba_bilinear) {
        return 0xDEAD0002ULL;
    }

    Yuv420Frame frame = {
        .y = y_buf,
        .u = u_buf,
        .v = v_buf,
        .width = FRAME_W,
        .height = FRAME_H,
        .y_stride = Y_STRIDE,
        .uv_stride = UV_STRIDE
    };

    uint64_t h = 14695981039346656037ULL;

    for (int f = 0; f < 6; f++) {
        YuvRange range = (f & 1) ? YUV_RANGE_FULL : YUV_RANGE_LIMITED;
        synth_yuv420_bars_and_ramps(
            y_buf, u_buf, v_buf,
            FRAME_W, FRAME_H, Y_STRIDE, UV_STRIDE,
            f, range
        );

        yuv420_to_rgba_bt709(&frame, rgba_nearest, RGBA_STRIDE, range, YUV_CHROMA_NEAREST);
        yuv420_to_rgba_bt709(&frame, rgba_bilinear, RGBA_STRIDE, range, YUV_CHROMA_BILINEAR);

        int total_bytes = FRAME_W * FRAME_H * 4;
        for (int i = 0; i < total_bytes; i += 16) {
            uint64_t packed =
                (uint64_t)rgba_nearest[i] |
                ((uint64_t)rgba_nearest[i + 1] << 8) |
                ((uint64_t)rgba_bilinear[i + 2] << 16) |
                ((uint64_t)rgba_bilinear[i + 4] << 24);
            h = fnv1a64_u64(h, packed);
        }
    }

    free(rgba_bilinear);
    free(rgba_nearest);
    free(v_buf);
    free(u_buf);
    free(y_buf);

    return h;
}
