mod bjoerck_pereyra;

use bjoerck_pereyra::{
    eval_newton_poly_simd, eval_vandermonde_primal_simd, eval_vandermonde_transpose_simd,
    max_componentwise_rel_error, relative_l2_error, solve_vandermonde_dual,
    solve_vandermonde_primal,
};
use libm::{cos, round, sin};
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

const PI: f64 = core::f64::consts::PI;

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E3779B97F4A7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
    z ^ (z >> 31)
}

fn mix64(h: u64, x: u64) -> u64 {
    let mut z = h ^ x;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
    z ^ (z >> 31)
}

fn hash_f64_slice(vals: &[f64], scale: f64, seed: u64) -> u64 {
    let mut bytes = Vec::with_capacity(vals.len() * 8);
    for &v in vals {
        let clamped = v.clamp(-1e11, 1e11);
        let q = round(clamped * scale) as i64;
        bytes.extend_from_slice(&q.to_le_bytes());
    }
    xxh64(&bytes, seed)
}

fn run_primal_and_dual_case(
    h_in: u64,
    alpha: &[f64],
    x_true: &[f64],
    a_true: &[f64],
    tol_primal: f64,
    tol_comp: f64,
    tol_dual_res: f64,
    seed: u64,
) -> u64 {
    let b = eval_vandermonde_primal_simd(alpha, x_true);
    let x_sol = solve_vandermonde_primal(alpha, &b);
    let b_rec = eval_vandermonde_primal_simd(alpha, &x_sol);
    let res_primal = relative_l2_error(&b_rec, &b);
    let comp_err = max_componentwise_rel_error(&x_sol, x_true);
    if !(res_primal < tol_primal && comp_err < tol_comp) {
        core::arch::wasm32::unreachable();
    }

    let f = eval_vandermonde_transpose_simd(alpha, a_true);
    let (a_sol, newton_tbl) = solve_vandermonde_dual(alpha, &f);
    let f_rec = eval_vandermonde_transpose_simd(alpha, &a_sol);
    let f_newton = eval_newton_poly_simd(alpha, &newton_tbl, alpha);
    let res_dual = relative_l2_error(&f_rec, &f);
    let res_newton = relative_l2_error(&f_newton, &f);
    if !(res_dual < tol_dual_res && res_newton < 1e-12) {
        core::arch::wasm32::unreachable();
    }

    let mut h = mix64(h_in, alpha.len() as u64);
    h = mix64(h, hash_f64_slice(&x_sol, 1e7, seed));
    h = mix64(h, hash_f64_slice(&newton_tbl, 1e6, seed ^ 0xA5A5));
    h = mix64(h, hash_f64_slice(&a_sol, 1e5, seed ^ 0x5A5A));
    h = mix64(h, round(res_primal * 1e14) as u64);
    h = mix64(h, round(res_dual * 1e14) as u64);
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 0xCBF29CE484222325;
    let mut rng: u64 = 0x3141592653589793;

    // Case 1: Chebyshev-Gauss-Lobatto nodes in [0.05, 1.05] (n=14)
    let n1 = 14usize;
    let mut alpha1: SmallVec<[f64; 64]> = SmallVec::with_capacity(n1);
    let mut x1: SmallVec<[f64; 64]> = SmallVec::with_capacity(n1);
    let mut a1: SmallVec<[f64; 64]> = SmallVec::with_capacity(n1);
    for i in 0..n1 {
        let theta = PI * (n1 - 1 - i) as f64 / (n1 - 1) as f64;
        alpha1.push(0.55 + 0.5 * cos(theta));
        x1.push(1.0 + 0.35 * sin(0.41 * (i as f64 + 1.0)));
        a1.push(0.25 * cos(0.37 * (i as f64 + 1.0)) / (1.0 + 0.12 * i as f64));
    }
    h = run_primal_and_dual_case(h, &alpha1, &x1, &a1, 1e-11, 1e-5, 1e-7, 0x101);

    // Case 2: Monotone equidistant nodes in [0.15, 0.95] (n=12, high condition number)
    let n2 = 12usize;
    let mut alpha2: SmallVec<[f64; 64]> = SmallVec::with_capacity(n2);
    let mut x2: SmallVec<[f64; 64]> = SmallVec::with_capacity(n2);
    let mut a2: SmallVec<[f64; 64]> = SmallVec::with_capacity(n2);
    for i in 0..n2 {
        alpha2.push(0.15 + 0.80 * (i as f64) / ((n2 - 1) as f64));
        let u = (splitmix64(&mut rng) & 0xFFFF) as f64 / 65535.0;
        x2.push(0.5 + u);
        a2.push((0.8 - 1.6 * u) * 0.05 / (1.0 + 0.2 * i as f64));
    }
    h = run_primal_and_dual_case(h, &alpha2, &x2, &a2, 1e-11, 1e-5, 1e-7, 0x202);

    // Case 3: Symmetric Chebyshev nodes in [-0.95, 0.95] (n=18)
    let n3 = 18usize;
    let mut alpha3: SmallVec<[f64; 64]> = SmallVec::with_capacity(n3);
    let mut x3: SmallVec<[f64; 64]> = SmallVec::with_capacity(n3);
    let mut a3: SmallVec<[f64; 64]> = SmallVec::with_capacity(n3);
    for i in 0..n3 {
        let theta = PI * (2 * (n3 - 1 - i) + 1) as f64 / (2 * n3) as f64;
        alpha3.push(0.95 * cos(theta));
        let u = (splitmix64(&mut rng) & 0xFFFF) as f64 / 65535.0 - 0.5;
        x3.push(1.2 + 0.5 * u);
        a3.push(sin(0.29 * (i as f64 + 1.0)) * 0.1 / (1.0 + 0.08 * i as f64));
    }
    h = run_primal_and_dual_case(h, &alpha3, &x3, &a3, 1e-11, 1e-5, 1e-7, 0x303);

    // Case 4: High-degree (n=36) Newton divided-difference interpolation on Chebyshev nodes
    let n4 = 36usize;
    let mut alpha4: SmallVec<[f64; 64]> = SmallVec::with_capacity(n4);
    let mut f4: SmallVec<[f64; 64]> = SmallVec::with_capacity(n4);
    for i in 0..n4 {
        let theta = PI * (2 * (n4 - 1 - i) + 1) as f64 / (2 * n4) as f64;
        let x = 0.98 * cos(theta);
        alpha4.push(x);
        f4.push(cos(2.4 * x) + 0.5 * sin(3.1 * x));
    }
    let (_, newton4) = solve_vandermonde_dual(&alpha4, &f4);
    let f4_rec = eval_newton_poly_simd(&alpha4, &newton4, &alpha4);
    let res4 = relative_l2_error(&f4_rec, &f4);
    if !(res4 < 1e-12) {
        core::arch::wasm32::unreachable();
    }
    h = mix64(h, hash_f64_slice(&newton4, 1e6, 0x404));
    h = mix64(h, round(res4 * 1e14) as u64);

    h
}
