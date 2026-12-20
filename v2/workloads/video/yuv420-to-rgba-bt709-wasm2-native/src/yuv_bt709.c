#include "yuv_bt709.h"

typedef struct {
    int y_offset;
    int cy;
    int cr_r;
    int cb_g;
    int cr_g;
    int cb_b;
} Bt709Matrix;

static const Bt709Matrix BT709_LIMITED = {
    .y_offset = 16,
    .cy = 19077,
    .cr_r = 29372,
    .cb_g = -3494,
    .cr_g = -8731,
    .cb_b = 34610
};

static const Bt709Matrix BT709_FULL = {
    .y_offset = 0,
    .cy = 16384,
    .cr_r = 25802,
    .cb_g = -3069,
    .cr_g = -7670,
    .cb_b = 30402
};

static inline uint8_t clamp_u8(int x) {
    if (x < 0) return 0;
    if (x > 255) return 255;
    return (uint8_t)x;
}

static inline void convert_pixel_bt709(
    int y_val,
    int u_val,
    int v_val,
    const Bt709Matrix *m,
    uint8_t *dst_rgba
) {
    int c = y_val - m->y_offset;
    int d = u_val - 128;
    int e = v_val - 128;
    int cy = m->cy * c + 8192;

    int r = (cy + m->cr_r * e) >> 14;
    int g = (cy + m->cb_g * d + m->cr_g * e) >> 14;
    int b = (cy + m->cb_b * d) >> 14;

    dst_rgba[0] = clamp_u8(r);
    dst_rgba[1] = clamp_u8(g);
    dst_rgba[2] = clamp_u8(b);
    dst_rgba[3] = 255;
}

static void convert_nearest_2x2(
    const Yuv420Frame *frame,
    uint8_t *rgba_out,
    int rgba_stride,
    const Bt709Matrix *m
) {
    int w = frame->width;
    int h = frame->height;
    for (int y = 0; y < h; y += 2) {
        const uint8_t *y_row0 = frame->y + y * frame->y_stride;
        const uint8_t *y_row1 = (y + 1 < h) ? (y_row0 + frame->y_stride) : y_row0;
        const uint8_t *u_row = frame->u + (y >> 1) * frame->uv_stride;
        const uint8_t *v_row = frame->v + (y >> 1) * frame->uv_stride;
        uint8_t *dst0 = rgba_out + y * rgba_stride;
        uint8_t *dst1 = (y + 1 < h) ? (dst0 + rgba_stride) : dst0;

        for (int x = 0; x < w; x += 2) {
            int cx = x >> 1;
            int u = (int)u_row[cx];
            int v = (int)v_row[cx];
            int d = u - 128;
            int e = v - 128;
            int r_off = m->cr_r * e + 8192;
            int g_off = m->cb_g * d + m->cr_g * e + 8192;
            int b_off = m->cb_b * d + 8192;

            for (int dy = 0; dy < 2; dy++) {
                if (y + dy >= h) break;
                const uint8_t *yr = (dy == 0) ? y_row0 : y_row1;
                uint8_t *dr = (dy == 0) ? dst0 : dst1;
                for (int dx = 0; dx < 2; dx++) {
                    if (x + dx >= w) break;
                    int c = (int)yr[x + dx] - m->y_offset;
                    int cy = m->cy * c;
                    uint8_t *p = dr + (x + dx) * 4;
                    p[0] = clamp_u8((cy + r_off) >> 14);
                    p[1] = clamp_u8((cy + g_off) >> 14);
                    p[2] = clamp_u8((cy + b_off) >> 14);
                    p[3] = 255;
                }
            }
        }
    }
}

static void convert_bilinear_chroma(
    const Yuv420Frame *frame,
    uint8_t *rgba_out,
    int rgba_stride,
    const Bt709Matrix *m
) {
    int w = frame->width;
    int h = frame->height;
    int uv_w = (w + 1) >> 1;
    int uv_h = (h + 1) >> 1;

    for (int y = 0; y < h; y++) {
        const uint8_t *y_row = frame->y + y * frame->y_stride;
        uint8_t *dst_row = rgba_out + y * rgba_stride;

        int cy_base = (y - 1) >> 1;
        int cy0 = cy_base < 0 ? 0 : cy_base;
        int cy1 = (cy_base + 1 >= uv_h) ? (uv_h - 1) : (cy_base + 1);
        int wy0 = (y & 1) ? 3 : 1;
        int wy1 = 4 - wy0;

        const uint8_t *u_r0 = frame->u + cy0 * frame->uv_stride;
        const uint8_t *u_r1 = frame->u + cy1 * frame->uv_stride;
        const uint8_t *v_r0 = frame->v + cy0 * frame->uv_stride;
        const uint8_t *v_r1 = frame->v + cy1 * frame->uv_stride;

        for (int x = 0; x < w; x++) {
            int cx0 = x >> 1;
            int cx1 = (cx0 + 1 < uv_w) ? (cx0 + 1) : cx0;
            int wx0 = (x & 1) ? 1 : 3;
            int wx1 = 4 - wx0;

            int u00 = (int)u_r0[cx0];
            int u10 = (int)u_r0[cx1];
            int u01 = (int)u_r1[cx0];
            int u11 = (int)u_r1[cx1];
            int u_interp = ((u00 * wx0 + u10 * wx1) * wy0 +
                            (u01 * wx0 + u11 * wx1) * wy1 + 8) >> 4;

            int v00 = (int)v_r0[cx0];
            int v10 = (int)v_r0[cx1];
            int v01 = (int)v_r1[cx0];
            int v11 = (int)v_r1[cx1];
            int v_interp = ((v00 * wx0 + v10 * wx1) * wy0 +
                            (v01 * wx0 + v11 * wx1) * wy1 + 8) >> 4;

            convert_pixel_bt709((int)y_row[x], u_interp, v_interp, m, dst_row + x * 4);
        }
    }
}

void yuv420_to_rgba_bt709(
    const Yuv420Frame *frame,
    uint8_t *rgba_out,
    int rgba_stride,
    YuvRange range,
    YuvChromaFilter filter
) {
    const Bt709Matrix *m = (range == YUV_RANGE_FULL) ? &BT709_FULL : &BT709_LIMITED;
    if (filter == YUV_CHROMA_BILINEAR) {
        convert_bilinear_chroma(frame, rgba_out, rgba_stride, m);
    } else {
        convert_nearest_2x2(frame, rgba_out, rgba_stride, m);
    }
}

static void rgb_to_yuv_bt709(int r, int g, int b, YuvRange range, int *y_out, int *u_out, int *v_out) {
    // Exact ITU-R BT.709: Kr=0.2126, Kg=0.7152, Kb=0.0722 (Q14)
    int y_full = (3483 * r + 11718 * g + 1183 * b + 8192) >> 14;
    int cb_full = ((-1877 * r - 6315 * g + 8192 * b + 8192) >> 14) + 128;
    int cr_full = ((8192 * r - 7441 * g - 751 * b + 8192) >> 14) + 128;

    if (range == YUV_RANGE_LIMITED) {
        *y_out = 16 + ((y_full * 219 + 127) / 255);
        *u_out = 16 + (((cb_full - 16) * 224 + 127) / 255);
        if (cb_full < 128) {
            *u_out = 128 + (((cb_full - 128) * 224 - 127) / 255);
        } else {
            *u_out = 128 + (((cb_full - 128) * 224 + 127) / 255);
        }
        if (cr_full < 128) {
            *v_out = 128 + (((cr_full - 128) * 224 - 127) / 255);
        } else {
            *v_out = 128 + (((cr_full - 128) * 224 + 127) / 255);
        }
    } else {
        *y_out = y_full;
        *u_out = cb_full;
        *v_out = cr_full;
    }
}

void synth_yuv420_bars_and_ramps(
    uint8_t *y_buf,
    uint8_t *u_buf,
    uint8_t *v_buf,
    int width,
    int height,
    int y_stride,
    int uv_stride,
    int frame_idx,
    YuvRange range
) {
    static const uint8_t BARS[8][3] = {
        {235, 235, 235}, {235, 235, 16}, {16, 235, 235}, {16, 235, 16},
        {235, 16, 235},  {235, 16, 16},  {16, 16, 235},  {16, 16, 16}
    };

    int uv_w = (width + 1) >> 1;
    int uv_h = (height + 1) >> 1;

    // 4x2 subsampled chroma averaging over each 2x2 pixel block
    for (int cy = 0; cy < uv_h; cy++) {
        for (int cx = 0; cx < uv_w; cx++) {
            int u_acc = 0;
            int v_acc = 0;
            for (int dy = 0; dy < 2; dy++) {
                int y = cy * 2 + dy;
                for (int dx = 0; dx < 2; dx++) {
                    int x = cx * 2 + dx;
                    int r, g, b;
                    if (y < (height * 2) / 3) {
                        int bar = ((x + frame_idx * 8) * 8 / width) & 7;
                        r = BARS[bar][0];
                        g = BARS[bar][1];
                        b = BARS[bar][2];
                    } else {
                        r = ((x * 255) / (width - 1));
                        g = (((x + y + frame_idx * 13) & 127) * 2);
                        b = ((y * 255) / (height - 1));
                    }
                    int yy, uu, vv;
                    rgb_to_yuv_bt709(r, g, b, range, &yy, &uu, &vv);
                    y_buf[y * y_stride + x] = clamp_u8(yy);
                    u_acc += uu;
                    v_acc += vv;
                }
            }
            u_buf[cy * uv_stride + cx] = clamp_u8((u_acc + 2) >> 2);
            v_buf[cy * uv_stride + cx] = clamp_u8((v_acc + 2) >> 2);
        }
    }
}
