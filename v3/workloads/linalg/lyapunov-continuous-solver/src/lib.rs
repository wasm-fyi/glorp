mod hammarling;

use hammarling::{matmul_relaxed, solve_lyapunov_hammarling};
use libm::{cos, round, sin};
use nalgebra::DMatrix;
use xxhash_rust::xxh64::xxh64;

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

/// Constructs a Hurwitz-stable matrix A = Q * D_blocks * Q^T + skew_coupling
/// with known negative real-part eigenvalues (both real and complex-conjugate pairs)
/// and input matrix B (n x m).
fn build_hurwitz_system(n: usize, m: usize, cond_scale: f64, seed: u64) -> (DMatrix<f64>, DMatrix<f64>) {
    let mut rng = seed;
    // Orthogonal basis via QR of seeded matrix
    let raw = DMatrix::from_fn(n, n, |i, j| {
        let u = (splitmix64(&mut rng) & 0xFFFF) as f64 / 65535.0 - 0.5;
        u + if i == j { 1.4 } else { 0.1 * sin((i + j + 1) as f64) }
    });
    let q = raw.qr().q();

    // Block-upper-triangular Hurwitz matrix T with 1x1 and 2x2 oscillatory blocks
    let mut t = DMatrix::zeros(n, n);
    let mut idx = 0;
    while idx < n {
        if idx + 1 < n && (idx % 3) == 0 {
            let decay = -(0.35 + cond_scale * (idx as f64 + 1.0) / (n as f64));
            let freq = 1.2 + 0.4 * (idx as f64);
            t[(idx, idx)] = decay;
            t[(idx, idx + 1)] = freq;
            t[(idx + 1, idx)] = -freq;
            t[(idx + 1, idx + 1)] = decay;
            idx += 2;
        } else {
            t[(idx, idx)] = -(0.4 + cond_scale * (idx as f64 + 1.0) / (n as f64));
            idx += 1;
        }
    }
    for i in 0..n {
        for j in (i + 2)..n {
            let u = (splitmix64(&mut rng) & 0xFFFF) as f64 / 65535.0 - 0.5;
            t[(i, j)] = 0.25 * u;
        }
    }

    let a = matmul_relaxed(&matmul_relaxed(&q, &t), &q.transpose());
    let b = DMatrix::from_fn(n, m, |i, j| {
        let u = (splitmix64(&mut rng) & 0xFFFF) as f64 / 65535.0 - 0.5;
        0.5 * cos(0.37 * (i as f64 + 1.0) + 0.53 * (j as f64 + 1.0)) + 0.4 * u
    });
    (a, b)
}

fn verify_and_hash(a: &DMatrix<f64>, b: &DMatrix<f64>, r_chol: &DMatrix<f64>, seed: u64) -> u64 {
    let n = a.nrows();
    // Reconstruct X = R^T * R only for verification
    let x = matmul_relaxed(&r_chol.transpose(), r_chol);
    let bbt = matmul_relaxed(b, &b.transpose());
    let ax = matmul_relaxed(a, &x);
    let res = &ax + &ax.transpose() + &bbt;

    let res_norm = res.norm();
    let rhs_norm = bbt.norm().max(1.0);
    let rel_res = res_norm / rhs_norm;
    if !(rel_res < 1e-9) {
        core::arch::wasm32::unreachable();
    }

    // Canonicalize sign of each row of R_chol (so diagonal >= 0) before hashing
    let mut q_bytes = Vec::with_capacity(n * n * 8);
    for i in 0..n {
        let sgn = if r_chol[(i, i)] < 0.0 { -1.0 } else { 1.0 };
        for j in i..n {
            let qv = round(sgn * r_chol[(i, j)] * 1e7) as i64;
            q_bytes.extend_from_slice(&qv.to_le_bytes());
        }
    }
    let xh = xxh64(&q_bytes, seed);
    mix64(xh, round(rel_res * 1e13) as u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 0xCBF29CE484222325;

    // Case 1: 24x24 Hurwitz oscillatory system with low-rank B (24x6)
    let (a1, b1) = build_hurwitz_system(24, 6, 4.0, 0x1111222233334444);
    let r1 = solve_lyapunov_hammarling(&a1, &b1);
    h = mix64(h, verify_and_hash(&a1, &b1, &r1, 0xA1));

    // Case 2: 36x36 stiffer Hurwitz system with full-rank B (36x36)
    let (a2, b2) = build_hurwitz_system(36, 36, 15.0, 0x5555666677778888);
    let r2 = solve_lyapunov_hammarling(&a2, &b2);
    h = mix64(h, verify_and_hash(&a2, &b2, &r2, 0xB2));

    // Case 3: 44x44 multi-mode coupled control Gramian system (44x12)
    let (a3, b3) = build_hurwitz_system(44, 12, 8.0, 0x9999AAAABBBBCCCC);
    let r3 = solve_lyapunov_hammarling(&a3, &b3);
    h = mix64(h, verify_and_hash(&a3, &b3, &r3, 0xC3));

    h
}
