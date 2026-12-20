#ifndef KAWASE_H
#define KAWASE_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define KAWASE_MIPS 5

typedef struct {
    int32_t width;
    int32_t height;
    float *rgba; /* 16-byte aligned interleaved RGBA float32 */
} BloomMip;

void kawase_synthesize_hdr_scene(BloomMip *hdr_base, int32_t frame_idx);

void kawase_prefilter_karis(
    const BloomMip *src_hdr,
    BloomMip *dst_mip0,
    float threshold,
    float soft_knee
);

void kawase_downsample_pass(const BloomMip *src, BloomMip *dst, float offset);

void kawase_upsample_pass(
    const BloomMip *src_smaller,
    BloomMip *dst_larger,
    float offset,
    float scatter
);

void kawase_composite_tonemap(
    const BloomMip *hdr_base,
    const BloomMip *bloom_mip0,
    uint8_t *out_rgba8,
    float bloom_intensity,
    float exposure,
    int32_t frame_idx
);

#endif
