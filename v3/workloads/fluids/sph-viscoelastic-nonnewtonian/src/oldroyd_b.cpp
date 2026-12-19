#include "visco_types.hpp"
#include <wasm_simd128.h>

static constexpr float kRho0 = 1120.0f;
static constexpr float kPartMass = 0.22f;
static constexpr float kRelaxTime = 0.14f;     // Oldroyd-B relaxation time lambda_p
static constexpr float kYieldTau0 = 18.0f;     // Herschel-Bulkley yield stress (Pa)
static constexpr float kConsistK  = 6.5f;      // Herschel-Bulkley consistency index
static constexpr float kPowerN    = 0.62f;     // Shear-thinning exponent (n < 1)
static constexpr float kPapaM     = 1.2f;      // Papanastasiou regularization parameter

static inline int32_t clamp_cell(int32_t c) {
    return c < 0 ? 0 : (c >= VP_HASH_N ? VP_HASH_N - 1 : c);
}

static inline int32_t hash_cell(int32_t cx, int32_t cy, int32_t cz) {
    return (cz * VP_HASH_N + cy) * VP_HASH_N + cx;
}

static void build_spatial_hash(ViscoSph &s) {
    for (int32_t c = 0; c < VP_HASH_TOTAL; c++) s.cell_head[c] = -1;
    float inv_h = 1.0f / VP_H;
    for (int32_t i = 0; i < s.count; i++) {
        int32_t cx = clamp_cell((int32_t)(s.px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s.py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s.pz[i] * inv_h));
        int32_t cell = hash_cell(cx, cy, cz);
        s.cell_next[i] = s.cell_head[cell];
        s.cell_head[cell] = i;
    }
}

/* Tail-recursive linked-list visitor computing SPH density + velocity gradient L = grad(v) */
static uint32_t visit_velgrad_tail(
    const ViscoSph &s, int32_t i, int32_t j,
    float spiky_grad, float poly6, float *grad_out, float *rho_acc, uint32_t visits
) {
    if (j < 0) return visits;
    float dx = s.px[i] - s.px[j];
    float dy = s.py[i] - s.py[j];
    float dz = s.pz[i] - s.pz[j];
    float r2 = dx * dx + dy * dy + dz * dz;
    if (r2 < VP_H2) {
        float q = VP_H2 - r2;
        *rho_acc += kPartMass * poly6 * q * q * q;
        if (j != i && r2 > 1e-9f) {
            float r = sqrtf(r2);
            float hr = VP_H - r;
            float wgrad = spiky_grad * hr * hr / r;
            float vol_j = kPartMass / (s.rho[j] > 500.0f ? s.rho[j] : kRho0);
            float dvx = s.vx[j] - s.vx[i];
            float dvy = s.vy[j] - s.vy[i];
            float dvz = s.vz[j] - s.vz[i];
            float gx = wgrad * dx * vol_j;
            float gy = wgrad * dy * vol_j;
            float gz = wgrad * dz * vol_j;

            grad_out[0] += dvx * gx; grad_out[1] += dvx * gy; grad_out[2] += dvx * gz;
            grad_out[3] += dvy * gx; grad_out[4] += dvy * gy; grad_out[5] += dvy * gz;
            grad_out[6] += dvz * gx; grad_out[7] += dvz * gy; grad_out[8] += dvz * gz;
        }
        visits++;
    }
    __attribute__((musttail)) return visit_velgrad_tail(
        s, i, s.cell_next[j], spiky_grad, poly6, grad_out, rho_acc, visits
    );
}

/* Tail-recursive linked-list visitor computing pressure + total stress divergence force */
static uint32_t visit_force_tail(
    const ViscoSph &s, int32_t i, int32_t j,
    float spiky_grad, float *fx, float *fy, float *fz, uint32_t visits
) {
    if (j < 0) return visits;
    if (j != i) {
        float dx = s.px[i] - s.px[j];
        float dy = s.py[i] - s.py[j];
        float dz = s.pz[i] - s.pz[j];
        float r2 = dx * dx + dy * dy + dz * dz;
        if (r2 < VP_H2 && r2 > 1e-9f) {
            float r = sqrtf(r2);
            float hr = VP_H - r;
            float wgrad = spiky_grad * hr * hr / r;
            float gx = wgrad * dx;
            float gy = wgrad * dy;
            float gz = wgrad * dz;

            float inv_ri2 = 1.0f / (s.rho[i] * s.rho[i]);
            float inv_rj2 = 1.0f / (s.rho[j] * s.rho[j]);

            // Symmetric SPH total stress tensor sigma = -p*I + tau + 2*eta_s*D
            const SymStress &ti = s.tau[i];
            const SymStress &tj = s.tau[j];
            float sxx = (-s.press[i] + ti.xx) * inv_ri2 + (-s.press[j] + tj.xx) * inv_rj2;
            float syy = (-s.press[i] + ti.yy) * inv_ri2 + (-s.press[j] + tj.yy) * inv_rj2;
            float szz = (-s.press[i] + ti.zz) * inv_ri2 + (-s.press[j] + tj.zz) * inv_rj2;
            float sxy = ti.xy * inv_ri2 + tj.xy * inv_rj2;
            float syz = ti.yz * inv_ri2 + tj.yz * inv_rj2;
            float sxz = ti.xz * inv_ri2 + tj.xz * inv_rj2;

            *fx += kPartMass * (sxx * gx + sxy * gy + sxz * gz);
            *fy += kPartMass * (sxy * gx + syy * gy + syz * gz);
            *fz += kPartMass * (sxz * gx + syz * gy + szz * gz);

            // Morris solvent viscous damping
            float visc = 0.5f * (s.eta_eff[i] + s.eta_eff[j]) * 0.002f;
            float fvisc = kPartMass * visc * (hr / VP_H) * inv_rj2 * kRho0;
            *fx += fvisc * (s.vx[j] - s.vx[i]);
            *fy += fvisc * (s.vy[j] - s.vy[i]);
            *fz += fvisc * (s.vz[j] - s.vz[i]);
            visits++;
        }
    }
    __attribute__((musttail)) return visit_force_tail(
        s, i, s.cell_next[j], spiky_grad, fx, fy, fz, visits
    );
}

/* Vectorized relaxed-SIMD integration step: y = y + dt * dy */
static void vec_integrate_relaxed(float *y, const float *dy, float dt, int32_t n) {
    v128_t vdt = wasm_f32x4_splat(dt);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vdy = wasm_v128_load(dy + i);
        wasm_v128_store(y + i, wasm_f32x4_relaxed_madd(vdt, vdy, vy));
    }
    for (; i < n; i++) y[i] += dt * dy[i];
}

void visco_step(ViscoSph &s, float dt, float omega_rod) {
    const int32_t n = s.count;
    const float poly6 = 315.0f / (64.0f * 3.14159265f * powf(VP_H, 9.0f));
    const float spiky_grad = -45.0f / (3.14159265f * powf(VP_H, 6.0f));
    const float inv_h = 1.0f / VP_H;

    build_spatial_hash(s);

    // 1. Density, Tait pressure, and renormalized velocity gradient L
    for (int32_t i = 0; i < n; i++) {
        float *g = &s.grad_v[i * 9];
        for (int k = 0; k < 9; k++) g[k] = 0.0f;
        float rho_acc = 0.0f;

        int32_t cx = clamp_cell((int32_t)(s.px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s.py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s.pz[i] * inv_h));

        for (int32_t oz = -1; oz <= 1; oz++) {
            int32_t nz = cz + oz;
            if (nz < 0 || nz >= VP_HASH_N) continue;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = cy + oy;
                if (ny < 0 || ny >= VP_HASH_N) continue;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = cx + ox;
                    if (nx < 0 || nx >= VP_HASH_N) continue;
                    s.tail_visits += visit_velgrad_tail(
                        s, i, s.cell_head[hash_cell(nx, ny, nz)],
                        spiky_grad, poly6, g, &rho_acc, 0
                    );
                }
            }
        }
        s.rho[i] = rho_acc > 0.72f * kRho0 ? rho_acc : 0.72f * kRho0;
        float ratio = s.rho[i] / kRho0;
        float p_tait = 220.0f * (ratio * ratio * ratio - 1.0f);
        s.press[i] = (p_tait > 0.0f ? p_tait : 0.0f) + 5.0f;
    }

    // 2. Herschel-Bulkley shear-thinning viscosity + thixotropy + Oldroyd-B stress update
    for (int32_t i = 0; i < n; i++) {
        const float *L = &s.grad_v[i * 9];
        // Symmetric rate-of-strain tensor D = 0.5 * (L + L^T)
        float dxx = L[0], dyy = L[4], dzz = L[8];
        float dxy = 0.5f * (L[1] + L[3]);
        float dyz = 0.5f * (L[5] + L[7]);
        float dxz = 0.5f * (L[2] + L[6]);

        float d_ddot = dxx * dxx + dyy * dyy + dzz * dzz + 2.0f * (dxy * dxy + dyz * dyz + dxz * dxz);
        float gamma_dot = sqrtf(2.0f * d_ddot + 1e-6f);

        // Moore-type thixotropic structure kinetics d(lambda)/dt = ka*(1-lambda) - kb*gamma_dot*lambda
        float lam = s.lambda_thix[i];
        float dlam = 0.85f * (1.0f - lam) - 0.12f * gamma_dot * lam;
        lam += dt * dlam;
        if (lam < 0.02f) lam = 0.02f;
        if (lam > 1.0f) lam = 1.0f;
        s.lambda_thix[i] = lam;

        // Herschel-Bulkley + Papanastasiou exponential yield-stress viscosity
        float tau_y = kYieldTau0 * (0.25f + 0.75f * lam);
        float papa = 1.0f - expf(-kPapaM * gamma_dot);
        float eta_hb = (tau_y / gamma_dot) * papa + kConsistK * powf(gamma_dot, kPowerN - 1.0f);
        if (eta_hb > 45.0f) eta_hb = 45.0f;
        s.eta_eff[i] = eta_hb;

        // Oldroyd-B upper-convected stress evolution with Wasm 3.0 exception guard
        SymStress t = s.tau[i];
        float tr_t = t.xx + t.yy + t.zz;
        int32_t exn_res = visco_guard_weissenberg(tr_t, gamma_dot);
        int32_t sub = (exn_res != 0) ? 2 : 1;
        if (exn_res != 0) s.wi_substeps++;

        float sub_dt = dt / (float)sub;
        float inv_lp = 1.0f / kRelaxTime;
        float two_eta_over_lp = (2.0f * eta_hb) * inv_lp;

        for (int32_t st = 0; st < sub; st++) {
            // L * tau + tau * L^T
            float c_xx = 2.0f * (L[0] * t.xx + L[1] * t.xy + L[2] * t.xz);
            float c_yy = 2.0f * (L[3] * t.xy + L[4] * t.yy + L[5] * t.yz);
            float c_zz = 2.0f * (L[6] * t.xz + L[7] * t.yz + L[8] * t.zz);
            float c_xy = (L[0] * t.xy + L[1] * t.yy + L[2] * t.yz) + (L[3] * t.xx + L[4] * t.xy + L[5] * t.xz);
            float c_yz = (L[3] * t.xz + L[4] * t.yz + L[5] * t.zz) + (L[6] * t.xy + L[7] * t.yy + L[8] * t.yz);
            float c_xz = (L[0] * t.xz + L[1] * t.yz + L[2] * t.zz) + (L[6] * t.xx + L[7] * t.xy + L[8] * t.xz);

            // Vectorized relaxed-SIMD update of [xx, yy, zz, xy]
            v128_t vt4 = wasm_f32x4_make(t.xx, t.yy, t.zz, t.xy);
            v128_t vc4 = wasm_f32x4_make(c_xx, c_yy, c_zz, c_xy);
            v128_t vd4 = wasm_f32x4_make(dxx, dyy, dzz, dxy);
            v128_t rhs4 = wasm_f32x4_sub(
                wasm_f32x4_relaxed_madd(wasm_f32x4_splat(two_eta_over_lp), vd4, vc4),
                wasm_f32x4_mul(wasm_f32x4_splat(inv_lp), vt4)
            );
            v128_t next4 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(sub_dt), rhs4, vt4);

            t.xx = wasm_f32x4_extract_lane(next4, 0);
            t.yy = wasm_f32x4_extract_lane(next4, 1);
            t.zz = wasm_f32x4_extract_lane(next4, 2);
            t.xy = wasm_f32x4_extract_lane(next4, 3);
            t.yz += sub_dt * (c_yz - inv_lp * t.yz + two_eta_over_lp * dyz);
            t.xz += sub_dt * (c_xz - inv_lp * t.xz + two_eta_over_lp * dxz);

            // Soft normal-stress bound for numerical stability
            float norm_cap = 260.0f;
            if (t.xx > norm_cap) t.xx = norm_cap; if (t.xx < -norm_cap) t.xx = -norm_cap;
            if (t.yy > norm_cap) t.yy = norm_cap; if (t.yy < -norm_cap) t.yy = -norm_cap;
            if (t.zz > norm_cap) t.zz = norm_cap; if (t.zz < -norm_cap) t.zz = -norm_cap;
        }
        s.tau[i] = t;

        float n1 = fabsf(t.xx - t.zz);
        if (n1 > s.max_n1_climb) s.max_n1_climb = n1;
    }

    // 3. Stress-divergence momentum forces + rotating Weissenberg shear rod coupling
    for (int32_t i = 0; i < n; i++) {
        float fx = 0.0f, fy = -9.81f * s.rho[i], fz = 0.0f;

        int32_t cx = clamp_cell((int32_t)(s.px[i] * inv_h));
        int32_t cy = clamp_cell((int32_t)(s.py[i] * inv_h));
        int32_t cz = clamp_cell((int32_t)(s.pz[i] * inv_h));

        for (int32_t oz = -1; oz <= 1; oz++) {
            int32_t nz = cz + oz;
            if (nz < 0 || nz >= VP_HASH_N) continue;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = cy + oy;
                if (ny < 0 || ny >= VP_HASH_N) continue;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = cx + ox;
                    if (nx < 0 || nx >= VP_HASH_N) continue;
                    s.tail_visits += visit_force_tail(
                        s, i, s.cell_head[hash_cell(nx, ny, nz)],
                        spiky_grad, &fx, &fy, &fz, 0
                    );
                }
            }
        }

        // Central rotating spindle driving Weissenberg rod-climbing azimuthal shear
        float rx = s.px[i] - 0.50f;
        float rz = s.pz[i] - 0.50f;
        float rad = sqrtf(rx * rx + rz * rz + 1e-6f);
        if (rad < 0.24f) {
            float v_tan = omega_rod * rad;
            float tx = -rz / rad;
            float tz = rx / rad;
            fx += 28.0f * s.rho[i] * (v_tan * tx - s.vx[i]);
            fz += 28.0f * s.rho[i] * (v_tan * tz - s.vz[i]);
        }

        float inv_r = 1.0f / s.rho[i];
        s.ax[i] = fx * inv_r;
        s.ay[i] = fy * inv_r;
        s.az[i] = fz * inv_r;
    }

    // 4. Advance velocities and positions with relaxed-SIMD
    vec_integrate_relaxed(s.vx, s.ax, dt, n);
    vec_integrate_relaxed(s.vy, s.ay, dt, n);
    vec_integrate_relaxed(s.vz, s.az, dt, n);
    vec_integrate_relaxed(s.px, s.vx, dt, n);
    vec_integrate_relaxed(s.py, s.vy, dt, n);
    vec_integrate_relaxed(s.pz, s.vz, dt, n);

    for (int32_t i = 0; i < n; i++) {
        if (s.px[i] < 0.06f) { s.px[i] = 0.06f; s.vx[i] *= -0.35f; }
        if (s.px[i] > 0.94f) { s.px[i] = 0.94f; s.vx[i] *= -0.35f; }
        if (s.py[i] < 0.06f) { s.py[i] = 0.06f; s.vy[i] *= -0.35f; }
        if (s.py[i] > 0.94f) { s.py[i] = 0.94f; s.vy[i] *= -0.35f; }
        if (s.pz[i] < 0.06f) { s.pz[i] = 0.06f; s.vz[i] *= -0.35f; }
        if (s.pz[i] > 0.94f) { s.pz[i] = 0.94f; s.vz[i] *= -0.35f; }
    }
}
