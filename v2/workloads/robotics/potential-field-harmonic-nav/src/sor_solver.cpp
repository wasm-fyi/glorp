#include "harmonic.hpp"
#include <math.h>
#include <wasm_simd128.h>

/*
 * Red-Black Checkerboard SOR solver for 2D Laplace equation \nabla^2 phi = 0.
 * Updating 4 horizontal interior cells in SIMD128 with even/odd phase masks preserves
 * exact checkerboard Gauss-Seidel ordering while vectorizing the 5-point stencil.
 */
int solve_harmonic_sor(HarmonicGrid &grid, int max_iters, float tol, float *out_residual) {
    const float omega = 1.84f;
    const float one_m_omega = 1.0f - omega;
    const float quarter_omega = 0.25f * omega;

    const v128_t v_qomega = wasm_f32x4_splat(quarter_omega);
    const v128_t v_1momega = wasm_f32x4_splat(one_m_omega);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);

    /* Phase masks selecting even/odd checkerboard lanes in a 4-wide vector */
    const v128_t mask_even_row = wasm_f32x4_make(1.0f, 0.0f, 1.0f, 0.0f);
    const v128_t mask_odd_row  = wasm_f32x4_make(0.0f, 1.0f, 0.0f, 1.0f);

    float max_diff = 1.0f;
    int iter = 0;

    for (iter = 0; iter < max_iters; ++iter) {
        max_diff = 0.0f;

        for (int color = 0; color < 2; ++color) {
            v128_t vmax = v_zero;
            for (int y = 1; y < GRID_H - 1; ++y) {
                int row = y * GRID_W;
                v128_t phase_mask = ((y + color) & 1) ? mask_odd_row : mask_even_row;

                /* Unaligned SIMD loads for x = 1..GRID_W-5, scalar tail for remainder */
                int x = 1;
                for (; x + 4 <= GRID_W - 1; x += 4) {
                    int idx = row + x;
                    v128_t c_old = wasm_v128_load(&grid.phi[idx]);
                    v128_t n_up = wasm_v128_load(&grid.phi[idx - GRID_W]);
                    v128_t n_dn = wasm_v128_load(&grid.phi[idx + GRID_W]);
                    v128_t n_lt = wasm_v128_load(&grid.phi[idx - 1]);
                    v128_t n_rt = wasm_v128_load(&grid.phi[idx + 1]);

                    v128_t nb_sum = wasm_f32x4_add(wasm_f32x4_add(n_up, n_dn),
                                                   wasm_f32x4_add(n_lt, n_rt));
                    v128_t sor_val = wasm_f32x4_add(wasm_f32x4_mul(v_1momega, c_old),
                                                    wasm_f32x4_mul(v_qomega, nb_sum));

                    v128_t fmask = wasm_v128_load(&grid.free_mask[idx]);
                    v128_t active = wasm_f32x4_mul(fmask, phase_mask);
                    v128_t keep = wasm_f32x4_sub(v_one, active);

                    v128_t c_new = wasm_f32x4_add(wasm_f32x4_mul(active, sor_val),
                                                  wasm_f32x4_mul(keep, c_old));
                    wasm_v128_store(&grid.phi[idx], c_new);

                    v128_t diff = wasm_f32x4_abs(wasm_f32x4_sub(c_new, c_old));
                    vmax = wasm_f32x4_max(vmax, diff);
                }

                for (; x < GRID_W - 1; ++x) {
                    int idx = row + x;
                    if (((x + y) & 1) != color || grid.free_mask[idx] == 0.0f) continue;
                    float old_v = grid.phi[idx];
                    float nb = grid.phi[idx - GRID_W] + grid.phi[idx + GRID_W] +
                               grid.phi[idx - 1] + grid.phi[idx + 1];
                    float new_v = one_m_omega * old_v + quarter_omega * nb;
                    grid.phi[idx] = new_v;
                    float d = fabsf(new_v - old_v);
                    if (d > max_diff) max_diff = d;
                }
            }

            float d4[4];
            wasm_v128_store(d4, vmax);
            for (int k = 0; k < 4; ++k) {
                if (d4[k] > max_diff) max_diff = d4[k];
            }
        }

        if (max_diff < tol && iter >= 40) {
            ++iter;
            break;
        }
    }

    *out_residual = max_diff;
    return iter;
}
