//! Multimodal continuous optimization benchmark functions with Wasm 3.0 relaxed-SIMD kernels.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

use core::f64::consts::{E, PI};

#[derive(Clone, Copy)]
pub enum ObjectiveKind {
    Sphere,
    Rastrigin,
    Rosenbrock,
    Ackley,
    Griewank,
}

impl ObjectiveKind {
    pub fn bounds(self) -> f64 {
        match self {
            ObjectiveKind::Sphere => 10.0,
            ObjectiveKind::Rastrigin => 5.12,
            ObjectiveKind::Rosenbrock => 5.0,
            ObjectiveKind::Ackley => 16.0,
            ObjectiveKind::Griewank => 30.0,
        }
    }
}

/// Vectorized sum of squares `sum(x[i]^2)` using `f64x2_relaxed_madd`.
#[inline]
pub fn sum_squares_relaxed(x: &[f64]) -> f64 {
    let n = x.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut acc0 = f64x2_splat(0.0);
        let mut acc1 = f64x2_splat(0.0);
        let p = x.as_ptr();
        let mut i = 0;
        while i + 4 <= n {
            let v0 = v128_load(p.add(i) as *const v128);
            let v1 = v128_load(p.add(i + 2) as *const v128);
            acc0 = f64x2_relaxed_madd(v0, v0, acc0);
            acc1 = f64x2_relaxed_madd(v1, v1, acc1);
            i += 4;
        }
        let acc = f64x2_add(acc0, acc1);
        let mut s = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        while i < n {
            let xi = *p.add(i);
            s += xi * xi;
            i += 1;
        }
        s
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        x.iter().map(|&v| v * v).sum()
    }
}

pub fn eval_objective(kind: ObjectiveKind, x: &[f64]) -> f64 {
    let d = x.len();
    match kind {
        ObjectiveKind::Sphere => sum_squares_relaxed(x),
        ObjectiveKind::Rastrigin => {
            let sq = sum_squares_relaxed(x);
            let mut cos_sum = 0.0_f64;
            for &xi in x {
                cos_sum += (2.0 * PI * xi).cos();
            }
            10.0 * (d as f64) + sq - 10.0 * cos_sum
        }
        ObjectiveKind::Rosenbrock => {
            let mut sum = 0.0_f64;
            for i in 0..d - 1 {
                let a = x[i + 1] - x[i] * x[i];
                let b = 1.0 - x[i];
                sum += 100.0 * a * a + b * b;
            }
            sum
        }
        ObjectiveKind::Ackley => {
            let sq = sum_squares_relaxed(x);
            let mut cos_sum = 0.0_f64;
            for &xi in x {
                cos_sum += (2.0 * PI * xi).cos();
            }
            let inv_d = 1.0 / (d as f64);
            -20.0 * (-0.2 * (sq * inv_d).sqrt()).exp() - (cos_sum * inv_d).exp() + 20.0 + E
        }
        ObjectiveKind::Griewank => {
            let sq = sum_squares_relaxed(x);
            let mut prod = 1.0_f64;
            for (i, &xi) in x.iter().enumerate() {
                prod *= (xi / ((i + 1) as f64).sqrt()).cos();
            }
            1.0 + sq / 4000.0 - prod
        }
    }
}
