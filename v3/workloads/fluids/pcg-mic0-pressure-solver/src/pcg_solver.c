#include "mic0_grid.h"
#include <wasm_simd128.h>

static float dot_relaxed(const float *a, const float *b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float s = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1) +
              wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
    for (; i < n; i++) s += a[i] * b[i];
    return s;
}

static void axpy_relaxed(float *y, const float *x, float alpha, int32_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f32x4_relaxed_madd(va, vx, vy));
    }
    for (; i < n; i++) y[i] += alpha * x[i];
}

static void xpay_relaxed(float *p, const float *z, float beta, int32_t n) {
    v128_t vb = wasm_f32x4_splat(beta);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vz = wasm_v128_load(z + i);
        wasm_v128_store(p + i, wasm_f32x4_relaxed_madd(vb, vp, vz));
    }
    for (; i < n; i++) p[i] = z[i] + beta * p[i];
}

static void apply_stencil_7pt(const Mic0Domain *d, const float *x, float *y) {
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y_c = 0; y_c < MIC_NY; y_c++) {
            for (int32_t x_c = 0; x_c < MIC_NX; x_c++) {
                int32_t id = m_idx(x_c, y_c, z);
                if (d->cell_type[id] != CELL_FLUID) {
                    y[id] = 0.0f;
                    continue;
                }
                float sum = d->Adiag[id] * x[id];
                if (x_c > 0) sum += d->Ax[m_idx(x_c - 1, y_c, z)] * x[m_idx(x_c - 1, y_c, z)];
                if (x_c < MIC_NX - 1) sum += d->Ax[id] * x[m_idx(x_c + 1, y_c, z)];
                if (y_c > 0) sum += d->Ay[m_idx(x_c, y_c - 1, z)] * x[m_idx(x_c, y_c - 1, z)];
                if (y_c < MIC_NY - 1) sum += d->Ay[id] * x[m_idx(x_c, y_c + 1, z)];
                if (z > 0) sum += d->Az[m_idx(x_c, y_c, z - 1)] * x[m_idx(x_c, y_c, z - 1)];
                if (z < MIC_NZ - 1) sum += d->Az[id] * x[m_idx(x_c, y_c, z + 1)];
                y[id] = sum;
            }
        }
    }
}

void mic0_compute_divergence(Mic0Domain *d, float *div_l2_out) {
    float inv_dx = 1.0f / MIC_DX;
    float sum_sq = 0.0f;
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y = 0; y < MIC_NY; y++) {
            for (int32_t x = 0; x < MIC_NX; x++) {
                int32_t id = m_idx(x, y, z);
                if (d->cell_type[id] != CELL_FLUID) {
                    d->rhs[id] = 0.0f;
                    continue;
                }
                float u_l = (x > 0 && d->cell_type[m_idx(x - 1, y, z)] != CELL_SOLID) ? d->u[id] : 0.0f;
                float u_r = (x < MIC_NX - 1 && d->cell_type[m_idx(x + 1, y, z)] != CELL_SOLID) ? d->u[m_idx(x + 1, y, z)] : 0.0f;
                float v_b = (y > 0 && d->cell_type[m_idx(x, y - 1, z)] != CELL_SOLID) ? d->v[id] : 0.0f;
                float v_t = (y < MIC_NY - 1 && d->cell_type[m_idx(x, y + 1, z)] != CELL_SOLID) ? d->v[m_idx(x, y + 1, z)] : 0.0f;
                float w_k = (z > 0 && d->cell_type[m_idx(x, y, z - 1)] != CELL_SOLID) ? d->w[id] : 0.0f;
                float w_f = (z < MIC_NZ - 1 && d->cell_type[m_idx(x, y, z + 1)] != CELL_SOLID) ? d->w[m_idx(x, y, z + 1)] : 0.0f;

                float div = -((u_r - u_l) + (v_t - v_b) + (w_f - w_k)) * inv_dx;
                d->rhs[id] = div;
                sum_sq += div * div;
            }
        }
    }
    *div_l2_out = sqrtf(sum_sq);
}

uint32_t mic0_pcg_solve(Mic0Domain *d, int32_t max_iters, float tol) {
    /* r = rhs - A * p */
    apply_stencil_7pt(d, d->press, d->cg_s);
    for (int32_t i = 0; i < MIC_TOTAL; i++) {
        d->cg_r[i] = (d->cell_type[i] == CELL_FLUID) ? (d->rhs[i] - d->cg_s[i]) : 0.0f;
    }

    float r0_norm = sqrtf(dot_relaxed(d->cg_r, d->cg_r, MIC_TOTAL));
    if (r0_norm < 1e-12f) return 0;

    mic0_apply(d, d->cg_r, d->cg_z);
    for (int32_t i = 0; i < MIC_TOTAL; i++) {
        d->cg_p[i] = d->cg_z[i];
    }

    float rho = dot_relaxed(d->cg_r, d->cg_z, MIC_TOTAL);
    uint32_t iters = 0;

    for (int32_t it = 0; it < max_iters; it++) {
        apply_stencil_7pt(d, d->cg_p, d->cg_s);
        float pAs = dot_relaxed(d->cg_p, d->cg_s, MIC_TOTAL);
        if (pAs <= 1e-20f) break;

        float alpha = rho / pAs;
        axpy_relaxed(d->press, d->cg_p, alpha, MIC_TOTAL);
        axpy_relaxed(d->cg_r, d->cg_s, -alpha, MIC_TOTAL);
        iters++;

        float rnorm = sqrtf(dot_relaxed(d->cg_r, d->cg_r, MIC_TOTAL));
        if (rnorm <= tol * r0_norm) break;

        mic0_apply(d, d->cg_r, d->cg_z);
        float rho_new = dot_relaxed(d->cg_r, d->cg_z, MIC_TOTAL);
        if (rho_new <= 1e-24f) break;

        float beta = rho_new / rho;
        xpay_relaxed(d->cg_p, d->cg_z, beta, MIC_TOTAL);
        rho = rho_new;
    }

    d->total_pcg_iters += iters;
    return iters;
}

void mic0_project_velocities(Mic0Domain *d, float dt_over_rho) {
    float scale = dt_over_rho / MIC_DX;
    for (int32_t z = 0; z < MIC_NZ; z++) {
        for (int32_t y = 0; y < MIC_NY; y++) {
            for (int32_t x = 0; x < MIC_NX; x++) {
                int32_t id = m_idx(x, y, z);
                if (x > 0) {
                    uint8_t c0 = d->cell_type[m_idx(x - 1, y, z)];
                    uint8_t c1 = d->cell_type[id];
                    if (c0 == CELL_SOLID || c1 == CELL_SOLID) d->u[id] = 0.0f;
                    else if (c0 == CELL_FLUID || c1 == CELL_FLUID) {
                        d->u[id] -= scale * (d->press[id] - d->press[m_idx(x - 1, y, z)]);
                    }
                }
                if (y > 0) {
                    uint8_t c0 = d->cell_type[m_idx(x, y - 1, z)];
                    uint8_t c1 = d->cell_type[id];
                    if (c0 == CELL_SOLID || c1 == CELL_SOLID) d->v[id] = 0.0f;
                    else if (c0 == CELL_FLUID || c1 == CELL_FLUID) {
                        d->v[id] -= scale * (d->press[id] - d->press[m_idx(x, y - 1, z)]);
                    }
                }
                if (z > 0) {
                    uint8_t c0 = d->cell_type[m_idx(x, y, z - 1)];
                    uint8_t c1 = d->cell_type[id];
                    if (c0 == CELL_SOLID || c1 == CELL_SOLID) d->w[id] = 0.0f;
                    else if (c0 == CELL_FLUID || c1 == CELL_FLUID) {
                        d->w[id] -= scale * (d->press[id] - d->press[m_idx(x, y, z - 1)]);
                    }
                }
            }
        }
    }
}
