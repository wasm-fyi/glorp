#include "tsp_art.h"

void voronoi_relax(const DensityField *df, StippleSet *ss, uint32_t iters) {
    const uint32_t n = ss->count;
    float *sum_wx = (float *)glorp_malloc((size_t)n * sizeof(float));
    float *sum_wy = (float *)glorp_malloc((size_t)n * sizeof(float));
    float *sum_w  = (float *)glorp_malloc((size_t)n * sizeof(float));
    uint32_t *sum_cnt = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));

    const v128_t step_idx = wasm_u32x4_const(4u, 4u, 4u, 4u);
    const v128_t init_idx = wasm_u32x4_const(0u, 1u, 2u, 3u);
    const v128_t inf_d2   = wasm_f32x4_splat(1e30f);

    for (uint32_t iter = 0u; iter < iters; iter++) {
        for (uint32_t i = 0u; i < n; i++) {
            sum_wx[i]  = 0.0f;
            sum_wy[i]  = 0.0f;
            sum_w[i]   = 0.0f;
            sum_cnt[i] = 0u;
        }

        const float *px   = ss->px;
        const float *py   = ss->py;
        const float *bias = ss->bias;

        for (uint32_t y = 0u; y < TSP_IMG_H; y++) {
            const float fy = (float)y + 0.5f;
            const v128_t vfy = wasm_f32x4_splat(fy);
            const uint32_t row_off = y * TSP_IMG_W;

            for (uint32_t x = 0u; x < TSP_IMG_W; x++) {
                const float fx = (float)x + 0.5f;
                const v128_t vfx = wasm_f32x4_splat(fx);
                const float rho = df->density[row_off + x];

                v128_t best_d2  = inf_d2;
                v128_t best_idx = init_idx;
                v128_t vidx     = init_idx;

                uint32_t i = 0u;
                for (; i + 3u < n; i += 4u) {
                    v128_t vpx   = wasm_v128_load(&px[i]);
                    v128_t vpy   = wasm_v128_load(&py[i]);
                    v128_t vbias = wasm_v128_load(&bias[i]);

                    v128_t dx = wasm_f32x4_sub(vfx, vpx);
                    v128_t dy = wasm_f32x4_sub(vfy, vpy);
                    /* d2 = dx*dx + dy*dy - bias */
                    v128_t d2 = wasm_f32x4_relaxed_madd(dx, dx, wasm_f32x4_mul(dy, dy));
                    d2 = wasm_f32x4_sub(d2, vbias);

                    v128_t lt = wasm_f32x4_lt(d2, best_d2);
                    best_d2   = wasm_f32x4_relaxed_min(d2, best_d2);
                    best_idx  = wasm_i8x16_relaxed_laneselect(vidx, best_idx, lt);

                    vidx = wasm_i32x4_add(vidx, step_idx);
                }

                float d_arr[4];
                uint32_t i_arr[4];
                wasm_v128_store(d_arr, best_d2);
                wasm_v128_store(i_arr, best_idx);

                float bd = d_arr[0];
                uint32_t bi = i_arr[0];
                for (uint32_t lane = 1u; lane < 4u; lane++) {
                    if (d_arr[lane] < bd || (d_arr[lane] == bd && i_arr[lane] < bi)) {
                        bd = d_arr[lane];
                        bi = i_arr[lane];
                    }
                }

                /* Tail scalar if n is not divisible by 4 */
                for (; i < n; i++) {
                    float dx = fx - px[i];
                    float dy = fy - py[i];
                    float d2 = dx * dx + dy * dy - bias[i];
                    if (d2 < bd) {
                        bd = d2;
                        bi = i;
                    }
                }

                sum_wx[bi] += fx * rho;
                sum_wy[bi] += fy * rho;
                sum_w[bi]  += rho;
                sum_cnt[bi]++;
            }
        }

        /* Find heaviest cell for empty-cell splitting fallback and compute mean weight */
        float total_w = 0.0f;
        uint32_t heaviest = 0u;
        for (uint32_t i = 0u; i < n; i++) {
            total_w += sum_w[i];
            if (sum_w[i] > sum_w[heaviest]) {
                heaviest = i;
            }
        }
        const float avg_w = total_w / (float)n;
        const float inv_avg = (avg_w > 1e-6f) ? (1.0f / avg_w) : 1.0f;

        /* Update stipple centroids and Secord capacity bias */
        for (uint32_t i = 0u; i < n; i++) {
            if (sum_w[i] > 1e-6f && sum_cnt[i] > 0u) {
                float cx = sum_wx[i] / sum_w[i];
                float cy = sum_wy[i] / sum_w[i];
                /* Clamp within canvas bounds */
                if (cx < 0.25f) cx = 0.25f;
                if (cx > (float)TSP_IMG_W - 0.25f) cx = (float)TSP_IMG_W - 0.25f;
                if (cy < 0.25f) cy = 0.25f;
                if (cy > (float)TSP_IMG_H - 0.25f) cy = (float)TSP_IMG_H - 0.25f;

                ss->px[i] = cx;
                ss->py[i] = cy;
                ss->weight[i] = sum_w[i];

                /* Gentle power-diagram capacity equalization */
                float rel_err = (avg_w - sum_w[i]) * inv_avg;
                float nb = ss->bias[i] + 0.12f * rel_err;
                if (nb < -3.5f) nb = -3.5f;
                if (nb >  3.5f) nb =  3.5f;
                ss->bias[i] = nb;
            } else {
                /* Relocate empty cell near heaviest cell with deterministic offset */
                float angle = (float)((i * 2654435761u) & 255u) * (6.2831853f / 256.0f);
                float nx = ss->px[heaviest] + 0.35f * ((angle < 3.1415926f) ? 1.0f : -1.0f);
                float ny = ss->py[heaviest] + 0.35f * (((i & 1u) == 0u) ? 1.0f : -1.0f);
                if (nx < 0.25f) nx = 0.25f;
                if (nx > (float)TSP_IMG_W - 0.25f) nx = (float)TSP_IMG_W - 0.25f;
                if (ny < 0.25f) ny = 0.25f;
                if (ny > (float)TSP_IMG_H - 0.25f) ny = (float)TSP_IMG_H - 0.25f;
                ss->px[i] = nx;
                ss->py[i] = ny;
                ss->bias[i] += 0.5f;
                if (ss->bias[i] > 3.5f) ss->bias[i] = 3.5f;
                ss->weight[i] = 0.0f;
            }
        }
    }

    glorp_free(sum_cnt);
    glorp_free(sum_w);
    glorp_free(sum_wy);
    glorp_free(sum_wx);
}
