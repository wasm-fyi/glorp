#include "dipole.h"
#include <wasm_simd128.h>

/*
 * 4-wide SIMD pairwise magnetic dipole-dipole kernel.
 * Computes exact magnetic field B_ji, dipole-dipole force F_ji (r^-4),
 * torque tau_i = m_i x B_ji, and Hertzian sphere-sphere contact repulsion
 * for each dipole i against blocks of 4 dipoles j..j+3.
 */
void mag_compute_dipole_pairs_simd(DipoleSoA *s, float mu0_4pi, float contact_k, float contact_c) {
    const int n = s->count;
    const int npad = (n + 3) & ~3;
    s->cap_pad = npad;

    for (int i = n; i < npad; i++) {
        s->px[i] = 1e6f;
        s->py[i] = 1e6f;
        s->pz[i] = 1e6f;
        s->vx[i] = 0.0f;
        s->vy[i] = 0.0f;
        s->vz[i] = 0.0f;
        s->mx[i] = 0.0f;
        s->my[i] = 0.0f;
        s->mz[i] = 0.0f;
        s->radius[i] = 0.0f;
        s->body_id[i] = -1 - i;
    }

    const v128_t v_three = wasm_f32x4_splat(3.0f);
    const v128_t v_five = wasm_f32x4_splat(5.0f);
    const v128_t v_eps = wasm_f32x4_splat(1e-7f);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_mu = wasm_f32x4_splat(mu0_4pi);
    const v128_t v_three_mu = wasm_f32x4_splat(3.0f * mu0_4pi);
    const v128_t v_ck = wasm_f32x4_splat(contact_k);
    const v128_t v_cc = wasm_f32x4_splat(contact_c);

    for (int i = 0; i < n; i++) {
        const v128_t ipx = wasm_f32x4_splat(s->px[i]);
        const v128_t ipy = wasm_f32x4_splat(s->py[i]);
        const v128_t ipz = wasm_f32x4_splat(s->pz[i]);
        const v128_t ivx = wasm_f32x4_splat(s->vx[i]);
        const v128_t ivy = wasm_f32x4_splat(s->vy[i]);
        const v128_t ivz = wasm_f32x4_splat(s->vz[i]);
        const v128_t imx = wasm_f32x4_splat(s->mx[i]);
        const v128_t imy = wasm_f32x4_splat(s->my[i]);
        const v128_t imz = wasm_f32x4_splat(s->mz[i]);
        const v128_t irad = wasm_f32x4_splat(s->radius[i]);
        const v128_t ibid = wasm_i32x4_splat(s->body_id[i]);

        v128_t acc_fx = v_zero;
        v128_t acc_fy = v_zero;
        v128_t acc_fz = v_zero;
        v128_t acc_bx = v_zero;
        v128_t acc_by = v_zero;
        v128_t acc_bz = v_zero;

        for (int j = 0; j < npad; j += 4) {
            const v128_t jbid = wasm_v128_load(&s->body_id[j]);
            /* Mask out dipoles belonging to the same rigid body or padding */
            const v128_t diff_body = wasm_v128_not(wasm_i32x4_eq(ibid, jbid));
            const v128_t not_pad = wasm_i32x4_ge(jbid, wasm_i32x4_splat(0));
            const v128_t valid_mask = wasm_v128_and(diff_body, not_pad);

            const v128_t jpx = wasm_v128_load(&s->px[j]);
            const v128_t jpy = wasm_v128_load(&s->py[j]);
            const v128_t jpz = wasm_v128_load(&s->pz[j]);
            const v128_t jvx = wasm_v128_load(&s->vx[j]);
            const v128_t jvy = wasm_v128_load(&s->vy[j]);
            const v128_t jvz = wasm_v128_load(&s->vz[j]);
            const v128_t jmx = wasm_v128_load(&s->mx[j]);
            const v128_t jmy = wasm_v128_load(&s->my[j]);
            const v128_t jmz = wasm_v128_load(&s->mz[j]);
            const v128_t jrad = wasm_v128_load(&s->radius[j]);

            /* r = p_i - p_j */
            const v128_t dx = wasm_f32x4_sub(ipx, jpx);
            const v128_t dy = wasm_f32x4_sub(ipy, jpy);
            const v128_t dz = wasm_f32x4_sub(ipz, jpz);

            const v128_t r2 = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy)),
                wasm_f32x4_add(wasm_f32x4_mul(dz, dz), v_eps)
            );
            const v128_t r = wasm_f32x4_sqrt(r2);
            const v128_t inv_r = wasm_f32x4_div(wasm_f32x4_splat(1.0f), r);
            const v128_t inv_r2 = wasm_f32x4_mul(inv_r, inv_r);
            const v128_t inv_r3 = wasm_f32x4_mul(inv_r2, inv_r);

            /* Soften dipole kernel slightly inside contact radius to avoid singularity */
            const v128_t sum_rad = wasm_f32x4_add(irad, jrad);
            const v128_t r_eff = wasm_f32x4_max(r, wasm_f32x4_mul(sum_rad, wasm_f32x4_splat(0.75f)));
            const v128_t r_eff2 = wasm_f32x4_mul(r_eff, r_eff);
            const v128_t inv_re = wasm_f32x4_div(wasm_f32x4_splat(1.0f), r_eff);
            const v128_t inv_re2 = wasm_f32x4_div(wasm_f32x4_splat(1.0f), r_eff2);
            const v128_t inv_re3 = wasm_f32x4_mul(inv_re2, inv_re);
            const v128_t inv_re4 = wasm_f32x4_mul(inv_re2, inv_re2);

            /* unit r_hat */
            const v128_t rx = wasm_f32x4_mul(dx, inv_r);
            const v128_t ry = wasm_f32x4_mul(dy, inv_r);
            const v128_t rz = wasm_f32x4_mul(dz, inv_r);

            /* dot products */
            const v128_t m1_dot_r = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_mul(imx, rx), wasm_f32x4_mul(imy, ry)),
                wasm_f32x4_mul(imz, rz)
            );
            const v128_t m2_dot_r = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_mul(jmx, rx), wasm_f32x4_mul(jmy, ry)),
                wasm_f32x4_mul(jmz, rz)
            );
            const v128_t m1_dot_m2 = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_mul(imx, jmx), wasm_f32x4_mul(imy, jmy)),
                wasm_f32x4_mul(imz, jmz)
            );

            /* B_ji = (mu0/4pi * r^-3) * (3 (m_j . r_hat) r_hat - m_j) */
            const v128_t b_scale = wasm_f32x4_mul(v_mu, inv_re3);
            const v128_t c3_m2r = wasm_f32x4_mul(v_three, m2_dot_r);
            const v128_t bx = wasm_f32x4_mul(b_scale, wasm_f32x4_sub(wasm_f32x4_mul(c3_m2r, rx), jmx));
            const v128_t by = wasm_f32x4_mul(b_scale, wasm_f32x4_sub(wasm_f32x4_mul(c3_m2r, ry), jmy));
            const v128_t bz = wasm_f32x4_mul(b_scale, wasm_f32x4_sub(wasm_f32x4_mul(c3_m2r, rz), jmz));

            /* F_ji = (3 mu0/4pi * r^-4) * [ (r.m2)m1 + (r.m1)m2 + (m1.m2)r_hat - 5(r.m1)(r.m2)r_hat ] */
            const v128_t f_scale = wasm_f32x4_mul(v_three_mu, inv_re4);
            const v128_t r_coeff = wasm_f32x4_sub(
                m1_dot_m2,
                wasm_f32x4_mul(v_five, wasm_f32x4_mul(m1_dot_r, m2_dot_r))
            );
            v128_t fx = wasm_f32x4_mul(f_scale,
                wasm_f32x4_add(
                    wasm_f32x4_add(wasm_f32x4_mul(m2_dot_r, imx), wasm_f32x4_mul(m1_dot_r, jmx)),
                    wasm_f32x4_mul(r_coeff, rx)
                )
            );
            v128_t fy = wasm_f32x4_mul(f_scale,
                wasm_f32x4_add(
                    wasm_f32x4_add(wasm_f32x4_mul(m2_dot_r, imy), wasm_f32x4_mul(m1_dot_r, jmy)),
                    wasm_f32x4_mul(r_coeff, ry)
                )
            );
            v128_t fz = wasm_f32x4_mul(f_scale,
                wasm_f32x4_add(
                    wasm_f32x4_add(wasm_f32x4_mul(m2_dot_r, imz), wasm_f32x4_mul(m1_dot_r, jmz)),
                    wasm_f32x4_mul(r_coeff, rz)
                )
            );

            /* Hunt-Crossley damped Hertzian contact if r < radius_i + radius_j */
            const v128_t pen = wasm_f32x4_max(wasm_f32x4_sub(sum_rad, r), v_zero);
            const v128_t pen_sqrt = wasm_f32x4_sqrt(pen);
            const v128_t rvx = wasm_f32x4_sub(ivx, jvx);
            const v128_t rvy = wasm_f32x4_sub(ivy, jvy);
            const v128_t rvz = wasm_f32x4_sub(ivz, jvz);
            const v128_t v_rel_n = wasm_f32x4_add(
                wasm_f32x4_add(wasm_f32x4_mul(rvx, rx), wasm_f32x4_mul(rvy, ry)),
                wasm_f32x4_mul(rvz, rz)
            );
            const v128_t f_hc = wasm_f32x4_mul(
                pen_sqrt,
                wasm_f32x4_sub(wasm_f32x4_mul(v_ck, pen), wasm_f32x4_mul(v_cc, v_rel_n))
            );
            const v128_t f_rep = wasm_f32x4_max(f_hc, v_zero);
            fx = wasm_f32x4_add(fx, wasm_f32x4_mul(f_rep, rx));
            fy = wasm_f32x4_add(fy, wasm_f32x4_mul(f_rep, ry));
            fz = wasm_f32x4_add(fz, wasm_f32x4_mul(f_rep, rz));

            /* Apply valid_mask */
            acc_fx = wasm_f32x4_add(acc_fx, wasm_v128_and(fx, valid_mask));
            acc_fy = wasm_f32x4_add(acc_fy, wasm_v128_and(fy, valid_mask));
            acc_fz = wasm_f32x4_add(acc_fz, wasm_v128_and(fz, valid_mask));
            acc_bx = wasm_f32x4_add(acc_bx, wasm_v128_and(bx, valid_mask));
            acc_by = wasm_f32x4_add(acc_by, wasm_v128_and(by, valid_mask));
            acc_bz = wasm_f32x4_add(acc_bz, wasm_v128_and(bz, valid_mask));
            (void)inv_r3;
        }

        /* Horizontal reductions */
        float sum_fx = wasm_f32x4_extract_lane(acc_fx, 0) + wasm_f32x4_extract_lane(acc_fx, 1) +
                       wasm_f32x4_extract_lane(acc_fx, 2) + wasm_f32x4_extract_lane(acc_fx, 3);
        float sum_fy = wasm_f32x4_extract_lane(acc_fy, 0) + wasm_f32x4_extract_lane(acc_fy, 1) +
                       wasm_f32x4_extract_lane(acc_fy, 2) + wasm_f32x4_extract_lane(acc_fy, 3);
        float sum_fz = wasm_f32x4_extract_lane(acc_fz, 0) + wasm_f32x4_extract_lane(acc_fz, 1) +
                       wasm_f32x4_extract_lane(acc_fz, 2) + wasm_f32x4_extract_lane(acc_fz, 3);

        float sum_bx = wasm_f32x4_extract_lane(acc_bx, 0) + wasm_f32x4_extract_lane(acc_bx, 1) +
                       wasm_f32x4_extract_lane(acc_bx, 2) + wasm_f32x4_extract_lane(acc_bx, 3);
        float sum_by = wasm_f32x4_extract_lane(acc_by, 0) + wasm_f32x4_extract_lane(acc_by, 1) +
                       wasm_f32x4_extract_lane(acc_by, 2) + wasm_f32x4_extract_lane(acc_by, 3);
        float sum_bz = wasm_f32x4_extract_lane(acc_bz, 0) + wasm_f32x4_extract_lane(acc_bz, 1) +
                       wasm_f32x4_extract_lane(acc_bz, 2) + wasm_f32x4_extract_lane(acc_bz, 3);

        s->fx[i] = sum_fx;
        s->fy[i] = sum_fy;
        s->fz[i] = sum_fz;
        s->bx[i] = sum_bx;
        s->by[i] = sum_by;
        s->bz[i] = sum_bz;

        /* Torque on dipole i: tau_i = m_i x B_i */
        s->tx[i] = s->my[i] * sum_bz - s->mz[i] * sum_by;
        s->ty[i] = s->mz[i] * sum_bx - s->mx[i] * sum_bz;
        s->tz[i] = s->mx[i] * sum_by - s->my[i] * sum_bx;
    }
}

/* Quantize dipole positions & moments using saturating float-to-int SIMD instructions */
uint64_t mag_quantize_simd_hash(const DipoleSoA *s, uint64_t h) {
    const v128_t scale_p = wasm_f32x4_splat(4096.0f);
    const v128_t scale_m = wasm_f32x4_splat(1024.0f);
    for (int i = 0; i < s->count; i += 4) {
        v128_t qpx = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(&s->px[i]), scale_p));
        v128_t qpy = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(&s->py[i]), scale_p));
        v128_t qpz = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(&s->pz[i]), scale_p));
        v128_t qmx = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(&s->mx[i]), scale_m));
        int lanes = (s->count - i < 4) ? (s->count - i) : 4;
        int32_t apx[4], apy[4], apz[4], amx[4];
        wasm_v128_store(apx, qpx);
        wasm_v128_store(apy, qpy);
        wasm_v128_store(apz, qpz);
        wasm_v128_store(amx, qmx);
        for (int k = 0; k < lanes; k++) {
            uint64_t mix = ((uint64_t)(uint32_t)apx[k] << 32) ^ (uint64_t)(uint32_t)apy[k];
            mix ^= ((uint64_t)(uint32_t)apz[k] << 16) ^ (uint64_t)(uint32_t)amx[k];
            h ^= mix;
            h *= 1099511628211ULL;
        }
    }
    return h;
}
