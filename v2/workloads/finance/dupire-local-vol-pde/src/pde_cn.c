#include "surface.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

PdeWorkspace pde_workspace_alloc(size_t nx, size_t nt) {
    PdeWorkspace ws;
    __builtin_memset(&ws, 0, sizeof(ws));
    ws.nx = nx;
    ws.nt = nt;
    ws.x_grid      = (double *)glorp_malloc(nx * sizeof(double));
    ws.s_grid      = (double *)glorp_malloc(nx * sizeof(double));
    ws.v_cur       = (double *)glorp_malloc(nx * sizeof(double));
    ws.v_next      = (double *)glorp_malloc(nx * sizeof(double));
    ws.rhs         = (double *)glorp_malloc(nx * sizeof(double));
    ws.tri_a       = (double *)glorp_malloc(nx * sizeof(double));
    ws.tri_b       = (double *)glorp_malloc(nx * sizeof(double));
    ws.tri_c       = (double *)glorp_malloc(nx * sizeof(double));
    ws.tri_c_prime = (double *)glorp_malloc(nx * sizeof(double));
    ws.tri_d_prime = (double *)glorp_malloc(nx * sizeof(double));
    ws.alpha       = (double *)glorp_malloc(nx * sizeof(double));
    ws.beta        = (double *)glorp_malloc(nx * sizeof(double));
    ws.gamma_coef  = (double *)glorp_malloc(nx * sizeof(double));
    ws.intrinsic   = (double *)glorp_malloc(nx * sizeof(double));
    return ws;
}

static void init_grid_and_payoff(PdeWorkspace *ws, const SviSurfaceParams *surf, const ExoticSpec *spec) {
    const size_t nx = ws->nx;
    double x_min = log(0.28);
    double x_max = log(3.20);
    if (spec->kind == PAYOFF_UP_AND_OUT_CALL) {
        x_max = log(spec->barrier_high / surf->s0);
    } else if (spec->kind == PAYOFF_DOUBLE_NO_TOUCH) {
        x_min = log(spec->barrier_low / surf->s0);
        x_max = log(spec->barrier_high / surf->s0);
    }

    ws->x_min = x_min;
    ws->x_max = x_max;
    ws->dx = (x_max - x_min) / (double)(nx - 1u);

    for (size_t i = 0; i < nx; i++) {
        double x = x_min + (double)i * ws->dx;
        double s = surf->s0 * exp(x);
        ws->x_grid[i] = x;
        ws->s_grid[i] = s;

        double pay = 0.0;
        switch (spec->kind) {
        case PAYOFF_EURO_CALL:
            pay = (s > spec->strike) ? (s - spec->strike) : 0.0;
            break;
        case PAYOFF_EURO_PUT:
        case PAYOFF_AMER_PUT:
            pay = (spec->strike > s) ? (spec->strike - s) : 0.0;
            break;
        case PAYOFF_UP_AND_OUT_CALL:
            if (s >= spec->barrier_high - 1e-9) {
                pay = spec->rebate;
            } else {
                pay = (s > spec->strike) ? (s - spec->strike) : 0.0;
            }
            break;
        case PAYOFF_DOUBLE_NO_TOUCH:
            pay = (i == 0u || i == nx - 1u) ? 0.0 : 1.0;
            break;
        }
        ws->v_next[i] = pay;
        ws->intrinsic[i] = pay;
    }
}

static void thomas_solve(PdeWorkspace *ws, size_t n) {
    ws->tri_c_prime[0] = ws->tri_c[0] / ws->tri_b[0];
    ws->tri_d_prime[0] = ws->rhs[0] / ws->tri_b[0];

    for (size_t i = 1; i < n; i++) {
        double denom = ws->tri_b[i] - ws->tri_a[i] * ws->tri_c_prime[i - 1];
        double inv = 1.0 / denom;
        ws->tri_c_prime[i] = (i + 1 < n) ? (ws->tri_c[i] * inv) : 0.0;
        ws->tri_d_prime[i] = (ws->rhs[i] - ws->tri_a[i] * ws->tri_d_prime[i - 1]) * inv;
    }

    ws->v_cur[n - 1] = ws->tri_d_prime[n - 1];
    for (size_t ii = n - 1; ii > 0; ii--) {
        size_t i = ii - 1;
        ws->v_cur[i] = ws->tri_d_prime[i] - ws->tri_c_prime[i] * ws->v_cur[i + 1];
    }
}

static void pde_step(
    PdeWorkspace *ws,
    const SviSurfaceParams *surf,
    const ExoticSpec *spec,
    double t_mid,
    double tau_rem,
    double dt,
    double theta,
    int *arb_ok
) {
    const size_t nx = ws->nx;
    const double inv_dx = 1.0 / ws->dx;
    const double inv_dx2 = inv_dx * inv_dx;

    /* Evaluate Dupire local-vol spatial operator L at interior nodes 1..nx-2 */
    for (size_t i = 1; i < nx - 1; i++) {
        double loc_var = dupire_local_vol_sq(surf, ws->s_grid[i], t_mid, arb_ok);
        double mu = surf->r - surf->q - 0.5 * loc_var;
        ws->alpha[i]      = 0.5 * loc_var * inv_dx2 - 0.5 * mu * inv_dx;
        ws->beta[i]       = -(loc_var * inv_dx2 + surf->r);
        ws->gamma_coef[i] = 0.5 * loc_var * inv_dx2 + 0.5 * mu * inv_dx;
    }

    /* Assemble explicit RHS with SIMD128 f64x2 over even pairs of interior nodes */
    const double exp_coef = (1.0 - theta) * dt;
    const v128_t exp_v = wasm_f64x2_splat(exp_coef);
    size_t i = 1;
    for (; i + 1 < nx - 1; i += 2) {
        v128_t vm = wasm_f64x2_make(ws->v_next[i - 1], ws->v_next[i]);
        v128_t vc = wasm_v128_load(&ws->v_next[i]);
        v128_t vp = wasm_v128_load(&ws->v_next[i + 1]);

        v128_t al = wasm_v128_load(&ws->alpha[i]);
        v128_t be = wasm_v128_load(&ws->beta[i]);
        v128_t ga = wasm_v128_load(&ws->gamma_coef[i]);

        v128_t lu = wasm_f64x2_add(
            wasm_f64x2_add(wasm_f64x2_mul(al, vm), wasm_f64x2_mul(be, vc)),
            wasm_f64x2_mul(ga, vp)
        );
        v128_t r = wasm_f64x2_add(vc, wasm_f64x2_mul(exp_v, lu));
        wasm_v128_store(&ws->rhs[i], r);
    }
    for (; i < nx - 1; i++) {
        double lu = ws->alpha[i] * ws->v_next[i - 1] + ws->beta[i] * ws->v_next[i] + ws->gamma_coef[i] * ws->v_next[i + 1];
        ws->rhs[i] = ws->v_next[i] + exp_coef * lu;
    }

    /* Implicit LHS tridiagonal system (I - theta * dt * L) */
    const double imp_coef = theta * dt;
    for (size_t j = 1; j < nx - 1; j++) {
        ws->tri_a[j] = -imp_coef * ws->alpha[j];
        ws->tri_b[j] = 1.0 - imp_coef * ws->beta[j];
        ws->tri_c[j] = -imp_coef * ws->gamma_coef[j];
    }

    /* Boundary conditions at j = 0 and j = nx - 1 */
    double df_r = exp(-surf->r * tau_rem);
    double df_q = exp(-surf->q * tau_rem);
    switch (spec->kind) {
    case PAYOFF_EURO_CALL:
        ws->tri_a[0] = 0.0; ws->tri_b[0] = 1.0; ws->tri_c[0] = 0.0; ws->rhs[0] = 0.0;
        ws->tri_a[nx - 1] = 0.0; ws->tri_b[nx - 1] = 1.0; ws->tri_c[nx - 1] = 0.0;
        ws->rhs[nx - 1] = ws->s_grid[nx - 1] * df_q - spec->strike * df_r;
        break;
    case PAYOFF_EURO_PUT:
        ws->tri_a[0] = 0.0; ws->tri_b[0] = 1.0; ws->tri_c[0] = 0.0;
        ws->rhs[0] = spec->strike * df_r - ws->s_grid[0] * df_q;
        ws->tri_a[nx - 1] = 0.0; ws->tri_b[nx - 1] = 1.0; ws->tri_c[nx - 1] = 0.0; ws->rhs[nx - 1] = 0.0;
        break;
    case PAYOFF_AMER_PUT:
        ws->tri_a[0] = 0.0; ws->tri_b[0] = 1.0; ws->tri_c[0] = 0.0;
        ws->rhs[0] = spec->strike - ws->s_grid[0];
        ws->tri_a[nx - 1] = 0.0; ws->tri_b[nx - 1] = 1.0; ws->tri_c[nx - 1] = 0.0; ws->rhs[nx - 1] = 0.0;
        break;
    case PAYOFF_UP_AND_OUT_CALL:
        ws->tri_a[0] = 0.0; ws->tri_b[0] = 1.0; ws->tri_c[0] = 0.0; ws->rhs[0] = 0.0;
        ws->tri_a[nx - 1] = 0.0; ws->tri_b[nx - 1] = 1.0; ws->tri_c[nx - 1] = 0.0; ws->rhs[nx - 1] = spec->rebate * df_r;
        break;
    case PAYOFF_DOUBLE_NO_TOUCH:
        ws->tri_a[0] = 0.0; ws->tri_b[0] = 1.0; ws->tri_c[0] = 0.0; ws->rhs[0] = 0.0;
        ws->tri_a[nx - 1] = 0.0; ws->tri_b[nx - 1] = 1.0; ws->tri_c[nx - 1] = 0.0; ws->rhs[nx - 1] = 0.0;
        break;
    }

    thomas_solve(ws, nx);

    /* American early-exercise projection (Brennan-Schwartz operator splitting) */
    if (spec->kind == PAYOFF_AMER_PUT) {
        for (size_t j = 0; j < nx; j += 2) {
            v128_t vc = wasm_v128_load(&ws->v_cur[j]);
            v128_t vi = wasm_v128_load(&ws->intrinsic[j]);
            wasm_v128_store(&ws->v_cur[j], wasm_f64x2_max(vc, vi));
        }
    }

    __builtin_memcpy(ws->v_next, ws->v_cur, nx * sizeof(double));
}

PdeResult pde_solve_crank_nicolson(
    PdeWorkspace *ws,
    const SviSurfaceParams *surf,
    const ExoticSpec *spec
) {
    init_grid_and_payoff(ws, surf, spec);

    const size_t nt = ws->nt;
    const double dt = spec->maturity / (double)nt;
    int arb_ok = 1;

    double v_prev_spot = 0.0;
    /* Locate x = 0 (S = S0) index by linear interpolation */
    double pos = (0.0 - ws->x_min) / ws->dx;
    size_t idx0 = (size_t)pos;
    if (idx0 >= ws->nx - 2u) idx0 = ws->nx - 2u;
    double w_hi = pos - (double)idx0;
    double w_lo = 1.0 - w_hi;

    for (size_t step = 0; step < nt; step++) {
        if (step == nt - 1u) {
            v_prev_spot = w_lo * ws->v_next[idx0] + w_hi * ws->v_next[idx0 + 1u];
        }
        double t_end = spec->maturity - (double)step * dt;
        if (step < 2u) {
            /* Rannacher half-step implicit Euler smoothing to eliminate payoff-kink oscillations */
            double hdt = 0.5 * dt;
            pde_step(ws, surf, spec, t_end - 0.25 * dt, spec->maturity - (t_end - hdt), hdt, 1.0, &arb_ok);
            pde_step(ws, surf, spec, t_end - 0.75 * dt, spec->maturity - (t_end - dt), hdt, 1.0, &arb_ok);
        } else {
            pde_step(ws, surf, spec, t_end - 0.5 * dt, spec->maturity - (t_end - dt), dt, 0.5, &arb_ok);
        }
    }

    double price = w_lo * ws->v_cur[idx0] + w_hi * ws->v_cur[idx0 + 1u];
    double s_lo = ws->s_grid[idx0 - 1u];
    double s_mid = ws->s_grid[idx0];
    double s_hi = ws->s_grid[idx0 + 1u];
    double delta = (ws->v_cur[idx0 + 1u] - ws->v_cur[idx0 - 1u]) / (s_hi - s_lo);
    double d_up = (ws->v_cur[idx0 + 1u] - ws->v_cur[idx0]) / (s_hi - s_mid);
    double d_dn = (ws->v_cur[idx0] - ws->v_cur[idx0 - 1u]) / (s_mid - s_lo);
    double gamma = (d_up - d_dn) / (0.5 * (s_hi - s_lo));
    double theta = (v_prev_spot - price) / dt;

    PdeResult res;
    res.price = price;
    res.delta = delta;
    res.gamma = gamma;
    res.theta = theta;
    res.min_butterfly_ok = arb_ok;
    return res;
}
