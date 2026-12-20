#include "poisson.h"
#include <wasm_simd128.h>

static void red_black_sor_fine(
    float *sol,
    const float *rhs,
    const uint8_t *mask,
    float omega,
    int iters
) {
    const float inv4 = 0.25f;
    for (int it = 0; it < iters; ++it) {
        for (int color = 0; color < 2; ++color) {
            for (int y = 1; y < IMG_H - 1; ++y) {
                int x_start = 1 + ((y ^ color) & 1);
                int row = y * IMG_W;
                for (int x = x_start; x < IMG_W - 1; x += 2) {
                    int idx = row + x;
                    if (mask[idx] == 0) continue;

                    float sum_nb = 0.0f;
                    if (mask[idx - 1])     sum_nb += sol[idx - 1];
                    if (mask[idx + 1])     sum_nb += sol[idx + 1];
                    if (mask[idx - IMG_W]) sum_nb += sol[idx - IMG_W];
                    if (mask[idx + IMG_W]) sum_nb += sol[idx + IMG_W];

                    float gs = (rhs[idx] + sum_nb) * inv4;
                    sol[idx] = sol[idx] + omega * (gs - sol[idx]);
                }
            }
        }
    }
}

static void red_black_sor_coarse(
    float *sol,
    const float *rhs,
    const uint8_t *mask,
    float omega,
    int iters
) {
    const float inv4 = 0.25f;
    for (int it = 0; it < iters; ++it) {
        for (int color = 0; color < 2; ++color) {
            for (int y = 1; y < COARSE_H - 1; ++y) {
                int x_start = 1 + ((y ^ color) & 1);
                int row = y * COARSE_W;
                for (int x = x_start; x < COARSE_W - 1; x += 2) {
                    int idx = row + x;
                    if (mask[idx] == 0) continue;

                    float sum_nb = 0.0f;
                    if (mask[idx - 1])        sum_nb += sol[idx - 1];
                    if (mask[idx + 1])        sum_nb += sol[idx + 1];
                    if (mask[idx - COARSE_W]) sum_nb += sol[idx - COARSE_W];
                    if (mask[idx + COARSE_W]) sum_nb += sol[idx + COARSE_W];

                    float gs = (rhs[idx] + sum_nb) * inv4;
                    sol[idx] = sol[idx] + omega * (gs - sol[idx]);
                }
            }
        }
    }
}

static double compute_residual_and_store(
    const float *sol,
    const float *rhs,
    const uint8_t *mask,
    float *res_out
) {
    for (int i = 0; i < N_PIX; i += 4) {
        wasm_v128_store(res_out + i, wasm_f32x4_splat(0.0f));
    }

    double sum_sq = 0.0;
    for (int y = 1; y < IMG_H - 1; ++y) {
        int row = y * IMG_W;
        for (int x = 1; x < IMG_W - 1; ++x) {
            int idx = row + x;
            if (mask[idx] == 0) continue;

            float sum_nb = 0.0f;
            if (mask[idx - 1])     sum_nb += sol[idx - 1];
            if (mask[idx + 1])     sum_nb += sol[idx + 1];
            if (mask[idx - IMG_W]) sum_nb += sol[idx - IMG_W];
            if (mask[idx + IMG_W]) sum_nb += sol[idx + IMG_W];

            float r = rhs[idx] - (4.0f * sol[idx] - sum_nb);
            res_out[idx] = r;
            sum_sq += (double)r * (double)r;
        }
    }
    return sum_sq;
}

static void build_coarse_mask(const uint8_t *fine_mask, uint8_t *coarse_mask) {
    for (int cy = 0; cy < COARSE_H; ++cy) {
        int fy = cy * 2;
        for (int cx = 0; cx < COARSE_W; ++cx) {
            int fx = cx * 2;
            uint8_t all_in = fine_mask[fy * IMG_W + fx] &
                             fine_mask[fy * IMG_W + fx + 1] &
                             fine_mask[(fy + 1) * IMG_W + fx] &
                             fine_mask[(fy + 1) * IMG_W + fx + 1];
            coarse_mask[cy * COARSE_W + cx] = all_in;
        }
    }
}

static void restrict_residual_2x(
    const float *res_fine,
    const uint8_t *coarse_mask,
    float *rhs_coarse,
    float *sol_coarse
) {
    for (int i = 0; i < COARSE_PIX; i += 4) {
        wasm_v128_store(sol_coarse + i, wasm_f32x4_splat(0.0f));
        wasm_v128_store(rhs_coarse + i, wasm_f32x4_splat(0.0f));
    }

    for (int cy = 1; cy < COARSE_H - 1; ++cy) {
        int fy = cy * 2;
        for (int cx = 1; cx < COARSE_W - 1; ++cx) {
            int cidx = cy * COARSE_W + cx;
            if (coarse_mask[cidx] == 0) continue;

            int fx = cx * 2;
            float avg = 0.25f * (
                res_fine[fy * IMG_W + fx] +
                res_fine[fy * IMG_W + fx + 1] +
                res_fine[(fy + 1) * IMG_W + fx] +
                res_fine[(fy + 1) * IMG_W + fx + 1]
            );
            /* Scale RHS by h_coarse^2 / h_fine^2 = 4 */
            rhs_coarse[cidx] = 4.0f * avg;
        }
    }
}

static void prolongate_add_2x(
    const float *sol_coarse,
    const uint8_t *fine_mask,
    float *sol_fine
) {
    for (int y = 1; y < IMG_H - 1; ++y) {
        int cy0 = (y > 0 ? (y - 1) >> 1 : 0);
        int cy1 = (cy0 + 1 < COARSE_H ? cy0 + 1 : COARSE_H - 1);
        float wy = ((y & 1) == 0) ? 0.25f : 0.75f;
        for (int x = 1; x < IMG_W - 1; ++x) {
            int fidx = y * IMG_W + x;
            if (fine_mask[fidx] == 0) continue;

            int cx0 = (x > 0 ? (x - 1) >> 1 : 0);
            int cx1 = (cx0 + 1 < COARSE_W ? cx0 + 1 : COARSE_W - 1);
            float wx = ((x & 1) == 0) ? 0.25f : 0.75f;

            float e00 = sol_coarse[cy0 * COARSE_W + cx0];
            float e10 = sol_coarse[cy0 * COARSE_W + cx1];
            float e01 = sol_coarse[cy1 * COARSE_W + cx0];
            float e11 = sol_coarse[cy1 * COARSE_W + cx1];

            float corr = (1.0f - wy) * ((1.0f - wx) * e00 + wx * e10)
                       + wy * ((1.0f - wx) * e01 + wx * e11);
            sol_fine[fidx] += corr;
        }
    }
}

void solve_poisson_multigrid_sor(PoissonWorkspace *ws, float omega, SolveStats *stats) {
    build_coarse_mask(ws->mask, ws->mask_coarse);

    uint32_t mask_count = 0;
    for (int i = 0; i < N_PIX; ++i) {
        mask_count += ws->mask[i];
    }
    stats->mask_pixels = mask_count;
    stats->initial_residual = 0.0;
    stats->final_residual = 0.0;

    for (int c = 0; c < 3; ++c) {
        float *sol = ws->solution.ch[c];
        const float *rhs = ws->rhs.ch[c];

        stats->initial_residual += compute_residual_and_store(sol, rhs, ws->mask, ws->res_fine);

        /* V-cycle 1: pre-smooth -> coarse residual correction -> post-smooth */
        red_black_sor_fine(sol, rhs, ws->mask, omega, 12);
        compute_residual_and_store(sol, rhs, ws->mask, ws->res_fine);
        restrict_residual_2x(ws->res_fine, ws->mask_coarse, ws->rhs_coarse, ws->sol_coarse);
        red_black_sor_coarse(ws->sol_coarse, ws->rhs_coarse, ws->mask_coarse, 1.80f, 70);
        prolongate_add_2x(ws->sol_coarse, ws->mask, sol);
        red_black_sor_fine(sol, rhs, ws->mask, omega, 24);

        /* V-cycle 2: second coarse correction + final Red-Black SOR polish */
        compute_residual_and_store(sol, rhs, ws->mask, ws->res_fine);
        restrict_residual_2x(ws->res_fine, ws->mask_coarse, ws->rhs_coarse, ws->sol_coarse);
        red_black_sor_coarse(ws->sol_coarse, ws->rhs_coarse, ws->mask_coarse, 1.80f, 70);
        prolongate_add_2x(ws->sol_coarse, ws->mask, sol);
        red_black_sor_fine(sol, rhs, ws->mask, omega, 90);

        stats->final_residual += compute_residual_and_store(sol, rhs, ws->mask, ws->res_fine);
    }

    /* Compute boundary seam jump metric across mask edges */
    double seam_sum = 0.0;
    for (int y = 1; y < IMG_H - 1; ++y) {
        for (int x = 1; x < IMG_W - 1; ++x) {
            int idx = y * IMG_W + x;
            if (ws->mask[idx] == 0) continue;
            int nb[4] = { idx - 1, idx + 1, idx - IMG_W, idx + IMG_W };
            for (int k = 0; k < 4; ++k) {
                if (ws->mask[nb[k]] == 0) {
                    for (int c = 0; c < 3; ++c) {
                        float d = ws->solution.ch[c][idx] - ws->target.ch[c][nb[k]];
                        seam_sum += (double)(d * d);
                    }
                }
            }
        }
    }
    stats->seam_energy_q16 = (uint64_t)(seam_sum * 65536.0);
}

void quantize_planar_to_rgba8(const PlanarImage *img, uint8_t *out_rgba8) {
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_255 = wasm_f32x4_splat(255.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f);

    for (int i = 0; i < N_PIX; i += 4) {
        v128_t r = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(img->ch[0] + i), v_zero), v_one);
        v128_t g = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(img->ch[1] + i), v_zero), v_one);
        v128_t b = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(img->ch[2] + i), v_zero), v_one);

        v128_t qr = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(wasm_f32x4_mul(r, v_255), v_half));
        v128_t qg = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(wasm_f32x4_mul(g, v_255), v_half));
        v128_t qb = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(wasm_f32x4_mul(b, v_255), v_half));

        int32_t ar[4], ag[4], ab[4];
        wasm_v128_store(ar, qr);
        wasm_v128_store(ag, qg);
        wasm_v128_store(ab, qb);

        for (int k = 0; k < 4; ++k) {
            int p = (i + k) * 4;
            out_rgba8[p + 0] = (uint8_t)ar[k];
            out_rgba8[p + 1] = (uint8_t)ag[k];
            out_rgba8[p + 2] = (uint8_t)ab[k];
            out_rgba8[p + 3] = 255u;
        }
    }
}
