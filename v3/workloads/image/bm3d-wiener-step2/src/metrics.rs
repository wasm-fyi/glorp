//! 2D Kaiser window generator (modified Bessel I_0 via libm) + PSNR & windowed SSIM metrics.

use crate::scene::{IMG_H, IMG_W};
use libm::{log10f, sqrtf};

/// Modified Bessel function of the first kind I_0(x) via power series.
fn bessel_i0(x: f32) -> f32 {
    let mut sum = 1.0f32;
    let mut term = 1.0f32;
    let half_x = 0.5 * x;
    for k in 1..=16 {
        let kf = k as f32;
        term *= (half_x * half_x) / (kf * kf);
        sum += term;
    }
    sum
}

/// Builds a separable 8x8 2D Kaiser window with shape parameter `beta = 2.0`
/// (standard Dabov et al. BM3D aggregation window).
pub fn build_kaiser_2d(beta: f32) -> [f32; 64] {
    let denom = bessel_i0(beta);
    let mut k1d = [0.0f32; 8];
    for i in 0..8 {
        let t = (2.0 * (i as f32) / 7.0) - 1.0;
        let arg = beta * sqrtf((1.0 - t * t).max(0.0));
        k1d[i] = bessel_i0(arg) / denom;
    }
    let mut k2d = [0.0f32; 64];
    for r in 0..8 {
        for c in 0..8 {
            k2d[r * 8 + c] = k1d[r] * k1d[c];
        }
    }
    k2d
}

/// Computes Peak Signal-to-Noise Ratio (PSNR in dB) for 8-bit dynamic range [0, 255].
pub fn compute_psnr(reference: &[f32], test: &[f32]) -> f32 {
    let mut mse = 0.0f64;
    for (&a, &b) in reference.iter().zip(test.iter()) {
        let d = (a - b) as f64;
        mse += d * d;
    }
    mse /= reference.len() as f64;
    if mse < 1e-12 {
        return 99.0;
    }
    10.0 * log10f((255.0 * 255.0) / (mse as f32))
}

/// Computes mean 8x8 block Structural Similarity Index (SSIM).
pub fn compute_ssim(reference: &[f32], test: &[f32]) -> f32 {
    let c1 = (0.01f32 * 255.0) * (0.01f32 * 255.0);
    let c2 = (0.03f32 * 255.0) * (0.03f32 * 255.0);
    let mut ssim_sum = 0.0f32;
    let mut blocks = 0u32;

    let mut y = 0usize;
    while y + 8 <= IMG_H {
        let mut x = 0usize;
        while x + 8 <= IMG_W {
            let mut mx = 0.0f32;
            let mut my = 0.0f32;
            for r in 0..8 {
                for c in 0..8 {
                    let idx = (y + r) * IMG_W + (x + c);
                    mx += reference[idx];
                    my += test[idx];
                }
            }
            mx *= 1.0 / 64.0;
            my *= 1.0 / 64.0;

            let mut vx = 0.0f32;
            let mut vy = 0.0f32;
            let mut cov = 0.0f32;
            for r in 0..8 {
                for c in 0..8 {
                    let idx = (y + r) * IMG_W + (x + c);
                    let dx = reference[idx] - mx;
                    let dy = test[idx] - my;
                    vx += dx * dx;
                    vy += dy * dy;
                    cov += dx * dy;
                }
            }
            vx *= 1.0 / 63.0;
            vy *= 1.0 / 63.0;
            cov *= 1.0 / 63.0;

            let num = (2.0 * mx * my + c1) * (2.0 * cov + c2);
            let den = (mx * mx + my * my + c1) * (vx + vy + c2);
            ssim_sum += num / den;
            blocks += 1;
            x += 4;
        }
        y += 4;
    }

    ssim_sum / (blocks as f32)
}
