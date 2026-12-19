#include "smagorinsky.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace les {

void compute_strain_tensor(
    const float *u, const float *v, const float *w,
    float *s11, float *s22, float *s33,
    float *s12, float *s13, float *s23,
    float *strain_norm,
    BcMode bc
) {
    const float inv_2dx = 0.5f / DX;
    const float inv_dx = 1.0f / DX;
    const v128_t v_half = wasm_f32x4_splat(0.5f);
    const v128_t v_two = wasm_f32x4_splat(2.0f);

    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);

        for (int y = 0; y < NY; y++) {
            int ym = (bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            float scale_y = (bc == BcMode::ChannelXZPeriodicWallY && (y == 0 || y == NY - 1)) ? inv_dx : inv_2dx;

            int row = (z * NY + y) * NX;
            int row_ym = (z * NY + ym) * NX;
            int row_yp = (z * NY + yp) * NX;
            int row_zm = (zm * NY + y) * NX;
            int row_zp = (zp * NY + y) * NX;

            // 1. Scalar pass for x derivatives (handles periodic x-wrap at x=0 and x=NX-1 cleanly)
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                int id = row + x;

                float dudx = (u[row + xr] - u[row + xl]) * inv_2dx;
                float dvdx = (v[row + xr] - v[row + xl]) * inv_2dx;
                float dwdx = (w[row + xr] - w[row + xl]) * inv_2dx;

                float dudy = (u[row_yp + x] - u[row_ym + x]) * scale_y;
                float dvdy = (v[row_yp + x] - v[row_ym + x]) * scale_y;
                float dwdy = (w[row_yp + x] - w[row_ym + x]) * scale_y;

                float dudz = (u[row_zp + x] - u[row_zm + x]) * inv_2dx;
                float dvdz = (v[row_zp + x] - v[row_zm + x]) * inv_2dx;
                float dwdz = (w[row_zp + x] - w[row_zm + x]) * inv_2dx;

                s11[id] = dudx;
                s22[id] = dvdy;
                s33[id] = dwdz;
                s12[id] = 0.5f * (dudy + dvdx);
                s13[id] = 0.5f * (dudz + dwdx);
                s23[id] = 0.5f * (dvdz + dwdy);
            }

            // 2. SIMD128 pass computing Frobenius norm |S| = sqrt(2 * (S11^2+S22^2+S33^2 + 2*(S12^2+S13^2+S23^2)))
            for (int x = 0; x < NX; x += 4) {
                int id = row + x;
                v128_t a11 = wasm_v128_load(s11 + id);
                v128_t a22 = wasm_v128_load(s22 + id);
                v128_t a33 = wasm_v128_load(s33 + id);
                v128_t a12 = wasm_v128_load(s12 + id);
                v128_t a13 = wasm_v128_load(s13 + id);
                v128_t a23 = wasm_v128_load(s23 + id);

                v128_t diag2 = wasm_f32x4_add(
                    wasm_f32x4_mul(a11, a11),
                    wasm_f32x4_add(wasm_f32x4_mul(a22, a22), wasm_f32x4_mul(a33, a33))
                );
                v128_t off2 = wasm_f32x4_add(
                    wasm_f32x4_mul(a12, a12),
                    wasm_f32x4_add(wasm_f32x4_mul(a13, a13), wasm_f32x4_mul(a23, a23))
                );
                v128_t sum_sq = wasm_f32x4_add(diag2, wasm_f32x4_mul(v_two, off2));
                v128_t sn = wasm_f32x4_sqrt(wasm_f32x4_mul(v_two, sum_sq));
                wasm_v128_store(strain_norm + id, sn);
            }
        }
    }
    (void)v_half;
}

SgsSummary update_static_smagorinsky(LesGrid3D *g, float cs_const) {
    compute_strain_tensor(
        g->u, g->v, g->w,
        g->s11, g->s22, g->s33, g->s12, g->s13, g->s23,
        g->strain_norm, g->bc
    );

    const float cs_delta2 = (cs_const * DX) * (cs_const * DX);
    const v128_t v_cs2 = wasm_f32x4_splat(cs_const * cs_const);
    const v128_t v_csd2 = wasm_f32x4_splat(cs_delta2);

    double sum_s = 0.0;
    double sum_diss = 0.0;
    float max_nut = 0.0f;

    for (int i = 0; i < NCELLS; i += 4) {
        v128_t sn = wasm_v128_load(g->strain_norm + i);
        v128_t fd = wasm_v128_load(g->wall_damp + i);
        v128_t nut = wasm_f32x4_mul(wasm_f32x4_mul(v_csd2, wasm_f32x4_mul(fd, fd)), sn);
        wasm_v128_store(g->nu_t + i, nut);
        wasm_v128_store(g->cs2 + i, wasm_f32x4_mul(v_cs2, wasm_f32x4_mul(fd, fd)));

        for (int k = 0; k < 4; k++) {
            float s = g->strain_norm[i + k];
            float nu = g->nu_t[i + k];
            sum_s += double(s);
            // Subgrid dissipation rate: eps_sgs = 2 * nu_t * S_ij S_ij = nu_t * |S|^2
            sum_diss += double(nu) * double(s) * double(s);
            if (nu > max_nut) max_nut = nu;

            // Signed regime tag (-1 laminar/low-strain, 0 transitional, +1/+2 intense subgrid shear)
            g->regime_tag[i + k] = (s > 1.5f) ? int8_t(2) : ((s > 0.4f) ? int8_t(1) : ((s < 0.05f) ? int8_t(-1) : int8_t(0)));
        }
    }

    return SgsSummary{
        static_cast<float>(sum_s / double(NCELLS)),
        max_nut,
        cs_const,
        static_cast<float>(sum_diss / double(NCELLS)),
    };
}

// Helper to test-filter symmetric product of velocity components for Leonard stress L_ij
static void compute_leonard_and_m_terms(
    LesGrid3D *g,
    float *num_lm,
    float *den_mm
) {
    // Allocate filtered strain components in u_tmp/v_tmp/w_tmp/p/div? No, use buf_a/b/c/d sequentially!
    // First test-filter u, v, w -> u_filt, v_filt, w_filt
    box_test_filter_3d(g->u, g->u_filt, g->buf_a, g->bc);
    box_test_filter_3d(g->v, g->v_filt, g->buf_a, g->bc);
    box_test_filter_3d(g->w, g->w_filt, g->buf_a, g->bc);

    // Compute filtered strain-rate tensor \hat{S}_ij -> temporarily reuse u_tmp..div? No, compute |S| * S_ij first!
    // Wait: we still have s11..s23 & strain_norm from grid-level! Let's save grid-level strain norm into buf_d,
    // and accumulate L_ij * M_ij and M_ij * M_ij component by component!
    copy_field_simd(g->buf_d, g->strain_norm);

    const float delta2 = DX * DX;
    const float delta_hat2 = 4.0f * delta2; // test filter width = 2 * Delta

    // We evaluate filtered strain components directly into u_tmp, v_tmp, w_tmp, cs2, div, buf_b?
    // Better: compute filtered strain tensor into 6 scratch pointers? Let's keep it clean:
    // Use g->u_tmp, v_tmp, w_tmp for hat_S11, hat_S22, hat_S33; compute off-diagonals on-the-fly or reuse!
    // Actually we have 4 scratch buffers buf_a, buf_b, buf_c, buf_d; let's compute hat_strain_norm via a dedicated helper!
    // Let's pass u_tmp, v_tmp, w_tmp as temporary hat_s11, hat_s22, hat_s33 and p/div as hat_s12, hat_s13?
    // Careful: g->p must be preserved across steps for Red-Black SOR warm-start!
    // So NEVER overwrite g->p! Instead, allocate 7 small fields once in LesGrid3D?
    // Actually, let's compute filtered strain components directly from u_filt, v_filt, w_filt inline in a 3D loop!
    // Wait: M_ij = 2 * delta^2 * test_filter(|S| * S_ij) - 2 * delta_hat^2 * |\hat{S}| * \hat{S}_ij
    // We only need test_filter(|S| * S_ij) for each of the 6 symmetric components!
    // And L_ij = test_filter(u_i * u_j) - \hat{u}_i * \hat{u}_j for each of the 6 symmetric components!
    // Doing 1 component at a time uses ONLY buf_a (scratch), buf_b (test_filter(|S|*S_ij)), buf_c (test_filter(u_i*u_j))!

    clear_field_simd(num_lm, 0.0f);
    clear_field_simd(den_mm, 0.0f);

    // Precompute |\hat{S}| into g->div (safe, div is recomputed every projection!)
    const float inv_2dx = 0.5f / DX;
    const float inv_dx = 1.0f / DX;
    for (int z = 0; z < NZ; z++) {
        int zm = wrap_idx(z - 1, NZ);
        int zp = wrap_idx(z + 1, NZ);
        for (int y = 0; y < NY; y++) {
            int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
            int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
            float scale_y = (g->bc == BcMode::ChannelXZPeriodicWallY && (y == 0 || y == NY - 1)) ? inv_dx : inv_2dx;
            int row = (z * NY + y) * NX;
            for (int x = 0; x < NX; x++) {
                int xl = (x == 0) ? (NX - 1) : (x - 1);
                int xr = (x == NX - 1) ? 0 : (x + 1);
                int id = row + x;

                float hs11 = (g->u_filt[row + xr] - g->u_filt[row + xl]) * inv_2dx;
                float hs22 = (g->v_filt[(z * NY + yp) * NX + x] - g->v_filt[(z * NY + ym) * NX + x]) * scale_y;
                float hs33 = (g->w_filt[(zp * NY + y) * NX + x] - g->w_filt[(zm * NY + y) * NX + x]) * inv_2dx;
                float hs12 = 0.5f * ((g->u_filt[(z * NY + yp) * NX + x] - g->u_filt[(z * NY + ym) * NX + x]) * scale_y
                                   + (g->v_filt[row + xr] - g->v_filt[row + xl]) * inv_2dx);
                float hs13 = 0.5f * ((g->u_filt[(zp * NY + y) * NX + x] - g->u_filt[(zm * NY + y) * NX + x]) * inv_2dx
                                   + (g->w_filt[row + xr] - g->w_filt[row + xl]) * inv_2dx);
                float hs23 = 0.5f * ((g->v_filt[(zp * NY + y) * NX + x] - g->v_filt[(zm * NY + y) * NX + x]) * inv_2dx
                                   + (g->w_filt[(z * NY + yp) * NX + x] - g->w_filt[(z * NY + ym) * NX + x]) * scale_y);

                float norm2 = 2.0f * (hs11 * hs11 + hs22 * hs22 + hs33 * hs33 + 2.0f * (hs12 * hs12 + hs13 * hs13 + hs23 * hs23));
                g->div[id] = static_cast<float>(sqrt(double(norm2)));
            }
        }
    }

    // Process each of the 6 independent tensor components (11, 22, 33, 12, 13, 23) with symmetry weight 1 or 2
    const float *s_comps[6] = { g->s11, g->s22, g->s33, g->s12, g->s13, g->s23 };
    const float *vel_a[6]   = { g->u, g->v, g->w, g->u, g->u, g->v };
    const float *vel_b[6]   = { g->u, g->v, g->w, g->v, g->w, g->w };
    const float *fvel_a[6]  = { g->u_filt, g->v_filt, g->w_filt, g->u_filt, g->u_filt, g->v_filt };
    const float *fvel_b[6]  = { g->u_filt, g->v_filt, g->w_filt, g->v_filt, g->w_filt, g->w_filt };
    const float mult[6]     = { 1.0f, 1.0f, 1.0f, 2.0f, 2.0f, 2.0f };

    for (int c = 0; c < 6; c++) {
        const float *sc = s_comps[c];
        const float *va = vel_a[c];
        const float *vb = vel_b[c];

        // u_tmp = |S| * S_c, v_tmp = u_a * u_b
        for (int i = 0; i < NCELLS; i += 4) {
            v128_t sn = wasm_v128_load(g->buf_d + i);
            v128_t s_val = wasm_v128_load(sc + i);
            wasm_v128_store(g->u_tmp + i, wasm_f32x4_mul(sn, s_val));

            v128_t a = wasm_v128_load(va + i);
            v128_t b = wasm_v128_load(vb + i);
            wasm_v128_store(g->v_tmp + i, wasm_f32x4_mul(a, b));
        }

        // buf_b = test_filter(|S| * S_c), buf_c = test_filter(u_a * u_b)
        box_test_filter_3d(g->u_tmp, g->buf_b, g->buf_a, g->bc);
        box_test_filter_3d(g->v_tmp, g->buf_c, g->buf_a, g->bc);

        const float *fa = fvel_a[c];
        const float *fb = fvel_b[c];
        const float sym = mult[c];

        for (int z = 0; z < NZ; z++) {
            int zm = wrap_idx(z - 1, NZ);
            int zp = wrap_idx(z + 1, NZ);
            for (int y = 0; y < NY; y++) {
                int ym = (g->bc == BcMode::Periodic3D) ? wrap_idx(y - 1, NY) : clamp_idx(y - 1, NY);
                int yp = (g->bc == BcMode::Periodic3D) ? wrap_idx(y + 1, NY) : clamp_idx(y + 1, NY);
                float scale_y = (g->bc == BcMode::ChannelXZPeriodicWallY && (y == 0 || y == NY - 1)) ? inv_dx : inv_2dx;
                int row = (z * NY + y) * NX;

                for (int x = 0; x < NX; x++) {
                    int xl = (x == 0) ? (NX - 1) : (x - 1);
                    int xr = (x == NX - 1) ? 0 : (x + 1);
                    int id = row + x;

                    float hat_s = 0.0f;
                    if (c == 0) hat_s = (g->u_filt[row + xr] - g->u_filt[row + xl]) * inv_2dx;
                    else if (c == 1) hat_s = (g->v_filt[(z * NY + yp) * NX + x] - g->v_filt[(z * NY + ym) * NX + x]) * scale_y;
                    else if (c == 2) hat_s = (g->w_filt[(zp * NY + y) * NX + x] - g->w_filt[(zm * NY + y) * NX + x]) * inv_2dx;
                    else if (c == 3) hat_s = 0.5f * ((g->u_filt[(z * NY + yp) * NX + x] - g->u_filt[(z * NY + ym) * NX + x]) * scale_y + (g->v_filt[row + xr] - g->v_filt[row + xl]) * inv_2dx);
                    else if (c == 4) hat_s = 0.5f * ((g->u_filt[(zp * NY + y) * NX + x] - g->u_filt[(zm * NY + y) * NX + x]) * inv_2dx + (g->w_filt[row + xr] - g->w_filt[row + xl]) * inv_2dx);
                    else hat_s = 0.5f * ((g->v_filt[(zp * NY + y) * NX + x] - g->v_filt[(zm * NY + y) * NX + x]) * inv_2dx + (g->w_filt[(z * NY + yp) * NX + x] - g->w_filt[(z * NY + ym) * NX + x]) * scale_y);

                    float l_ij = g->buf_c[id] - fa[id] * fb[id];
                    float m_ij = 2.0f * (delta2 * g->buf_b[id] - delta_hat2 * g->div[id] * hat_s);

                    num_lm[id] += sym * l_ij * m_ij;
                    den_mm[id] += sym * m_ij * m_ij;
                }
            }
        }
    }
}

SgsSummary update_dynamic_germano_lilly(LesGrid3D *g) {
    compute_strain_tensor(
        g->u, g->v, g->w,
        g->s11, g->s22, g->s33, g->s12, g->s13, g->s23,
        g->strain_norm, g->bc
    );

    // Temporarily store <L_ij M_ij> in w_tmp (after computing, we test-filter for local spatial averaging)
    // Wait: compute_leonard_and_m_terms uses u_tmp, v_tmp, buf_a, buf_b, buf_c, buf_d, div.
    // Use g->cs2 for num_lm and g->nu_t for den_mm temporarily, then filter both into w_tmp / buf_b!
    compute_leonard_and_m_terms(g, g->cs2, g->nu_t);

    // Locally average numerator and denominator over test-filter box for numerical stability
    box_test_filter_3d(g->cs2, g->u_tmp, g->buf_a, g->bc);
    box_test_filter_3d(g->nu_t, g->v_tmp, g->buf_a, g->bc);

    const float delta2 = DX * DX;
    double sum_s = 0.0;
    double sum_cs = 0.0;
    double sum_diss = 0.0;
    float max_nut = 0.0f;

    for (int i = 0; i < NCELLS; i++) {
        float num = g->u_tmp[i];
        float den = g->v_tmp[i];
        // Lilly least-squares Cs^2 with backscatter clipping [0, 0.06]
        float cs2_loc = (den > 1e-9f && num > 0.0f) ? (num / den) : 0.0f;
        if (cs2_loc < 0.0f) cs2_loc = 0.0f;
        if (cs2_loc > 0.06f) cs2_loc = 0.06f;

        float fd = g->wall_damp[i];
        float cs2_damped = cs2_loc * fd * fd;
        float s = g->buf_d[i]; // saved strain_norm
        float nut = cs2_damped * delta2 * s;

        g->cs2[i] = cs2_damped;
        g->nu_t[i] = nut;

        sum_s += double(s);
        sum_cs += sqrt(double(cs2_damped));
        sum_diss += double(nut) * double(s) * double(s);
        if (nut > max_nut) max_nut = nut;

        g->regime_tag[i] = (cs2_damped > 0.025f && s > 0.8f) ? int8_t(2)
                         : ((s > 0.35f) ? int8_t(1)
                         : ((s < 0.05f) ? int8_t(-1) : int8_t(0)));
    }

    return SgsSummary{
        static_cast<float>(sum_s / double(NCELLS)),
        max_nut,
        static_cast<float>(sum_cs / double(NCELLS)),
        static_cast<float>(sum_diss / double(NCELLS)),
    };
}

} // namespace les
