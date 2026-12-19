module mps_poisson;

import mps_types;

nothrow @nogc:

extern(C) {
    float simd_dot_relaxed(const float* a, const float* b, uint count);
    void simd_axpy_relaxed(float* y, const float* x, float alpha, uint count);
    void simd_xpay_relaxed(float* p, const float* z, float beta, uint count);
    float simd_fabsf(float x);
    int mps_bh_is_dirichlet(ubyte ptype, ubyte is_surf);
}

private void applyPoissonOperator(const MpsState* s, const float* x, float* y, float lap_coef) {
    uint n = s.count;
    for (uint i = 0; i < n; i++) {
        if (mps_bh_is_dirichlet(cast(ubyte)s.ptype[i], s.is_surface[i]) != 0) {
            y[i] = x[i];
            continue;
        }
        float xi = x[i];
        float sum = 0.0f;
        float diag_w = 0.0f;
        uint base = i * MAX_NBRS_PER_P;
        uint cnt = s.nbr_cnt[i];
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            float wl = s.nbr_w_lap[base + k];
            diag_w += wl;
            if (mps_bh_is_dirichlet(cast(ubyte)s.ptype[j], s.is_surface[j]) == 0) {
                sum -= lap_coef * wl * x[j];
            }
        }
        // Symmetric positive definite shifted diagonal (weak compressibility regularization)
        y[i] = (lap_coef * diag_w + 1e-3f) * xi + sum;
    }
}

void solvePressurePoissonCG(MpsState* s) {
    uint n = s.count;
    float dt = s.dt;
    float lap_coef = 4.0f / (s.lambda_lap * s.n0);
    float src_scale = RHO0 / (dt * dt * s.n0);
    float div_scale = (GAMMA_DIV * RHO0) / (dt * s.n0);

    // 1. Assemble RHS and diagonal preconditioner
    for (uint i = 0; i < n; i++) {
        if (mps_bh_is_dirichlet(cast(ubyte)s.ptype[i], s.is_surface[i]) != 0) {
            s.rhs[i] = 0.0f;
            s.press[i] = 0.0f;
            s.diag[i] = 1.0f;
            continue;
        }
        uint base = i * MAX_NBRS_PER_P;
        uint cnt = s.nbr_cnt[i];
        float diag_w = 0.0f;
        float div = 0.0f;
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            float wl = s.nbr_w_lap[base + k];
            float wn = s.nbr_w_num[base + k];
            float r2 = s.nbr_r2[base + k];
            diag_w += wl;
            if (wn > 0.0f) {
                float dx = s.px_star[j] - s.px_star[i];
                float dy = s.py_star[j] - s.py_star[i];
                float dvx = s.vx_star[j] - s.vx_star[i];
                float dvy = s.vy_star[j] - s.vy_star[i];
                div += 2.0f * (dvx * dx + dvy * dy) * wn / r2;
            }
        }
        s.diag[i] = 1.0f / (lap_coef * diag_w + 1e-3f);
        s.rhs[i] = -src_scale * (s.n_star[i] - s.n0) - div_scale * div;
        if (s.press[i] < 0.0f) s.press[i] = 0.0f;
    }

    // 2. CG initial residual r = rhs - A * p
    applyPoissonOperator(s, s.press.ptr, s.cg_ap.ptr, lap_coef);
    for (uint i = 0; i < n; i++) {
        float r = s.rhs[i] - s.cg_ap[i];
        s.cg_r[i] = r;
        float z = r * s.diag[i];
        s.cg_z[i] = z;
        s.cg_p[i] = z;
    }

    float rz_old = simd_dot_relaxed(s.cg_r.ptr, s.cg_z.ptr, n);
    if (rz_old < 1e-12f) return;

    // 3. Preconditioned Conjugate Gradient iterations
    for (uint it = 0; it < 28; it++) {
        applyPoissonOperator(s, s.cg_p.ptr, s.cg_ap.ptr, lap_coef);
        float pAp = simd_dot_relaxed(s.cg_p.ptr, s.cg_ap.ptr, n);
        if (pAp <= 1e-14f) break;

        float alpha = rz_old / pAp;
        simd_axpy_relaxed(s.press.ptr, s.cg_p.ptr, alpha, n);
        simd_axpy_relaxed(s.cg_r.ptr, s.cg_ap.ptr, -alpha, n);

        for (uint i = 0; i < n; i++) {
            s.cg_z[i] = s.cg_r[i] * s.diag[i];
        }
        float rz_new = simd_dot_relaxed(s.cg_r.ptr, s.cg_z.ptr, n);
        s.total_cg_iters++;
        if (rz_new < 1e-6f) break;

        float beta = rz_new / rz_old;
        simd_xpay_relaxed(s.cg_p.ptr, s.cg_z.ptr, beta, n);
        rz_old = rz_new;
    }

    // Clamp non-physical negative tension pressures on free surface
    for (uint i = 0; i < n; i++) {
        if (s.press[i] < 0.0f) s.press[i] = 0.0f;
        if (s.ptype[i] == PT_HULL && s.press[i] > s.peak_hull_p) {
            s.peak_hull_p = s.press[i];
        }
    }
}

void pressureCorrectionStep(MpsState* s) {
    float dt = s.dt;
    float grad_coef = 2.0f / (RHO0 * s.n0);

    for (uint i = 0; i < s.fluid_end; i++) {
        uint base = i * MAX_NBRS_PER_P;
        uint cnt = s.nbr_cnt[i];
        float p_min = s.press[i];
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            if (s.nbr_w_num[base + k] > 0.0f && s.press[j] < p_min) {
                p_min = s.press[j];
            }
        }

        float gx = 0.0f;
        float gy = 0.0f;
        for (uint k = 0; k < cnt; k++) {
            uint j = s.nbr_idx[base + k];
            float wn = s.nbr_w_num[base + k];
            if (wn <= 0.0f) continue;
            float r2 = s.nbr_r2[base + k];
            float dx = s.px_star[j] - s.px_star[i];
            float dy = s.py_star[j] - s.py_star[i];
            float dp = (s.press[j] - p_min) * wn / r2;
            gx += dp * dx;
            gy += dp * dy;
        }
        float dvx = -dt * grad_coef * gx;
        float dvy = -dt * grad_coef * gy;
        s.vx[i] = s.vx_star[i] + dvx;
        s.vy[i] = s.vy_star[i] + dvy;
        s.px[i] = s.px_star[i] + dt * dvx;
        s.py[i] = s.py_star[i] + dt * dvy;

        // Soft floor/wall containment clamp for robustness
        if (s.px[i] < 0.015f) { s.px[i] = 0.015f; if (s.vx[i] < 0.0f) s.vx[i] *= -0.3f; }
        if (s.px[i] > 0.985f) { s.px[i] = 0.985f; if (s.vx[i] > 0.0f) s.vx[i] *= -0.3f; }
        if (s.py[i] < 0.015f) { s.py[i] = 0.015f; if (s.vy[i] < 0.0f) s.vy[i] *= -0.3f; }
    }

    // Update hull coordinates
    for (uint i = s.hull_start; i < s.hull_end; i++) {
        s.px[i] = s.px_star[i];
        s.py[i] = s.py_star[i];
    }
}
