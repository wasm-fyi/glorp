#include "flow.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

/*
 * Horn-Schunck (1981) 2x2x2 cube finite differences for Ex, Ey, Et:
 * Ex = 0.25 * ( (I0[x+1,y] - I0[x,y]) + (I0[x+1,y+1] - I0[x,y+1])
 *             + (I1[x+1,y] - I1[x,y]) + (I1[x+1,y+1] - I1[x,y+1]) )
 */
void hs_compute_derivatives_simd(HSContext *ctx) {
    const v128_t quarter = wasm_f32x4_splat(0.25f);
    memset(ctx->ex, 0, HS_N * sizeof(float));
    memset(ctx->ey, 0, HS_N * sizeof(float));
    memset(ctx->et, 0, HS_N * sizeof(float));

    for (int y = 0; y < HS_H - 1; y++) {
        const float *a0 = ctx->i0 + y * HS_W;
        const float *a1 = ctx->i0 + (y + 1) * HS_W;
        const float *b0 = ctx->i1 + y * HS_W;
        const float *b1 = ctx->i1 + (y + 1) * HS_W;
        float *ex_row = ctx->ex + y * HS_W;
        float *ey_row = ctx->ey + y * HS_W;
        float *et_row = ctx->et + y * HS_W;

        int x = 0;
        for (; x + 4 <= HS_W - 1; x += 4) {
            v128_t a00 = wasm_v128_load(a0 + x);
            v128_t a01 = wasm_v128_load(a0 + x + 1);
            v128_t a10 = wasm_v128_load(a1 + x);
            v128_t a11 = wasm_v128_load(a1 + x + 1);

            v128_t b00 = wasm_v128_load(b0 + x);
            v128_t b01 = wasm_v128_load(b0 + x + 1);
            v128_t b10 = wasm_v128_load(b1 + x);
            v128_t b11 = wasm_v128_load(b1 + x + 1);

            v128_t gx = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_sub(a01, a00), wasm_f32x4_sub(a11, a10)),
                wasm_f32x4_add(wasm_f32x4_sub(b01, b00), wasm_f32x4_sub(b11, b10)));

            v128_t gy = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_sub(a10, a00), wasm_f32x4_sub(a11, a01)),
                wasm_f32x4_add(wasm_f32x4_sub(b10, b00), wasm_f32x4_sub(b11, b01)));

            v128_t gt = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_sub(b00, a00), wasm_f32x4_sub(b01, a01)),
                wasm_f32x4_add(wasm_f32x4_sub(b10, a10), wasm_f32x4_sub(b11, a11)));

            wasm_v128_store(ex_row + x, wasm_f32x4_mul(gx, quarter));
            wasm_v128_store(ey_row + x, wasm_f32x4_mul(gy, quarter));
            wasm_v128_store(et_row + x, wasm_f32x4_mul(gt, quarter));
        }
        for (; x < HS_W - 1; x++) {
            ex_row[x] = 0.25f * ((a0[x + 1] - a0[x]) + (a1[x + 1] - a1[x])
                               + (b0[x + 1] - b0[x]) + (b1[x + 1] - b1[x]));
            ey_row[x] = 0.25f * ((a1[x] - a0[x]) + (a1[x + 1] - a0[x + 1])
                               + (b1[x] - b0[x]) + (b1[x + 1] - b0[x + 1]));
            et_row[x] = 0.25f * ((b0[x] - a0[x]) + (b0[x + 1] - a0[x + 1])
                               + (b1[x] - a1[x]) + (b1[x + 1] - a1[x + 1]));
        }
    }
}

void hs_solve_simd(HSContext *ctx, float alpha, int iterations) {
    memset(ctx->u, 0, HS_N * sizeof(float));
    memset(ctx->v, 0, HS_N * sizeof(float));
    memset(ctx->u_next, 0, HS_N * sizeof(float));
    memset(ctx->v_next, 0, HS_N * sizeof(float));

    const v128_t alpha2_v = wasm_f32x4_splat(alpha * alpha);
    const v128_t w_ax = wasm_f32x4_splat(1.0f / 6.0f);
    const v128_t w_dg = wasm_f32x4_splat(1.0f / 12.0f);
    const float alpha2 = alpha * alpha;

    for (int iter = 0; iter < iterations; iter++) {
        for (int y = 1; y < HS_H - 1; y++) {
            const float *u_up = ctx->u + (y - 1) * HS_W;
            const float *u_md = ctx->u + y * HS_W;
            const float *u_dn = ctx->u + (y + 1) * HS_W;
            const float *v_up = ctx->v + (y - 1) * HS_W;
            const float *v_md = ctx->v + y * HS_W;
            const float *v_dn = ctx->v + (y + 1) * HS_W;

            const float *ex_r = ctx->ex + y * HS_W;
            const float *ey_r = ctx->ey + y * HS_W;
            const float *et_r = ctx->et + y * HS_W;

            float *un = ctx->u_next + y * HS_W;
            float *vn = ctx->v_next + y * HS_W;

            int x = 1;
            for (; x + 4 <= HS_W - 1; x += 4) {
                v128_t u_ax = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_v128_load(u_md + x - 1), wasm_v128_load(u_md + x + 1)),
                    wasm_f32x4_add(wasm_v128_load(u_up + x), wasm_v128_load(u_dn + x)));
                v128_t u_dg = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_v128_load(u_up + x - 1), wasm_v128_load(u_up + x + 1)),
                    wasm_f32x4_add(wasm_v128_load(u_dn + x - 1), wasm_v128_load(u_dn + x + 1)));
                v128_t u_bar = wasm_f32x4_add(wasm_f32x4_mul(u_ax, w_ax), wasm_f32x4_mul(u_dg, w_dg));

                v128_t v_ax = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_v128_load(v_md + x - 1), wasm_v128_load(v_md + x + 1)),
                    wasm_f32x4_add(wasm_v128_load(v_up + x), wasm_v128_load(v_dn + x)));
                v128_t v_dg = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_v128_load(v_up + x - 1), wasm_v128_load(v_up + x + 1)),
                    wasm_f32x4_add(wasm_v128_load(v_dn + x - 1), wasm_v128_load(v_dn + x + 1)));
                v128_t v_bar = wasm_f32x4_add(wasm_f32x4_mul(v_ax, w_ax), wasm_f32x4_mul(v_dg, w_dg));

                v128_t ex = wasm_v128_load(ex_r + x);
                v128_t ey = wasm_v128_load(ey_r + x);
                v128_t et = wasm_v128_load(et_r + x);

                v128_t num = wasm_f32x4_add(
                    wasm_f32x4_add(wasm_f32x4_mul(ex, u_bar), wasm_f32x4_mul(ey, v_bar)),
                    et);
                v128_t den = wasm_f32x4_add(
                    alpha2_v,
                    wasm_f32x4_add(wasm_f32x4_mul(ex, ex), wasm_f32x4_mul(ey, ey)));
                v128_t term = wasm_f32x4_div(num, den);

                wasm_v128_store(un + x, wasm_f32x4_sub(u_bar, wasm_f32x4_mul(ex, term)));
                wasm_v128_store(vn + x, wasm_f32x4_sub(v_bar, wasm_f32x4_mul(ey, term)));
            }

            for (; x < HS_W - 1; x++) {
                float u_bar = (1.0f / 6.0f) * (u_md[x - 1] + u_md[x + 1] + u_up[x] + u_dn[x])
                            + (1.0f / 12.0f) * (u_up[x - 1] + u_up[x + 1] + u_dn[x - 1] + u_dn[x + 1]);
                float v_bar = (1.0f / 6.0f) * (v_md[x - 1] + v_md[x + 1] + v_up[x] + v_dn[x])
                            + (1.0f / 12.0f) * (v_up[x - 1] + v_up[x + 1] + v_dn[x - 1] + v_dn[x + 1]);
                float ex = ex_r[x], ey = ey_r[x], et = et_r[x];
                float term = (ex * u_bar + ey * v_bar + et) / (alpha2 + ex * ex + ey * ey);
                un[x] = u_bar - ex * term;
                vn[x] = v_bar - ey * term;
            }
        }

        float *tmp_u = ctx->u;
        ctx->u = ctx->u_next;
        ctx->u_next = tmp_u;

        float *tmp_v = ctx->v;
        ctx->v = ctx->v_next;
        ctx->v_next = tmp_v;
    }
}

uint64_t hs_evaluate_and_hash(HSContext *ctx) {
    const v128_t scale = wasm_f32x4_splat(4096.0f);
    double epe_sum = 0.0;

    for (int i = 0; i < HS_N; i += 4) {
        v128_t uv = wasm_v128_load(ctx->u + i);
        v128_t vv = wasm_v128_load(ctx->v + i);
        v128_t qu = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(uv, scale));
        v128_t qv = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vv, scale));
        wasm_v128_store(ctx->q_uv + i, qu);
        wasm_v128_store(ctx->q_uv + HS_N + i, qv);
    }

    for (int y = 8; y < HS_H - 8; y++) {
        for (int x = 8; x < HS_W - 8; x++) {
            int idx = y * HS_W + x;
            float du = ctx->u[idx] - ctx->gt_u[idx];
            float dv = ctx->v[idx] - ctx->gt_v[idx];
            epe_sum += (double)sqrtf(du * du + dv * dv);
        }
    }

    uint64_t h = XXH64(ctx->q_uv, (size_t)(2 * HS_N) * sizeof(int32_t), 0x4853464C4F57ULL);
    uint64_t epe_q = (uint64_t)(epe_sum * 100.0);
    return h ^ (epe_q * 0x9E3779B97F4A7C15ULL);
}
