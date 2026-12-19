#include "sde.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace {

constexpr double kTwoPi = 6.28318530717958647692;

inline double next_open01(uint64_t &st) {
    uint64_t r = glorp_splitmix64(&st) >> 11;
    return (static_cast<double>(r) + 0.5) * (1.0 / 9007199254740992.0);
}

inline void box_muller_pair(uint64_t &st, double &z0, double &z1) {
    double u1 = next_open01(st);
    double u2 = next_open01(st);
    double rad = sqrt(-2.0 * log(u1));
    double ang = kTwoPi * u2;
    z0 = rad * cos(ang);
    z1 = rad * sin(ang);
}

double reduce_sum_rec(const double *arr, int idx, int n, double acc) {
    if (idx >= n) {
        return acc;
    }
    double next_acc = acc + arr[idx];
    __attribute__((musttail)) return reduce_sum_rec(arr, idx + 1, n, next_acc);
}

} // namespace

double sde_reduce_sum_tail(const double *arr, int n) {
    return reduce_sum_rec(arr, 0, n, 0.0);
}

SdeStats run_coupled_heston_milstein(
    double *out_milstein,
    double *out_euler,
    int n_paths,
    int n_steps,
    uint64_t seed
) {
    const double dt = 1.0 / static_cast<double>(n_steps);
    const double sqrt_dt = sqrt(dt);
    const double mu = 0.08;
    const double kappa = 2.4;
    const double theta = 0.09;
    const double xi = 0.35;
    const double rho = -0.55;
    const double rho_perp = sqrt(1.0 - rho * rho);

    const v128_t v_dt = wasm_f64x2_splat(dt);
    const v128_t v_half = wasm_f64x2_splat(0.5);
    const v128_t v_mu_dt = wasm_f64x2_splat(mu * dt);
    const v128_t v_mask = wasm_i64x2_splat(-1LL);

    double strong_l1 = 0.0;
    uint32_t above_thresh = 0;

    for (int p = 0; p < n_paths; p += 2) {
        uint64_t st0 = seed ^ (static_cast<uint64_t>(p + 1) * 0x9e3779b97f4a7c15ULL);
        uint64_t st1 = seed ^ (static_cast<uint64_t>(p + 2) * 0xbf58476d1ce4e5b9ULL);

        v128_t s_mil = wasm_f64x2_splat(100.0);
        v128_t s_eul = wasm_f64x2_splat(100.0);
        double v_m0 = theta, v_m1 = theta;
        double v_e0 = theta, v_e1 = theta;

        for (int step = 0; step < n_steps; ++step) {
            double z1a, z2a, z1b, z2b;
            box_muller_pair(st0, z1a, z2a);
            box_muller_pair(st1, z1b, z2b);

            double dw1_0 = sqrt_dt * z1a;
            double dw2_0 = sqrt_dt * (rho * z1a + rho_perp * z2a);
            double dw1_1 = sqrt_dt * z1b;
            double dw2_1 = sqrt_dt * (rho * z1b + rho_perp * z2b);

            double sv_m0 = sqrt(v_m0 > 1e-6 ? v_m0 : 1e-6);
            double sv_m1 = sqrt(v_m1 > 1e-6 ? v_m1 : 1e-6);
            double sv_e0 = sqrt(v_e0 > 1e-6 ? v_e0 : 1e-6);
            double sv_e1 = sqrt(v_e1 > 1e-6 ? v_e1 : 1e-6);

            v128_t v_dw1 = wasm_f64x2_make(dw1_0, dw1_1);
            v128_t v_sv_m = wasm_f64x2_make(sv_m0, sv_m1);
            v128_t v_sv_e = wasm_f64x2_make(sv_e0, sv_e1);

            // Milstein asset update: S * (1 + mu*dt + sqrt(v)*dW1 + 0.5*v*(dW1^2 - dt))
            v128_t dw1_sq_m_dt = wasm_f64x2_sub(wasm_f64x2_mul(v_dw1, v_dw1), v_dt);
            v128_t v_var_m = wasm_f64x2_mul(v_sv_m, v_sv_m);
            v128_t mil_corr = wasm_f64x2_mul(v_half, wasm_f64x2_mul(v_var_m, dw1_sq_m_dt));
            v128_t mil_incr = wasm_f64x2_add(
                v_mu_dt,
                wasm_f64x2_relaxed_madd(v_sv_m, v_dw1, mil_corr)
            );
            s_mil = wasm_f64x2_relaxed_madd(
                wasm_i64x2_relaxed_laneselect(s_mil, wasm_f64x2_splat(0.0), v_mask),
                mil_incr,
                s_mil
            );

            // Euler-Maruyama asset update for paired strong-error comparison
            v128_t eul_incr = wasm_f64x2_relaxed_madd(v_sv_e, v_dw1, v_mu_dt);
            s_eul = wasm_f64x2_relaxed_madd(s_eul, eul_incr, s_eul);

            // CIR variance Milstein & Euler updates (full truncation reflection)
            v_m0 = fabs(v_m0 + kappa * (theta - v_m0) * dt + xi * sv_m0 * dw2_0 + 0.25 * xi * xi * (dw2_0 * dw2_0 - dt));
            v_m1 = fabs(v_m1 + kappa * (theta - v_m1) * dt + xi * sv_m1 * dw2_1 + 0.25 * xi * xi * (dw2_1 * dw2_1 - dt));
            v_e0 = fabs(v_e0 + kappa * (theta - v_e0) * dt + xi * sv_e0 * dw2_0);
            v_e1 = fabs(v_e1 + kappa * (theta - v_e1) * dt + xi * sv_e1 * dw2_1);
        }

        double sm0 = wasm_f64x2_extract_lane(s_mil, 0);
        double sm1 = wasm_f64x2_extract_lane(s_mil, 1);
        double se0 = wasm_f64x2_extract_lane(s_eul, 0);
        double se1 = wasm_f64x2_extract_lane(s_eul, 1);

        out_milstein[p] = sm0;
        out_milstein[p + 1] = sm1;
        out_euler[p] = se0;
        out_euler[p + 1] = se1;

        strong_l1 += fabs(sm0 - se0) + fabs(sm1 - se1);
        if (sm0 > 110.0) ++above_thresh;
        if (sm1 > 110.0) ++above_thresh;
    }

    double inv_n = 1.0 / static_cast<double>(n_paths);
    double mean = sde_reduce_sum_tail(out_milstein, n_paths) * inv_n;

    double m2 = 0.0;
    double m3 = 0.0;
    for (int i = 0; i < n_paths; ++i) {
        double d = out_milstein[i] - mean;
        double d2 = d * d;
        m2 += d2;
        m3 += d2 * d;
    }
    double var = m2 * inv_n;
    double sd = sqrt(var > 1e-12 ? var : 1e-12);
    double skew = (m3 * inv_n) / (sd * sd * sd);

    return SdeStats{mean, var, skew, strong_l1 * inv_n, above_thresh};
}

SdeStats run_langevin_double_well(
    double *out_x,
    int n_paths,
    int n_steps,
    uint64_t seed
) {
    // Overdamped Langevin in bistable potential V(x) = 0.25*(x^2 - 1)^2
    // with multiplicative diffusivity sigma(x) = s0 * (1 + 0.35 * x^2 / (1 + x^2))
    const double dt = 0.025;
    const double sqrt_dt = sqrt(dt);
    const double s0 = 0.62;
    uint32_t crossings = 0;

    for (int p = 0; p < n_paths; p += 2) {
        uint64_t st = seed ^ (static_cast<uint64_t>(p + 17) * 0x94d049bb133111ebULL);
        double x0 = -1.0;
        double x1 = -1.0;
        bool crossed0 = false;
        bool crossed1 = false;

        for (int step = 0; step < n_steps; ++step) {
            double z0, z1;
            box_muller_pair(st, z0, z1);
            double dw0 = sqrt_dt * z0;
            double dw1 = sqrt_dt * z1;

            auto step_one = [&](double x, double dw) -> double {
                double x2 = x * x;
                double drift = x - x * x2; // -V'(x)
                double denom = 1.0 + x2;
                double sig = s0 * (1.0 + 0.35 * (x2 / denom));
                double dsig_dx = s0 * (0.70 * x / (denom * denom));
                return x + drift * dt + sig * dw + 0.5 * sig * dsig_dx * (dw * dw - dt);
            };

            x0 = step_one(x0, dw0);
            x1 = step_one(x1, dw1);
            if (x0 > 0.5) crossed0 = true;
            if (x1 > 0.5) crossed1 = true;
        }
        out_x[p] = x0;
        out_x[p + 1] = x1;
        if (crossed0) ++crossings;
        if (crossed1) ++crossings;
    }

    double inv_n = 1.0 / static_cast<double>(n_paths);
    double mean = sde_reduce_sum_tail(out_x, n_paths) * inv_n;
    double m2 = 0.0;
    for (int i = 0; i < n_paths; ++i) {
        double d = out_x[i] - mean;
        m2 += d * d;
    }
    return SdeStats{mean, m2 * inv_n, 0.0, 0.0, crossings};
}
