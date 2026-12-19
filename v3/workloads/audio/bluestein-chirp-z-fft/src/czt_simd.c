#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Wasm 3.0 relaxed-simd 4-wide complex pointwise multiply:
 *   c_re = a_re * b_re - a_im * b_im
 *   c_im = a_re * b_im + a_im * b_re
 */
void czt_cmul_batch_relaxed(float *a_re, float *a_im, const float *b_re, const float *b_im, int m) {
    for (int i = 0; i + 4 <= m; i += 4) {
        v128_t ar = wasm_v128_load(&a_re[i]);
        v128_t ai = wasm_v128_load(&a_im[i]);
        v128_t br = wasm_v128_load(&b_re[i]);
        v128_t bi = wasm_v128_load(&b_im[i]);

        v128_t cr = wasm_f32x4_relaxed_nmadd(ai, bi, wasm_f32x4_mul(ar, br));
        v128_t ci = wasm_f32x4_relaxed_madd(ai, br, wasm_f32x4_mul(ar, bi));

        wasm_v128_store(&a_re[i], cr);
        wasm_v128_store(&a_im[i], ci);
    }
}

/*
 * Tail-recursive radix-2 FFT stage loop using Wasm 3.0 return_call (tail-call).
 */
static void fft_stage_step(
    float *re, float *im, const float *tw_cos, const float *tw_sin,
    int n, int half_step, int tw_stride)
{
    if (half_step >= n) {
        return;
    }
    int step = half_step << 1;
    for (int group = 0; group < n; group += step) {
        int tw_idx = 0;
        for (int k = 0; k < half_step; k++) {
            int i0 = group + k;
            int i1 = i0 + half_step;
            float wr = tw_cos[tw_idx];
            float wi = tw_sin[tw_idx];
            float xr = re[i1];
            float xi = im[i1];
            float tr = xr * wr - xi * wi;
            float ti = xr * wi + xi * wr;
            re[i1] = re[i0] - tr;
            im[i1] = im[i0] - ti;
            re[i0] += tr;
            im[i0] += ti;
            tw_idx += tw_stride;
        }
    }
    __attribute__((musttail))
    return fft_stage_step(re, im, tw_cos, tw_sin, n, step, tw_stride >> 1);
}

void czt_fft_stages_tail(
    float *re, float *im, const float *tw_cos, const float *tw_sin, int n)
{
    fft_stage_step(re, im, tw_cos, tw_sin, n, 1, n >> 1);
}
