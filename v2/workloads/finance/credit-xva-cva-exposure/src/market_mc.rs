use core::arch::wasm32::*;
use libm::{exp, log, sqrt};
use nalgebra::SMatrix;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

use crate::curves::{Hw1fParams, YieldCurve};

pub const NUM_PATHS: usize = 512; // 256 antithetic pairs, multiple of 2 for f64x2 SIMD
pub const NUM_DATES: usize = 32;  // 0..10Y multi-tenor simulation grid

/// Multi-tenor simulation grid (years) from t=0 to 10Y with dense near-term spacing.
pub const SIM_DATES: [f64; NUM_DATES] = [
    0.0, 0.04, 0.0833, 0.1667, 0.25, 0.375, 0.50, 0.625,
    0.75, 1.0, 1.25, 1.50, 1.75, 2.0, 2.25, 2.50,
    2.75, 3.0, 3.5, 4.0, 4.5, 5.0, 5.5, 6.0,
    6.5, 7.0, 7.5, 8.0, 8.5, 9.0, 9.5, 10.0,
];

/// Full 6-factor market environment (3 IR Hull-White + 2 FX + 1 WWR Credit factor).
#[derive(Clone)]
pub struct MarketEnv {
    pub curves: [YieldCurve; 3], // USD, EUR, JPY
    pub hw: [Hw1fParams; 3],
    pub fx_spot: [f64; 2],       // EURUSD, USDJPY
    pub fx_vol: [f64; 2],
    pub wwr_kappa: f64,
    pub wwr_sigma: f64,
    pub corr_chol: SMatrix<f64, 6, 6>,
}

impl MarketEnv {
    pub fn base() -> Self {
        // 6x6 correlation matrix: [r_USD, r_EUR, r_JPY, FX_EURUSD, FX_USDJPY, Credit_WWR]
        #[rustfmt::skip]
        let corr = SMatrix::<f64, 6, 6>::from_row_slice(&[
             1.00,  0.62,  0.34, -0.22,  0.38, -0.30,
             0.62,  1.00,  0.28,  0.25,  0.14, -0.24,
             0.34,  0.28,  1.00, -0.08, -0.32, -0.15,
            -0.22,  0.25, -0.08,  1.00, -0.45,  0.22,
             0.38,  0.14, -0.32, -0.45,  1.00, -0.18,
            -0.30, -0.24, -0.15,  0.22, -0.18,  1.00,
        ]);
        let chol = corr.cholesky().expect("SPD correlation matrix").l();
        Self {
            curves: [YieldCurve::usd_sofr(), YieldCurve::eur_estr(), YieldCurve::jpy_tona()],
            hw: [
                Hw1fParams { a: 0.045, sigma: 0.0115 },
                Hw1fParams { a: 0.040, sigma: 0.0095 },
                Hw1fParams { a: 0.030, sigma: 0.0065 },
            ],
            fx_spot: [1.085, 152.5], // EURUSD, USDJPY
            fx_vol: [0.095, 0.115],
            wwr_kappa: 0.35,
            wwr_sigma: 0.42,
            corr_chol: chol,
        }
    }
}

/// Multi-tenor Monte Carlo Path Cube stored in SoA layout [date][path] for
/// contiguous f64x2 SIMD128 access across path pairs.
pub struct PathCube {
    pub r_usd: Vec<f64>,   // [NUM_DATES * NUM_PATHS]
    pub r_eur: Vec<f64>,
    pub r_jpy: Vec<f64>,
    pub eurusd: Vec<f64>,
    pub usdjpy: Vec<f64>,
    pub wwr_fac: Vec<f64>, // exp(z_wwr) stochastic hazard multiplier
    pub df_num: Vec<f64>,  // stochastic USD money-market discount factor exp(-∫ r_USD ds)
}

impl PathCube {
    pub fn new() -> Self {
        let n = NUM_DATES * NUM_PATHS;
        Self {
            r_usd: vec![0.0; n],
            r_eur: vec![0.0; n],
            r_jpy: vec![0.0; n],
            eurusd: vec![0.0; n],
            usdjpy: vec![0.0; n],
            wwr_fac: vec![1.0; n],
            df_num: vec![1.0; n],
        }
    }
}

/// Acklam's high-precision rational approximation to the inverse standard normal CDF Φ⁻¹(u).
#[inline]
fn norm_inv(u: f64) -> f64 {
    const A: [f64; 6] = [
        -3.969683028665376e+01,
        2.209460984245205e+02,
        -2.759285104469687e+02,
        1.383577518672690e+02,
        -3.066479806614716e+01,
        2.506628277459239e+00,
    ];
    const B: [f64; 5] = [
        -5.447609879822406e+01,
        1.615858368580409e+02,
        -1.556989798598866e+02,
        6.680131188771972e+01,
        -1.328068155288572e+01,
    ];
    const C: [f64; 6] = [
        -7.784894002430293e-03,
        -3.223964580411365e-01,
        -2.400758277161838e+00,
        -2.549732539343734e+00,
        4.374664141464968e+00,
        2.938163982698783e+00,
    ];
    const D: [f64; 4] = [
        7.784695709041462e-03,
        3.224671290700398e-01,
        2.445134137142996e+00,
        3.754408661907416e+00,
    ];
    const P_LOW: f64 = 0.02425;
    const P_HIGH: f64 = 1.0 - P_LOW;

    let p = u.clamp(1e-12, 1.0 - 1e-12);
    if p < P_LOW {
        let q = sqrt(-2.0 * log(p));
        (((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5])
            / ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1.0)
    } else if p <= P_HIGH {
        let q = p - 0.5;
        let r = q * q;
        (((((A[0] * r + A[1]) * r + A[2]) * r + A[3]) * r + A[4]) * r + A[5]) * q
            / (((((B[0] * r + B[1]) * r + B[2]) * r + B[3]) * r + B[4]) * r + 1.0)
    } else {
        let q = sqrt(-2.0 * log(1.0 - p));
        -(((((C[0] * q + C[1]) * q + C[2]) * q + C[3]) * q + C[4]) * q + C[5])
            / ((((D[0] * q + D[1]) * q + D[2]) * q + D[3]) * q + 1.0)
    }
}

#[inline]
fn next_uniform(rng: &mut ChaCha8Rng) -> f64 {
    let bits = rng.next_u64() >> 11; // 53 bits of precision
    ((bits as f64) + 0.5) * (1.0 / ((1u64 << 53) as f64))
}

/// Simulates the 6-factor correlated multi-tenor PathCube using Cholesky correlation,
/// antithetic variate pairs, and Wasm SIMD128 (f64x2) vectorized path evolution.
pub fn simulate_path_cube(env: &MarketEnv, cube: &mut PathCube, seed: u64) {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let chol = &env.corr_chol;

    // Initial state at t = 0
    let phi0 = [
        env.hw[0].phi(&env.curves[0], 0.0),
        env.hw[1].phi(&env.curves[1], 0.0),
        env.hw[2].phi(&env.curves[2], 0.0),
    ];
    for p in 0..NUM_PATHS {
        cube.r_usd[p] = phi0[0];
        cube.r_eur[p] = phi0[1];
        cube.r_jpy[p] = phi0[2];
        cube.eurusd[p] = env.fx_spot[0];
        cube.usdjpy[p] = env.fx_spot[1];
        cube.wwr_fac[p] = 1.0;
        cube.df_num[p] = 1.0;
    }

    // Track zero-mean Ornstein-Uhlenbeck states x_k(t) and log-FX states across paths
    let mut x_ir = [[0.0f64; NUM_PATHS]; 3];
    let mut ln_fx = [[0.0f64; NUM_PATHS]; 2];
    let mut z_wwr = [0.0f64; NUM_PATHS];
    let mut int_r = [0.0f64; NUM_PATHS];

    let ln_eur0 = log(env.fx_spot[0]);
    let ln_jpy0 = log(env.fx_spot[1]);
    for p in 0..NUM_PATHS {
        ln_fx[0][p] = ln_eur0;
        ln_fx[1][p] = ln_jpy0;
    }

    for d in 1..NUM_DATES {
        let t_prev = SIM_DATES[d - 1];
        let t_curr = SIM_DATES[d];
        let dt = t_curr - t_prev;
        let sqrt_dt = sqrt(dt);

        // Precompute exact Hull-White OU transition coefficients for step dt
        let mut decay = [0.0f64; 3];
        let mut std_ir = [0.0f64; 3];
        let mut phi_curr = [0.0f64; 3];
        for c in 0..3 {
            let a = env.hw[c].a;
            let sig = env.hw[c].sigma;
            decay[c] = exp(-a * dt);
            std_ir[c] = sig * sqrt((1.0 - exp(-2.0 * a * dt)) / (2.0 * a));
            phi_curr[c] = env.hw[c].phi(&env.curves[c], t_curr);
        }

        let wwr_decay = exp(-env.wwr_kappa * dt);
        let wwr_std = env.wwr_sigma * sqrt((1.0 - exp(-2.0 * env.wwr_kappa * dt)) / (2.0 * env.wwr_kappa));
        let half_fx_var0 = 0.5 * env.fx_vol[0] * env.fx_vol[0] * dt;
        let half_fx_var1 = 0.5 * env.fx_vol[1] * env.fx_vol[1] * dt;
        let fx_step0 = env.fx_vol[0] * sqrt_dt;
        let fx_step1 = env.fx_vol[1] * sqrt_dt;

        let prev_row = (d - 1) * NUM_PATHS;
        let curr_row = d * NUM_PATHS;

        // SIMD128 constants for stepping antithetic pairs (p, p+1) simultaneously
        let v_decay0 = f64x2_splat(decay[0]);
        let v_decay1 = f64x2_splat(decay[1]);
        let v_decay2 = f64x2_splat(decay[2]);
        let v_phi0 = f64x2_splat(phi_curr[0]);
        let v_phi1 = f64x2_splat(phi_curr[1]);
        let v_phi2 = f64x2_splat(phi_curr[2]);
        let v_wwr_decay = f64x2_splat(wwr_decay);
        let v_dt = f64x2_splat(dt);
        let v_half_dt = f64x2_splat(0.5 * dt);
        let v_hvar0 = f64x2_splat(half_fx_var0);
        let v_hvar1 = f64x2_splat(half_fx_var1);

        let mut p = 0;
        while p < NUM_PATHS {
            // Draw 6 independent standard normals for path p, antithetic (-g) for path p+1
            let mut g = [0.0f64; 6];
            for k in 0..6 {
                g[k] = norm_inv(next_uniform(&mut rng));
            }
            // Correlate via lower-triangular Cholesky matrix L
            let mut dw = [0.0f64; 6];
            for i in 0..6 {
                let mut acc = 0.0;
                for j in 0..=i {
                    acc += chol[(i, j)] * g[j];
                }
                dw[i] = acc;
            }

            unsafe {
                // Step 3 Hull-White short-rate OU factors in parallel across antithetic pair (p, p+1)
                let vx0 = v128_load(x_ir[0].as_ptr().add(p) as *const v128);
                let vs0 = f64x2(std_ir[0] * dw[0], -std_ir[0] * dw[0]);
                let vx0_new = f64x2_add(f64x2_mul(vx0, v_decay0), vs0);
                v128_store(x_ir[0].as_mut_ptr().add(p) as *mut v128, vx0_new);
                let vr0_new = f64x2_add(vx0_new, v_phi0);
                v128_store(cube.r_usd.as_mut_ptr().add(curr_row + p) as *mut v128, vr0_new);

                let vx1 = v128_load(x_ir[1].as_ptr().add(p) as *const v128);
                let vs1 = f64x2(std_ir[1] * dw[1], -std_ir[1] * dw[1]);
                let vx1_new = f64x2_add(f64x2_mul(vx1, v_decay1), vs1);
                v128_store(x_ir[1].as_mut_ptr().add(p) as *mut v128, vx1_new);
                let vr1_new = f64x2_add(vx1_new, v_phi1);
                v128_store(cube.r_eur.as_mut_ptr().add(curr_row + p) as *mut v128, vr1_new);

                let vx2 = v128_load(x_ir[2].as_ptr().add(p) as *const v128);
                let vs2 = f64x2(std_ir[2] * dw[2], -std_ir[2] * dw[2]);
                let vx2_new = f64x2_add(f64x2_mul(vx2, v_decay2), vs2);
                v128_store(x_ir[2].as_mut_ptr().add(p) as *mut v128, vx2_new);
                let vr2_new = f64x2_add(vx2_new, v_phi2);
                v128_store(cube.r_jpy.as_mut_ptr().add(curr_row + p) as *mut v128, vr2_new);

                // Load previous short rates for trapezoidal numeraire & FX drift integration
                let vr0_prev = v128_load(cube.r_usd.as_ptr().add(prev_row + p) as *const v128);
                let vr1_prev = v128_load(cube.r_eur.as_ptr().add(prev_row + p) as *const v128);
                let vr2_prev = v128_load(cube.r_jpy.as_ptr().add(prev_row + p) as *const v128);

                // Trapezoidal USD money-market integral ∫ r_USD ds
                let vint = v128_load(int_r.as_ptr().add(p) as *const v128);
                let vint_new = f64x2_add(vint, f64x2_mul(f64x2_add(vr0_prev, vr0_new), v_half_dt));
                v128_store(int_r.as_mut_ptr().add(p) as *mut v128, vint_new);

                // EURUSD: d(ln S) = (r_USD - r_EUR - 0.5*sig^2)*dt + sig*dW
                let vln0 = v128_load(ln_fx[0].as_ptr().add(p) as *const v128);
                let vdrift0 = f64x2_sub(f64x2_mul(f64x2_sub(vr0_prev, vr1_prev), v_dt), v_hvar0);
                let vshk0 = f64x2(fx_step0 * dw[3], -fx_step0 * dw[3]);
                let vln0_new = f64x2_add(f64x2_add(vln0, vdrift0), vshk0);
                v128_store(ln_fx[0].as_mut_ptr().add(p) as *mut v128, vln0_new);

                // USDJPY: d(ln S) = (r_JPY - r_USD - 0.5*sig^2)*dt + sig*dW
                let vln1 = v128_load(ln_fx[1].as_ptr().add(p) as *const v128);
                let vdrift1 = f64x2_sub(f64x2_mul(f64x2_sub(vr2_prev, vr0_prev), v_dt), v_hvar1);
                let vshk1 = f64x2(fx_step1 * dw[4], -fx_step1 * dw[4]);
                let vln1_new = f64x2_add(f64x2_add(vln1, vdrift1), vshk1);
                v128_store(ln_fx[1].as_mut_ptr().add(p) as *mut v128, vln1_new);

                // WWR credit intensity OU factor
                let vz = v128_load(z_wwr.as_ptr().add(p) as *const v128);
                let vz_shk = f64x2(wwr_std * dw[5], -wwr_std * dw[5]);
                let vz_new = f64x2_add(f64x2_mul(vz, v_wwr_decay), vz_shk);
                v128_store(z_wwr.as_mut_ptr().add(p) as *mut v128, vz_new);

                // Exponentiate log-FX, WWR multiplier, and stochastic discount factor
                let i0 = curr_row + p;
                let i1 = i0 + 1;
                cube.eurusd[i0] = exp(f64x2_extract_lane::<0>(vln0_new));
                cube.eurusd[i1] = exp(f64x2_extract_lane::<1>(vln0_new));
                cube.usdjpy[i0] = exp(f64x2_extract_lane::<0>(vln1_new));
                cube.usdjpy[i1] = exp(f64x2_extract_lane::<1>(vln1_new));
                cube.wwr_fac[i0] = exp(f64x2_extract_lane::<0>(vz_new).clamp(-3.0, 3.0));
                cube.wwr_fac[i1] = exp(f64x2_extract_lane::<1>(vz_new).clamp(-3.0, 3.0));
                cube.df_num[i0] = exp(-f64x2_extract_lane::<0>(vint_new));
                cube.df_num[i1] = exp(-f64x2_extract_lane::<1>(vint_new));
            }
            p += 2;
        }
    }
}
