#include "meanshift.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float sq_dist_8d_relaxed(const float *a, const float *b) {
    v128_t a0 = wasm_v128_load(&a[0]);
    v128_t b0 = wasm_v128_load(&b[0]);
    v128_t d0 = wasm_f32x4_sub(a0, b0);

    v128_t a1 = wasm_v128_load(&a[4]);
    v128_t b1 = wasm_v128_load(&b[4]);
    v128_t d1 = wasm_f32x4_sub(a1, b1);

    v128_t acc = wasm_f32x4_mul(d0, d0);
    acc = wasm_f32x4_relaxed_madd(d1, d1, acc);

    float s0 = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1);
    float s1 = wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
    return s0 + s1;
}

static inline uint32_t find_cell_slot(const SpatialGridHash *grid, int32_t c0, int32_t c1, int32_t c2, int32_t c3) {
    uint32_t h = 2166136261u;
    h = (h ^ (uint32_t)c0) * 16777619u;
    h = (h ^ (uint32_t)c1) * 16777619u;
    h = (h ^ (uint32_t)c2) * 16777619u;
    h = (h ^ (uint32_t)c3) * 16777619u;
    h ^= h >> 16;
    uint32_t slot = h & (MS_HASH_CAP - 1u);

    while (grid->bucket_head[slot] != -1) {
        if (grid->cell_key[slot][0] == c0 &&
            grid->cell_key[slot][1] == c1 &&
            grid->cell_key[slot][2] == c2 &&
            grid->cell_key[slot][3] == c3) {
            return slot;
        }
        slot = (slot + 1u) & (MS_HASH_CAP - 1u);
    }
    return slot;
}

typedef struct {
    const PointSet *pts;
    const SpatialGridHash *grid;
    float inv_two_h2;
    float cutoff_sq;
    float inv_cell;
    float eps_sq;
    int32_t max_iters;
} ShiftCtx;

static void shift_point_tail(
    const ShiftCtx *ctx,
    float cur[MS_DIM],
    int32_t iter,
    float *out_density,
    int32_t *out_steps
) {
    if (iter >= ctx->max_iters) {
        *out_steps = iter;
        return;
    }

    int32_t b0 = (int32_t)floorf(cur[0] * ctx->inv_cell);
    int32_t b1 = (int32_t)floorf(cur[1] * ctx->inv_cell);
    int32_t b2 = (int32_t)floorf(cur[2] * ctx->inv_cell);
    int32_t b3 = (int32_t)floorf(cur[3] * ctx->inv_cell);

    v128_t num0 = wasm_f32x4_splat(0.0f);
    v128_t num1 = wasm_f32x4_splat(0.0f);
    float w_sum = 0.0f;

    // Probe 3^4 = 81 neighboring spatial hash cells in first 4 coordinates
    for (int32_t d0 = -1; d0 <= 1; d0++) {
        for (int32_t d1 = -1; d1 <= 1; d1++) {
            for (int32_t d2 = -1; d2 <= 1; d2++) {
                for (int32_t d3 = -1; d3 <= 1; d3++) {
                    uint32_t slot = find_cell_slot(ctx->grid, b0 + d0, b1 + d1, b2 + d2, b3 + d3);
                    int32_t p = ctx->grid->bucket_head[slot];
                    while (p != -1) {
                        const float *pt = &ctx->pts->points[p * MS_DIM];
                        float d2_sq = sq_dist_8d_relaxed(cur, pt);
                        if (d2_sq <= ctx->cutoff_sq) {
                            float w = expf(-d2_sq * ctx->inv_two_h2);
                            v128_t vw = wasm_f32x4_splat(w);
                            v128_t p0 = wasm_v128_load(&pt[0]);
                            v128_t p1 = wasm_v128_load(&pt[4]);
                            num0 = wasm_f32x4_relaxed_madd(p0, vw, num0);
                            num1 = wasm_f32x4_relaxed_madd(p1, vw, num1);
                            w_sum += w;
                        }
                        p = ctx->grid->next_point[p];
                    }
                }
            }
        }
    }

    if (w_sum <= 1e-12f) {
        *out_density = 1e-6f;
        *out_steps = iter;
        return;
    }

    v128_t vinv = wasm_f32x4_splat(1.0f / w_sum);
    float next[MS_DIM];
    wasm_v128_store(&next[0], wasm_f32x4_mul(num0, vinv));
    wasm_v128_store(&next[4], wasm_f32x4_mul(num1, vinv));

    float move_sq = sq_dist_8d_relaxed(cur, next);
    for (int32_t d = 0; d < MS_DIM; d++) {
        cur[d] = next[d];
    }
    *out_density = w_sum / (float)ctx->pts->n;

    if (move_sq <= ctx->eps_sq) {
        *out_steps = iter + 1;
        return;
    }

    __attribute__((musttail))
    return shift_point_tail(ctx, cur, iter + 1, out_density, out_steps);
}

void meanshift_cluster(
    const PointSet *pts,
    const SpatialGridHash *grid,
    float bandwidth,
    float merge_radius,
    int32_t max_iters,
    MeanShiftResult *out
) {
    const int32_t n = pts->n;
    float *shifted = (float *)glorp_malloc((size_t)n * MS_DIM * sizeof(float));
    float *densities = (float *)glorp_malloc((size_t)n * sizeof(float));
    int32_t *order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    ShiftCtx ctx;
    ctx.pts = pts;
    ctx.grid = grid;
    ctx.inv_two_h2 = 0.5f / (bandwidth * bandwidth);
    ctx.cutoff_sq = (bandwidth * 3.0f) * (bandwidth * 3.0f);
    ctx.inv_cell = 1.0f / grid->cell_size;
    ctx.eps_sq = 1e-6f * bandwidth * bandwidth;
    ctx.max_iters = max_iters;

    int32_t total_steps = 0;
    float log_dens_sum = 0.0f;

    for (int32_t i = 0; i < n; i++) {
        float cur[MS_DIM];
        for (int32_t d = 0; d < MS_DIM; d++) {
            cur[d] = pts->points[i * MS_DIM + d];
        }
        float dens = 1e-6f;
        int32_t steps = 0;
        shift_point_tail(&ctx, cur, 0, &dens, &steps);
        for (int32_t d = 0; d < MS_DIM; d++) {
            shifted[i * MS_DIM + d] = cur[d];
        }
        densities[i] = dens;
        order[i] = i;
        total_steps += steps;
        log_dens_sum += logf(dens > 1e-8f ? dens : 1e-8f);
    }

    // Sort candidate converged points by local KDE density descending
    for (int32_t i = 1; i < n; i++) {
        int32_t key = order[i];
        float key_d = densities[key];
        int32_t j = i - 1;
        while (j >= 0 && densities[order[j]] < key_d) {
            order[j + 1] = order[j];
            j--;
        }
        order[j + 1] = key;
    }

    // Greedy density-descending mode merger
    const float merge_sq = merge_radius * merge_radius;
    int32_t num_modes = 0;
    for (int32_t k = 0; k < n; k++) {
        int32_t idx = order[k];
        const float *cand = &shifted[idx * MS_DIM];
        int32_t merged_into = -1;
        float best_d2 = merge_sq;

        for (int32_t m = 0; m < num_modes; m++) {
            float d2 = sq_dist_8d_relaxed(cand, &out->modes[m * MS_DIM]);
            if (d2 <= best_d2) {
                best_d2 = d2;
                merged_into = m;
            }
        }

        if (merged_into >= 0) {
            out->mode_support[merged_into] += 1;
        } else {
            for (int32_t d = 0; d < MS_DIM; d++) {
                out->modes[num_modes * MS_DIM + d] = cand[d];
            }
            out->mode_densities[num_modes] = densities[idx];
            out->mode_support[num_modes] = 1;
            num_modes++;
        }
    }

    // Assign every original sample to nearest merged mode
    for (int32_t i = 0; i < n; i++) {
        const float *pt = &shifted[i * MS_DIM];
        int32_t best_m = 0;
        float best_d2 = 1e30f;
        for (int32_t m = 0; m < num_modes; m++) {
            float d2 = sq_dist_8d_relaxed(pt, &out->modes[m * MS_DIM]);
            if (d2 < best_d2) {
                best_d2 = d2;
                best_m = m;
            }
        }
        out->labels[i] = best_m;
    }

    out->num_modes = num_modes;
    out->avg_log_density = log_dens_sum / (float)n;
    out->mean_shift_steps = (float)total_steps / (float)n;
}
