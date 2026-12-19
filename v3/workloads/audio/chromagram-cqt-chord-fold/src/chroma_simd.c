#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Wasm 3.0 relaxed-simd 4-wide CQT-to-chromagram harmonic template matrix fold:
 *   chroma[c] += sum_{b=0..n_cqt-1} fold_mat[c * n_cqt + b] * cqt_bins[b]
 */
void chroma_fold_12_relaxed(const float *cqt_bins, const float *fold_mat, float *chroma_out, int n_cqt) {
    for (int c = 0; c < 12; c++) {
        const float *row = fold_mat + (size_t)c * (size_t)n_cqt;
        v128_t acc = wasm_f32x4_splat(0.0f);
        int b = 0;
        for (; b + 4 <= n_cqt; b += 4) {
            v128_t vc = wasm_v128_load(&cqt_bins[b]);
            v128_t vw = wasm_v128_load(&row[b]);
            acc = wasm_f32x4_relaxed_madd(vc, vw, acc);
        }
        float tmp[4];
        wasm_v128_store(tmp, acc);
        float sum = tmp[0] + tmp[1] + tmp[2] + tmp[3];
        for (; b < n_cqt; b++) {
            sum += cqt_bins[b] * row[b];
        }
        chroma_out[c] = sum;
    }
}

/*
 * Wasm 3.0 relaxed-simd 12-bin chromagram cosine similarity against normalized chord template.
 */
float chroma_dot12_relaxed(const float *chroma12, const float *tmpl12) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < 12; i += 4) {
        v128_t vc = wasm_v128_load(&chroma12[i]);
        v128_t vt = wasm_v128_load(&tmpl12[i]);
        acc = wasm_f32x4_relaxed_madd(vc, vt, acc);
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return tmp[0] + tmp[1] + tmp[2] + tmp[3];
}
