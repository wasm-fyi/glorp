#include "surface.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static uint64_t hash_workspace_and_result(uint64_t h, const PdeWorkspace *ws, const PdeResult *res) {
    int32_t q_grid[160];
    size_t n = ws->nx;
    if (n > 160u) n = 160u;

    const v128_t scale = wasm_f32x4_splat(10000.0f);
    for (size_t i = 0; i < n; i += 4) {
        v128_t fv = wasm_f32x4_make(
            (float)ws->v_cur[i],
            (float)ws->v_cur[i + 1u],
            (float)ws->v_cur[i + 2u],
            (float)ws->v_cur[i + 3u]
        );
        v128_t iv = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(fv, scale));
        wasm_v128_store(&q_grid[i], iv);
    }

    h = (uint64_t)XXH64(q_grid, n * sizeof(int32_t), h);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(res->price * 1e6));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(res->delta * 1e7));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(res->gamma * 1e8));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(res->theta * 1e6));
    return h;
}

uint64_t run_exotics_suite(uint64_t h) {
    PdeWorkspace ws = pde_workspace_alloc(160u, 100u);

    /* 1. Flat-vol calibration check against analytical Black-Scholes-Merton */
    SviSurfaceParams flat_surf = {
        .s0 = 100.0, .r = 0.04, .q = 0.01,
        .atm_var_slope = 0.04, .term_tilt = 0.0,
        .svi_b = 0.0, .svi_rho = 0.0, .svi_m = 0.0, .svi_sigma = 0.25,
        .vol_bump = 0.0
    };
    ExoticSpec flat_call = { PAYOFF_EURO_CALL, 100.0, 1.0, 0.0, 0.0, 0.0 };
    PdeResult r_flat = pde_solve_crank_nicolson(&ws, &flat_surf, &flat_call);
    double bsm_ref = bsm_analytical(100.0, 100.0, 1.0, 0.04, 0.01, 0.20, 1);
    if (!r_flat.min_butterfly_ok || fabs(r_flat.price - bsm_ref) > 0.05) {
        return 0xDEAD0001ULL;
    }
    h = hash_workspace_and_result(h, &ws, &r_flat);

    /* 2. Equity negative-skew SVI surface: Euro Put, Amer Put, Up-and-Out Barrier Call */
    SviSurfaceParams eq_surf = {
        .s0 = 100.0, .r = 0.045, .q = 0.015,
        .atm_var_slope = 0.048, .term_tilt = 0.18,
        .svi_b = 0.08, .svi_rho = -0.62, .svi_m = 0.02, .svi_sigma = 0.18,
        .vol_bump = 0.0
    };
    ExoticSpec euro_put = { PAYOFF_EURO_PUT, 95.0, 1.0, 0.0, 0.0, 0.0 };
    ExoticSpec amer_put = { PAYOFF_AMER_PUT, 95.0, 1.0, 0.0, 0.0, 0.0 };
    ExoticSpec uo_call  = { PAYOFF_UP_AND_OUT_CALL, 98.0, 1.0, 0.0, 128.0, 1.5 };

    PdeResult r_ep = pde_solve_crank_nicolson(&ws, &eq_surf, &euro_put);
    PdeResult r_ap = pde_solve_crank_nicolson(&ws, &eq_surf, &amer_put);
    PdeResult r_uo = pde_solve_crank_nicolson(&ws, &eq_surf, &uo_call);
    if (!r_ep.min_butterfly_ok || !r_ap.min_butterfly_ok || r_ap.price + 1e-6 < r_ep.price) {
        return 0xDEAD0002ULL;
    }
    h = hash_workspace_and_result(h, &ws, &r_ep);
    h = hash_workspace_and_result(h, &ws, &r_ap);
    h = hash_workspace_and_result(h, &ws, &r_uo);

    /* 3. FX smile surface: Double-No-Touch [88, 114] + Surface Vega bump */
    SviSurfaceParams fx_surf = {
        .s0 = 100.0, .r = 0.035, .q = 0.025,
        .atm_var_slope = 0.022, .term_tilt = 0.08,
        .svi_b = 0.045, .svi_rho = 0.06, .svi_m = 0.0, .svi_sigma = 0.14,
        .vol_bump = 0.0
    };
    ExoticSpec dnt = { PAYOFF_DOUBLE_NO_TOUCH, 100.0, 0.5, 88.0, 114.0, 0.0 };
    PdeResult r_dnt = pde_solve_crank_nicolson(&ws, &fx_surf, &dnt);

    fx_surf.vol_bump = 0.01;
    PdeResult r_dnt_up = pde_solve_crank_nicolson(&ws, &fx_surf, &dnt);
    double vega_dnt = r_dnt_up.price - r_dnt.price;
    if (!r_dnt.min_butterfly_ok || r_dnt.price <= 0.0 || r_dnt.price >= 1.0) {
        return 0xDEAD0003ULL;
    }
    h = hash_workspace_and_result(h, &ws, &r_dnt);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(vega_dnt * 1e7));

    /* 4. High-vol stressed crisis surface: American Put */
    SviSurfaceParams stress_surf = {
        .s0 = 100.0, .r = 0.02, .q = 0.005,
        .atm_var_slope = 0.16, .term_tilt = 0.35,
        .svi_b = 0.12, .svi_rho = -0.55, .svi_m = -0.02, .svi_sigma = 0.22,
        .vol_bump = 0.0
    };
    ExoticSpec stress_ap = { PAYOFF_AMER_PUT, 105.0, 1.5, 0.0, 0.0, 0.0 };
    PdeResult r_sap = pde_solve_crank_nicolson(&ws, &stress_surf, &stress_ap);
    if (!r_sap.min_butterfly_ok) return 0xDEAD0004ULL;
    h = hash_workspace_and_result(h, &ws, &r_sap);

    return h;
}
