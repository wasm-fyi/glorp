#include "md.h"
#include <wasm_simd128.h>

void md_compute_forces_simd(MDSystem *sys) {
    const v128_t vL = wasm_f32x4_splat(sys->box_len);
    const v128_t vInvL = wasm_f32x4_splat(sys->inv_box_len);
    const v128_t vRcut2 = wasm_f32x4_splat(sys->r_cut * sys->r_cut);
    const v128_t vEps = wasm_f32x4_splat(1e-6f);
    const v128_t vOne = wasm_f32x4_splat(1.0f);
    const v128_t vTwo = wasm_f32x4_splat(2.0f);
    const v128_t vFour = wasm_f32x4_splat(4.0f);
    const v128_t v24 = wasm_f32x4_splat(24.0f);
    const v128_t vUshift = wasm_f32x4_splat(sys->u_shift);
    const v128_t vZero = wasm_f32x4_splat(0.0f);

    float total_u = 0.0f;
    float total_vir = 0.0f;

    for (int i = 0; i < NUM_ATOMS; i++) {
        v128_t vxi = wasm_f32x4_splat(sys->x[i]);
        v128_t vyi = wasm_f32x4_splat(sys->y[i]);
        v128_t vzi = wasm_f32x4_splat(sys->z[i]);

        v128_t acc_fx = vZero;
        v128_t acc_fy = vZero;
        v128_t acc_fz = vZero;
        v128_t acc_u  = vZero;
        v128_t acc_w  = vZero;

        const int32_t *row = &sys->nlist[i * MAX_NEIGHBORS];
        int cnt = sys->ncount[i];
        int k = 0;

        for (; k + 4 <= cnt; k += 4) {
            int j0 = row[k + 0];
            int j1 = row[k + 1];
            int j2 = row[k + 2];
            int j3 = row[k + 3];

            v128_t vxj = wasm_f32x4_make(sys->x[j0], sys->x[j1], sys->x[j2], sys->x[j3]);
            v128_t vyj = wasm_f32x4_make(sys->y[j0], sys->y[j1], sys->y[j2], sys->y[j3]);
            v128_t vzj = wasm_f32x4_make(sys->z[j0], sys->z[j1], sys->z[j2], sys->z[j3]);

            v128_t dx = wasm_f32x4_sub(vxi, vxj);
            v128_t dy = wasm_f32x4_sub(vyi, vyj);
            v128_t dz = wasm_f32x4_sub(vzi, vzj);

            /* Periodic minimum-image convention using SIMD nearest rounding */
            dx = wasm_f32x4_sub(dx, wasm_f32x4_mul(vL, wasm_f32x4_nearest(wasm_f32x4_mul(dx, vInvL))));
            dy = wasm_f32x4_sub(dy, wasm_f32x4_mul(vL, wasm_f32x4_nearest(wasm_f32x4_mul(dy, vInvL))));
            dz = wasm_f32x4_sub(dz, wasm_f32x4_mul(vL, wasm_f32x4_nearest(wasm_f32x4_mul(dz, vInvL))));

            v128_t r2 = wasm_f32x4_add(wasm_f32x4_mul(dx, dx),
                        wasm_f32x4_add(wasm_f32x4_mul(dy, dy), wasm_f32x4_mul(dz, dz)));

            v128_t mask = wasm_v128_and(wasm_f32x4_lt(r2, vRcut2), wasm_f32x4_gt(r2, vEps));
            v128_t safe_r2 = wasm_v128_bitselect(r2, vOne, mask);
            v128_t inv_r2 = wasm_f32x4_div(vOne, safe_r2);
            v128_t inv_r6 = wasm_f32x4_mul(inv_r2, wasm_f32x4_mul(inv_r2, inv_r2));

            /* F_ij / r = 24 * inv_r2 * inv_r6 * (2 * inv_r6 - 1) */
            v128_t f_over_r = wasm_f32x4_mul(v24, wasm_f32x4_mul(inv_r2, wasm_f32x4_mul(inv_r6,
                              wasm_f32x4_sub(wasm_f32x4_mul(vTwo, inv_r6), vOne))));
            f_over_r = wasm_v128_and(f_over_r, mask);

            v128_t u_pair = wasm_f32x4_sub(wasm_f32x4_mul(vFour, wasm_f32x4_mul(inv_r6, wasm_f32x4_sub(inv_r6, vOne))), vUshift);
            u_pair = wasm_v128_and(u_pair, mask);

            v128_t w_pair = wasm_f32x4_mul(f_over_r, r2);

            acc_fx = wasm_f32x4_add(acc_fx, wasm_f32x4_mul(f_over_r, dx));
            acc_fy = wasm_f32x4_add(acc_fy, wasm_f32x4_mul(f_over_r, dy));
            acc_fz = wasm_f32x4_add(acc_fz, wasm_f32x4_mul(f_over_r, dz));
            acc_u  = wasm_f32x4_add(acc_u, u_pair);
            acc_w  = wasm_f32x4_add(acc_w, w_pair);
        }

        float fx = wasm_f32x4_extract_lane(acc_fx, 0) + wasm_f32x4_extract_lane(acc_fx, 1) +
                   wasm_f32x4_extract_lane(acc_fx, 2) + wasm_f32x4_extract_lane(acc_fx, 3);
        float fy = wasm_f32x4_extract_lane(acc_fy, 0) + wasm_f32x4_extract_lane(acc_fy, 1) +
                   wasm_f32x4_extract_lane(acc_fy, 2) + wasm_f32x4_extract_lane(acc_fy, 3);
        float fz = wasm_f32x4_extract_lane(acc_fz, 0) + wasm_f32x4_extract_lane(acc_fz, 1) +
                   wasm_f32x4_extract_lane(acc_fz, 2) + wasm_f32x4_extract_lane(acc_fz, 3);
        float ui = wasm_f32x4_extract_lane(acc_u, 0) + wasm_f32x4_extract_lane(acc_u, 1) +
                   wasm_f32x4_extract_lane(acc_u, 2) + wasm_f32x4_extract_lane(acc_u, 3);
        float wi = wasm_f32x4_extract_lane(acc_w, 0) + wasm_f32x4_extract_lane(acc_w, 1) +
                   wasm_f32x4_extract_lane(acc_w, 2) + wasm_f32x4_extract_lane(acc_w, 3);

        float L = sys->box_len;
        float invL = sys->inv_box_len;
        float r_cut2 = sys->r_cut * sys->r_cut;
        float xi = sys->x[i], yi = sys->y[i], zi = sys->z[i];

        for (; k < cnt; k++) {
            int j = row[k];
            float dx = mic_delta(xi - sys->x[j], L, invL);
            float dy = mic_delta(yi - sys->y[j], L, invL);
            float dz = mic_delta(zi - sys->z[j], L, invL);
            float r2 = dx * dx + dy * dy + dz * dz;
            if (r2 < r_cut2 && r2 > 1e-6f) {
                float inv_r2 = 1.0f / r2;
                float inv_r6 = inv_r2 * inv_r2 * inv_r2;
                float f_over_r = 24.0f * inv_r2 * inv_r6 * (2.0f * inv_r6 - 1.0f);
                fx += f_over_r * dx;
                fy += f_over_r * dy;
                fz += f_over_r * dz;
                ui += 4.0f * inv_r6 * (inv_r6 - 1.0f) - sys->u_shift;
                wi += f_over_r * r2;
            }
        }

        sys->fx[i] = fx;
        sys->fy[i] = fy;
        sys->fz[i] = fz;
        /* Full neighbor list double-counts each pair */
        total_u += 0.5f * ui;
        total_vir += 0.5f * wi;
    }

    sys->potential_e = total_u;
    sys->virial = total_vir;
}

void md_compute_forces_scalar(const MDSystem *sys, float *out_fx, float *out_fy, float *out_fz, float *out_pot, float *out_vir) {
    float L = sys->box_len;
    float invL = sys->inv_box_len;
    float r_cut2 = sys->r_cut * sys->r_cut;
    float total_u = 0.0f;
    float total_vir = 0.0f;

    for (int i = 0; i < NUM_ATOMS; i++) {
        float xi = sys->x[i], yi = sys->y[i], zi = sys->z[i];
        float fx = 0.0f, fy = 0.0f, fz = 0.0f;
        const int32_t *row = &sys->nlist[i * MAX_NEIGHBORS];
        int cnt = sys->ncount[i];
        for (int k = 0; k < cnt; k++) {
            int j = row[k];
            float dx = mic_delta(xi - sys->x[j], L, invL);
            float dy = mic_delta(yi - sys->y[j], L, invL);
            float dz = mic_delta(zi - sys->z[j], L, invL);
            float r2 = dx * dx + dy * dy + dz * dz;
            if (r2 < r_cut2 && r2 > 1e-6f) {
                float inv_r2 = 1.0f / r2;
                float inv_r6 = inv_r2 * inv_r2 * inv_r2;
                float f_over_r = 24.0f * inv_r2 * inv_r6 * (2.0f * inv_r6 - 1.0f);
                fx += f_over_r * dx;
                fy += f_over_r * dy;
                fz += f_over_r * dz;
                total_u += 0.5f * (4.0f * inv_r6 * (inv_r6 - 1.0f) - sys->u_shift);
                total_vir += 0.5f * (f_over_r * r2);
            }
        }
        out_fx[i] = fx;
        out_fy[i] = fy;
        out_fz[i] = fz;
    }
    *out_pot = total_u;
    *out_vir = total_vir;
}
