#include "poisson.h"
#include <wasm_simd128.h>

static inline float abs_f(float x) {
    return x < 0.0f ? -x : x;
}

void build_guidance_divergence(PoissonWorkspace *ws, CloneMode mode) {
    /* Initialize solution buffer = target image via SIMD128 copy */
    for (int c = 0; c < 3; ++c) {
        const float *t = ws->target.ch[c];
        float *s = ws->solution.ch[c];
        float *rhs = ws->rhs.ch[c];
        for (int i = 0; i < N_PIX; i += 4) {
            v128_t vt = wasm_v128_load(t + i);
            wasm_v128_store(s + i, vt);
            wasm_v128_store(rhs + i, wasm_f32x4_splat(0.0f));
        }
    }

    const float tint_scale[3] = { 1.18f, 0.96f, 0.82f };

    for (int y = 1; y < IMG_H - 1; ++y) {
        for (int x = 1; x < IMG_W - 1; ++x) {
            int idx = y * IMG_W + x;
            if (ws->mask[idx] == 0) continue;

            int nb[4] = { idx - 1, idx + 1, idx - IMG_W, idx + IMG_W };

            for (int c = 0; c < 3; ++c) {
                const float *f_star = ws->target.ch[c];
                const float *g = ws->source.ch[c];
                float acc_rhs = 0.0f;

                for (int k = 0; k < 4; ++k) {
                    int q = nb[k];
                    float grad_g = g[idx] - g[q];
                    float grad_f = f_star[idx] - f_star[q];

                    float v_pq;
                    if (mode == CLONE_MIXED) {
                        v_pq = (abs_f(grad_f) > abs_f(grad_g)) ? grad_f : grad_g;
                    } else if (mode == CLONE_TINTED) {
                        v_pq = grad_g * tint_scale[c];
                    } else {
                        v_pq = grad_g;
                    }

                    acc_rhs += v_pq;
                    if (ws->mask[q] == 0) {
                        acc_rhs += f_star[q];
                    }
                }
                ws->rhs.ch[c][idx] = acc_rhs;
            }
        }
    }
}
