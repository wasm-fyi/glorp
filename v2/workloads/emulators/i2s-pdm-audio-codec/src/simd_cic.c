#include <stdint.h>
#include <wasm_simd128.h>

/*
 * 4-channel parallel 3-stage CIC decimator (R = 64, N = 3, M = 1).
 * Input: `pdm_words` contains 8 uint32 words per 4-channel PCM frame:
 *   - First 4 uint32s: PDM bits [0..31] for channels 0..3
 *   - Next  4 uint32s: PDM bits [32..63] for channels 0..3
 * Each bit 1 -> +1, bit 0 -> -1.
 * Output: 4 x int32_t 24-bit signed PCM samples per frame (range [-8388608, 8388607]).
 * `integrators` holds 3 x v128_t (12 int32_t); `comb_delay` holds 3 x v128_t (12 int32_t).
 */
void cic_decimate4_simd(
    const uint32_t *pdm_words,
    int32_t *pcm_out,
    int num_frames,
    int32_t *integrators,
    int32_t *comb_delay
) {
    v128_t i1 = wasm_v128_load(integrators + 0);
    v128_t i2 = wasm_v128_load(integrators + 4);
    v128_t i3 = wasm_v128_load(integrators + 8);

    v128_t d1 = wasm_v128_load(comb_delay + 0);
    v128_t d2 = wasm_v128_load(comb_delay + 4);
    v128_t d3 = wasm_v128_load(comb_delay + 8);

    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_min24 = wasm_i32x4_splat(-8388608);
    const v128_t v_max24 = wasm_i32x4_splat(8388607);

    for (int f = 0; f < num_frames; f++) {
        const uint32_t *frame_ptr = pdm_words + f * 8;
        for (int half = 0; half < 2; half++) {
            v128_t w = wasm_v128_load(frame_ptr + half * 4);
            for (int bit = 0; bit < 32; bit++) {
                v128_t b = wasm_v128_and(w, v_one);
                /* Map bit {0,1} -> {-1, +1} */
                v128_t sample = wasm_i32x4_sub(wasm_i32x4_shl(b, 1), v_one);
                i1 = wasm_i32x4_add(i1, sample);
                i2 = wasm_i32x4_add(i2, i1);
                i3 = wasm_i32x4_add(i3, i2);
                w = wasm_u32x4_shr(w, 1);
            }
        }

        /* 3-stage comb section at decimated 48 kHz rate */
        v128_t c1 = wasm_i32x4_sub(i3, d1);
        d1 = i3;
        v128_t c2 = wasm_i32x4_sub(c1, d2);
        d2 = c1;
        v128_t c3 = wasm_i32x4_sub(c2, d3);
        d3 = c2;

        /*
         * CIC gain is R^N = 64^3 = 2^18.
         * Scale to 24-bit signed PCM by shifting left 5 bits (safe headroom for +/-2^23).
         */
        v128_t scaled = wasm_i32x4_shl(c3, 5);
        scaled = wasm_i32x4_max(scaled, v_min24);
        scaled = wasm_i32x4_min(scaled, v_max24);
        wasm_v128_store(pcm_out + f * 4, scaled);
    }

    wasm_v128_store(integrators + 0, i1);
    wasm_v128_store(integrators + 4, i2);
    wasm_v128_store(integrators + 8, i3);

    wasm_v128_store(comb_delay + 0, d1);
    wasm_v128_store(comb_delay + 4, d2);
    wasm_v128_store(comb_delay + 8, d3);
}

/*
 * Applies Q15 digital gain, 24-bit saturation, and serializes 4-channel PCM
 * into Philips I2S 32-bit TDM slots (MSB aligned to bits [30:7] for 1-BCLK WS delay).
 */
void i2s_pack_tdm_simd(
    const int32_t *pcm4,
    uint32_t *i2s_slots,
    int num_frames,
    int32_t gain_q15
) {
    const v128_t v_gain = wasm_i32x4_splat(gain_q15);
    const v128_t v_min24 = wasm_i32x4_splat(-8388608);
    const v128_t v_max24 = wasm_i32x4_splat(8388607);
    const v128_t v_mask24 = wasm_i32x4_splat(0x00FFFFFF);

    for (int f = 0; f < num_frames; f++) {
        v128_t x = wasm_v128_load(pcm4 + f * 4);
        /* Note: x is 24-bit signed (<= 2^23); gain_q15 <= 256 fits in 32-bit mul without overflow */
        v128_t y = wasm_i32x4_shr(wasm_i32x4_mul(x, v_gain), 8);
        y = wasm_i32x4_max(y, v_min24);
        y = wasm_i32x4_min(y, v_max24);
        /* Philips I2S 32-bit slot: 1-bit leading pad (0), 24-bit sample in [30:7], 7 zero pad bits */
        v128_t slot = wasm_i32x4_shl(wasm_v128_and(y, v_mask24), 7);
        wasm_v128_store(i2s_slots + f * 4, slot);
    }
}
