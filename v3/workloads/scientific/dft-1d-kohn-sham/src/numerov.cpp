#include "ks_dft.hpp"

void ks_init_grid(RadialGrid *grid, double Z) {
    double r_min = 1.0e-4 / Z;
    double r_max = 36.0;
    double dx = log(r_max / r_min) / (double)(KS_NGRID - 1);
    grid->dx = dx;
    grid->h2 = (dx * dx) / 12.0;

    for (int32_t i = 0; i < KS_NGRID; i++) {
        double ri = r_min * exp((double)i * dx);
        grid->r[i] = ri;
        grid->r2[i] = ri * ri;
        grid->sqrt_r[i] = sqrt(ri);
    }
}

static int32_t integrate_outward_inward(const RadialGrid *grid, const double *v_eff,
                                        int32_t l_qn, double E,
                                        double *u, double *k2,
                                        double *out_de, double *out_nodes_tp) {
    const int32_t N = KS_NGRID;
    const double ll = (double)l_qn + 0.5;
    const double ll2 = ll * ll;
    const double h2 = grid->h2;
    const double dx = grid->dx;

    // Evaluate k2[i] = (l + 0.5)^2 + 2 * r_i^2 * (V_eff(r_i) - E) using SIMD128
    v128_t vll2 = wasm_f64x2_splat(ll2);
    v128_t v2E  = wasm_f64x2_splat(2.0 * E);
    v128_t v2   = wasm_f64x2_splat(2.0);
    for (int32_t i = 0; i < N; i += 2) {
        v128_t vr2 = wasm_v128_load(&grid->r2[i]);
        v128_t vv  = wasm_v128_load(&v_eff[i]);
        v128_t term = wasm_f64x2_sub(wasm_f64x2_mul(v2, vv), v2E);
        v128_t vk2  = wasm_f64x2_add(vll2, wasm_f64x2_mul(vr2, term));
        wasm_v128_store(&k2[i], vk2);
    }

    // Find outermost classical turning point where k2 changes from <= 0 to > 0
    int32_t tp = N / 2;
    for (int32_t i = 10; i < N - 12; i++) {
        if (k2[i - 1] <= 0.0 && k2[i] > 0.0) {
            tp = i;
        }
    }
    if (tp < 12) tp = 12;
    if (tp > N - 20) tp = N - 20;

    // Outward Numerov integration from r[0] to tp + 1
    u[0] = pow(grid->r[0], ll);
    u[1] = pow(grid->r[1], ll);
    for (int32_t i = 1; i <= tp; i++) {
        double f0 = 1.0 - h2 * k2[i - 1];
        double f1 = 2.0 * (1.0 + 5.0 * h2 * k2[i]);
        double f2 = 1.0 - h2 * k2[i + 1];
        if (fabs(f2) < 1e-12) f2 = (f2 >= 0.0) ? 1e-12 : -1e-12;
        u[i + 1] = (f1 * u[i] - f0 * u[i - 1]) / f2;

        // Rescale to prevent overflow during shooting
        if (fabs(u[i + 1]) > 1e10) {
            double sc = 1e-10;
            for (int32_t j = 0; j <= i + 1; j++) u[j] *= sc;
        }
    }

    double u_tp_out = u[tp];
    double u_tp_out_p = u[tp + 1];
    double u_tp_out_m = u[tp - 1];

    // Inward Numerov integration from N-1 down to tp - 1 using asymptotic decay
    double kappa = sqrt(fabs(E) > 1e-10 ? 2.0 * fabs(E) : 1e-10);
    double u_in_p1 = 1e-12;
    double arg = kappa * (grid->r[N - 2] - grid->r[N - 1]);
    double u_in_0 = u_in_p1 * sqrt(grid->r[N - 2] / grid->r[N - 1]) * exp(-arg);
    if (u_in_0 > 1e6) u_in_0 = 1e6;

    double u_in_buf[KS_NGRID];
    u_in_buf[N - 1] = u_in_p1;
    u_in_buf[N - 2] = u_in_0;

    for (int32_t i = N - 2; i >= tp; i--) {
        double fp = 1.0 - h2 * k2[i + 1];
        double f1 = 2.0 * (1.0 + 5.0 * h2 * k2[i]);
        double fm = 1.0 - h2 * k2[i - 1];
        if (fabs(fm) < 1e-12) fm = (fm >= 0.0) ? 1e-12 : -1e-12;
        u_in_buf[i - 1] = (f1 * u_in_buf[i] - fp * u_in_buf[i + 1]) / fm;

        if (fabs(u_in_buf[i - 1]) > 1e10) {
            double sc = 1e-10;
            for (int32_t j = i - 1; j < N; j++) u_in_buf[j] *= sc;
        }
    }

    // Match inward branch to outward branch at turning point tp
    double scale = (fabs(u_in_buf[tp]) > 1e-30) ? (u_tp_out / u_in_buf[tp]) : 1.0;
    for (int32_t i = tp + 1; i < N; i++) {
        u[i] = u_in_buf[i] * scale;
    }

    // Count nodes using Wasm 3.0 branch-hinted WAT helper (on outward + inward stitched u)
    int32_t info = ks_count_nodes_hinted(u, k2, N);
    int32_t nodes = (info >> 16) & 0xFFFF;
    if (out_nodes_tp) *out_nodes_tp = (double)tp;

    // Normalize u so integral r^2 * u^2 dx = 1
    double norm2 = 0.0;
    for (int32_t i = 0; i < N; i++) {
        double w = (i == 0 || i == N - 1) ? 0.5 : 1.0;
        norm2 += w * grid->r2[i] * u[i] * u[i] * dx;
    }
    double inv_norm = (norm2 > 1e-30) ? (1.0 / sqrt(norm2)) : 1.0;
    for (int32_t i = 0; i < N; i++) u[i] *= inv_norm;

    // Cooley / Numerov perturbation estimate for dE from derivative discontinuity at tp
    double y_out_m = u_tp_out_m * inv_norm * (1.0 - h2 * k2[tp - 1]);
    double y_tp    = u_tp_out   * inv_norm * (1.0 - h2 * k2[tp]);
    double y_out_p = u_tp_out_p * inv_norm * (1.0 - h2 * k2[tp + 1]);
    double y_in_m  = u_in_buf[tp - 1] * scale * inv_norm * (1.0 - h2 * k2[tp - 1]);
    double y_in_p  = u_in_buf[tp + 1] * scale * inv_norm * (1.0 - h2 * k2[tp + 1]);

    // Numerov second-difference mismatch
    double d_out = (y_out_p - 2.0 * y_tp + y_out_m) / (dx * dx) - k2[tp] * (u_tp_out * inv_norm);
    double d_in  = (y_in_p  - 2.0 * y_tp + y_in_m)  / (dx * dx) - k2[tp] * (u_tp_out * inv_norm);
    (void)d_out;
    (void)d_in;

    double slope_diff = ((u_tp_out_p - u_tp_out_m) - (u_in_buf[tp + 1] - u_in_buf[tp - 1]) * scale) * inv_norm / (2.0 * dx);
    double u_tp_norm = u_tp_out * inv_norm;
    *out_de = -0.5 * u_tp_norm * slope_diff;
    return nodes;
}

__attribute__((noinline))
static double numerov_shoot_tail(const RadialGrid *grid, const double *v_eff,
                                 int32_t target_nodes, int32_t l_qn,
                                 double e_lo, double e_hi, double e_cur,
                                 double *u_out, double *k2_buf,
                                 int32_t iter, int32_t max_iters) {
    double dE = 0.0, tp_d = 0.0;
    int32_t nodes = integrate_outward_inward(grid, v_eff, l_qn, e_cur, u_out, k2_buf, &dE, &tp_d);

    if (iter >= max_iters || (e_hi - e_lo) < 1e-11 * (1.0 + fabs(e_cur))) {
        return e_cur;
    }

    if (nodes > target_nodes) {
        // Energy too high -> decrease e_hi
        if (e_cur < e_hi) e_hi = e_cur;
        double e_next = 0.5 * (e_lo + e_hi);
        __attribute__((musttail)) return numerov_shoot_tail(
            grid, v_eff, target_nodes, l_qn, e_lo, e_hi, e_next, u_out, k2_buf, iter + 1, max_iters);
    } else if (nodes < target_nodes) {
        // Energy too low -> increase e_lo
        if (e_cur > e_lo) e_lo = e_cur;
        double e_next = 0.5 * (e_lo + e_hi);
        __attribute__((musttail)) return numerov_shoot_tail(
            grid, v_eff, target_nodes, l_qn, e_lo, e_hi, e_next, u_out, k2_buf, iter + 1, max_iters);
    } else {
        // Exact node count! Try Numerov perturbation step if inside bracket, else bisect
        if (fabs(dE) < 1e-11 * (1.0 + fabs(e_cur))) {
            return e_cur;
        }
        // Check sign of mismatch via tiny step or dE
        double e_try = e_cur + dE;
        double e_next;
        if (e_try > e_lo && e_try < e_hi) {
            e_next = e_try;
        } else {
            e_next = 0.5 * (e_lo + e_hi);
        }
        if (dE > 0.0 && e_cur > e_lo) e_lo = e_cur;
        if (dE < 0.0 && e_cur < e_hi) e_hi = e_cur;
        __attribute__((musttail)) return numerov_shoot_tail(
            grid, v_eff, target_nodes, l_qn, e_lo, e_hi, e_next, u_out, k2_buf, iter + 1, max_iters);
    }
}

double numerov_solve_orbital(const RadialGrid *grid, const double *v_eff,
                             int32_t n_qn, int32_t l_qn, double Z,
                             double *u_out, double *k2_buf, double e_hint) {
    int32_t target_nodes = n_qn - l_qn - 1;
    double e_lo = -0.55 * (Z * Z) / (double)(n_qn * n_qn) - 2.0;
    double e_hi = -1.0e-5;
    double e_start = (e_hint < e_hi && e_hint > e_lo) ? e_hint : 0.5 * (e_lo + e_hi);

    // Bracket refinement before main shooting if e_start is outside node bracket
    double e_final = numerov_shoot_tail(grid, v_eff, target_nodes, l_qn,
                                        e_lo, e_hi, e_start, u_out, k2_buf, 0, 72);
    // Final pass to guarantee u_out matches e_final
    double dE = 0.0, tp_d = 0.0;
    integrate_outward_inward(grid, v_eff, l_qn, e_final, u_out, k2_buf, &dE, &tp_d);
    return e_final;
}
