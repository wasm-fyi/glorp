#ifndef HDR_TRANSFER_H
#define HDR_TRANSFER_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/* SMPTE ST 2084 PQ constants */
#define PQ_M1 0.1593017578125f        /* 2610 / 16384 */
#define PQ_M2 78.84375f               /* 2523 / 32 */
#define PQ_C1 0.8359375f              /* 3424 / 4096 */
#define PQ_C2 18.8515625f             /* 2413 / 128 */
#define PQ_C3 18.6875f                /* 2392 / 128 */
#define PQ_INV_M1 6.277394636015326f  /* 16384 / 2610 */
#define PQ_INV_M2 0.01268331351565597f /* 32 / 2523 */

/* ITU-R BT.2100 HLG constants */
#define HLG_A 0.17883277f
#define HLG_B 0.28466892f
#define HLG_C 0.55991073f
#define HLG_ONE_TWELFTH (1.0f / 12.0f)

v128_t simd_log2_f32x4(v128_t x);
v128_t simd_exp2_f32x4(v128_t x);
v128_t simd_pow_f32x4(v128_t x, v128_t p);

v128_t pq_oetf_nits_f32x4(v128_t nits);
v128_t pq_eotf_nits_f32x4(v128_t signal);
v128_t hlg_oetf_f32x4(v128_t linear_scene);
v128_t hlg_eotf_display_f32x4(v128_t signal);

void hdr_pq_roundtrip_quantize(
    const float *linear_nits,
    int32_t *pq12_out,
    float *reconstructed_nits,
    size_t count_vec4
);

void hdr_hlg_roundtrip_quantize(
    const float *linear_scene,
    int32_t *hlg10_out,
    float *display_nits,
    size_t count_vec4
);

#endif
