use num_complex::Complex64;
use rustfft::FftPlanner;
use xxhash_rust::xxh64::xxh64;

use crate::simd_ops::{cyclic_residual_norm_relaxed, spectral_divide_relaxed};

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

fn rand_f64(state: &mut u64) -> f64 {
    let bits = splitmix64(state) >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

fn build_circulant_system(n: usize, mode: usize, seed: u64) -> (Vec<f64>, Vec<f64>, f64) {
    let mut rng = seed;
    let mut c = vec![0.0_f64; n];
    let mut b = vec![0.0_f64; n];

    match mode {
        0 => {
            // Strictly diagonally dominant 1D periodic Laplacian + Gaussian smoothing
            c[0] = 4.25;
            c[1] = -1.1;
            c[n - 1] = -1.1;
            for k in 2..8.min(n / 2) {
                let w = 0.35 * (-0.45 * (k as f64)).exp();
                c[k] = w;
                c[n - k] = w;
            }
        }
        1 => {
            // Asymmetric cyclic damped wave / advection-diffusion kernel
            for k in 0..n {
                let d = k.min(n - k) as f64;
                let dir = if k <= n / 2 { 1.0 } else { 0.65 };
                c[k] = dir * (-0.18 * d).exp() * (0.4 * (k as f64)).cos();
            }
            c[0] += 3.5;
        }
        2 => {
            // Tikhonov-regularized Gaussian cyclic blur kernel
            let sigma = 2.4_f64;
            let mut sum = 0.0;
            for k in 0..n {
                let d = k.min(n - k) as f64;
                let v = (-0.5 * (d / sigma) * (d / sigma)).exp();
                c[k] = v;
                sum += v;
            }
            for v in &mut c {
                *v /= sum;
            }
        }
        _ => {
            // Periodic acoustic impulse response
            for k in 0..n {
                let d = k.min(n - k) as f64;
                c[k] = (-0.12 * d).exp() * (0.25 * d + 0.15).cos();
            }
            c[0] += 2.8;
        }
    }

    for i in 0..n {
        let t = (i as f64) / (n as f64);
        let smooth = (2.0 * core::f64::consts::PI * 3.0 * t).sin()
            + 0.5 * (2.0 * core::f64::consts::PI * 7.0 * t).cos();
        let jitter = 0.15 * (rand_f64(&mut rng) - 0.5);
        b[i] = smooth + jitter;
    }

    let alpha = if mode == 2 { 1e-3 } else { 0.0 };
    (c, b, alpha)
}

pub fn run_circulant_suite() -> u64 {
    let mut planner = FftPlanner::<f64>::new();
    let sizes = [64usize, 128, 256, 512];
    let mut hash_acc = 0x517cc1b727220a95_u64;

    for (idx, &n) in sizes.iter().enumerate() {
        let (c, b, alpha) = build_circulant_system(n, idx, 0x9e3779b97f4a7c15 ^ ((idx as u64) << 12));

        let fft = planner.plan_fft_forward(n);
        let ifft = planner.plan_fft_inverse(n);

        let mut lambda: Vec<Complex64> = c.iter().map(|&v| Complex64::new(v, 0.0)).collect();
        let mut b_hat: Vec<Complex64> = b.iter().map(|&v| Complex64::new(v, 0.0)).collect();
        let mut x_hat = vec![Complex64::new(0.0, 0.0); n];

        fft.process(&mut lambda);
        fft.process(&mut b_hat);

        spectral_divide_relaxed(&lambda, &b_hat, &mut x_hat, alpha, 1.0 / (n as f64));
        ifft.process(&mut x_hat);

        let x: Vec<f64> = x_hat.iter().map(|z| z.re).collect();

        // Residual check (for exact systems alpha==0, and regularized residual for alpha>0)
        let res_norm = cyclic_residual_norm_relaxed(&c, &x, &b);
        let b_norm = b.iter().map(|&v| v * v).sum::<f64>().sqrt().max(1e-12);
        let rel_res = res_norm / b_norm;

        // Quantize outputs deterministically to avoid ULP noise across FMA rounding modes
        // while preserving full solution verification
        let mut bytes = Vec::with_capacity(n * 8 + 16);
        for &val in &x {
            let q = (val * 1e7).round() as i64;
            bytes.extend_from_slice(&q.to_le_bytes());
        }
        let q_res = (rel_res * 1e6).round() as i64;
        bytes.extend_from_slice(&q_res.to_le_bytes());
        let h = xxh64(&bytes, hash_acc);
        hash_acc = hash_acc.rotate_left(13) ^ h;
    }

    hash_acc
}
