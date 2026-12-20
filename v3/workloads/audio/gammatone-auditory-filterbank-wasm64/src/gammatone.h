#ifndef GAMMATONE_H
#define GAMMATONE_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define GT_CHANNELS 32
#define GT_GROUPS   (GT_CHANNELS / 4)
#define GT_STAGES   4
#define GT_SR       22050.0f

typedef struct {
    v128_t p_re[GT_GROUPS];
    v128_t p_im[GT_GROUPS];
    v128_t gain[GT_GROUPS];
    v128_t ihc_coef[GT_GROUPS];
    /* 4th-order complex filter states (real & imag) per 4-channel SIMD group */
    v128_t s_re[GT_GROUPS][GT_STAGES];
    v128_t s_im[GT_GROUPS][GT_STAGES];
    v128_t ihc_env[GT_GROUPS];
    float center_freqs[GT_CHANNELS];
    float erb_widths[GT_CHANNELS];
} GammatoneBank;

void gammatone_init(GammatoneBank *bank, float f_low, float f_high, float fs);
void gammatone_process_block(
    GammatoneBank *bank,
    const int16_t *pcm_in,
    size_t num_samples,
    int16_t *cochleagram_out,
    float *bm_peak_out
);

#endif
