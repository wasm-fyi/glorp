#ifndef FSR1_H
#define FSR1_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

typedef struct {
    int32_t width;
    int32_t height;
    /* Interleaved RGBA float32 in [0, 1], 16-byte aligned */
    float *rgba;
} FsrFrame;

void fsr1_synthesize_frame(FsrFrame *frame, int32_t frame_idx);

void fsr1_easu_upscale(const FsrFrame *src, FsrFrame *dst);

void fsr1_rcas_sharpen(const FsrFrame *src, FsrFrame *dst, float sharpness);

void fsr1_quantize_rgba8(const FsrFrame *src, uint8_t *dst_rgba8);

static inline float fsr1_clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline int32_t fsr1_clampi(int32_t x, int32_t lo, int32_t hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

static inline float fsr1_luma(v128_t rgb) {
    /* BT.601-approx perceptual luma used in FSR1: 0.5*G + 0.25*(R + B) */
    float r = wasm_f32x4_extract_lane(rgb, 0);
    float g = wasm_f32x4_extract_lane(rgb, 1);
    float b = wasm_f32x4_extract_lane(rgb, 2);
    return 0.5f * g + 0.25f * (r + b);
}

#endif
