#![no_std]

extern crate alloc;

mod alloc_bump;
mod forest;
mod itree;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{cos, fabs, log, round, sin, sqrt};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::Xxh64;

use alloc_bump::reset_heap;
use forest::IsolationForest;
use itree::avg_bst_path_length;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn uniform01(rng: &mut ChaCha8Rng) -> f64 {
    let v = (rng.next_u64() >> 11).max(1);
    (v as f64) * (1.0 / ((1u64 << 53) as f64))
}

/// Box-Muller standard normal variate.
fn randn(rng: &mut ChaCha8Rng) -> f64 {
    let u1 = uniform01(rng);
    let u2 = uniform01(rng);
    sqrt(-2.0 * log(u1)) * cos(core::f64::consts::TAU * u2)
}

fn verify_kat() -> bool {
    // 1. Verify Euler-Mascheroni path normalizer c(n)
    if fabs(avg_bst_path_length(1) - 0.0) > 1e-12 {
        return false;
    }
    if fabs(avg_bst_path_length(2) - 1.0) > 1e-12 {
        return false;
    }
    // c(256) = 2*(ln(255) + 0.57721566...) - 2*255/256 ~= 10.24477
    let c256 = avg_bst_path_length(256);
    if c256 < 10.2 || c256 > 10.3 {
        return false;
    }

    // 2. Small synthetic fixture: 60 tight normal points around origin + 4 far outliers
    let dims = 4usize;
    let n = 64usize;
    let mut data = vec![0.0f64; n * dims];
    let mut rng = ChaCha8Rng::seed_from_u64(0xCAFE_BABE_1234);
    for i in 0..60 {
        for d in 0..dims {
            data[i * dims + d] = randn(&mut rng) * 0.25;
        }
    }
    for i in 60..64 {
        let sign = if (i & 1) == 0 { 1.0 } else { -1.0 };
        for d in 0..dims {
            data[i * dims + d] = sign * (7.5 + (d as f64));
        }
    }

    let forest = IsolationForest::fit(&data, n, dims, 32, 32, 0x9988_7766);
    let scores = forest.score_batch(&data, n);

    let mut mean_inlier = 0.0;
    for &s in &scores[..60] {
        if !(0.0..=1.0).contains(&s) {
            return false;
        }
        mean_inlier += s;
    }
    mean_inlier /= 60.0;

    let mut mean_outlier = 0.0;
    for &s in &scores[60..] {
        if !(0.0..=1.0).contains(&s) {
            return false;
        }
        mean_outlier += s;
    }
    mean_outlier /= 4.0;

    // Outliers must clearly separate above normal cluster points
    mean_outlier > 0.65 && mean_outlier > mean_inlier + 0.18
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_kat() {
        return 0xDEAD_0001;
    }

    // Main benchmark workload: 512 samples x 8 features
    // 2 normal clusters + subspace anomalies + global extreme anomalies
    let num_samples = 512usize;
    let dims = 8usize;
    let mut data = vec![0.0f64; num_samples * dims];
    let mut rng = ChaCha8Rng::seed_from_u64(0x1501_A710_F04E_5701);

    for i in 0..num_samples {
        let row = &mut data[i * dims..(i + 1) * dims];
        if i < 240 {
            // Cluster A centered at (+2, -1, +0.5, ...)
            for d in 0..dims {
                let center = if (d & 1) == 0 { 2.0 } else { -1.0 };
                row[d] = center + randn(&mut rng) * 0.55;
            }
        } else if i < 480 {
            // Cluster B centered at (-2.5, +2.0, ...)
            for d in 0..dims {
                let center = if (d & 1) == 0 { -2.5 } else { 2.0 };
                let phase = sin((i as f64) * 0.03 + (d as f64) * 0.7) * 0.2;
                row[d] = center + phase + randn(&mut rng) * 0.60;
            }
        } else if i < 496 {
            // Subspace anomalies (normal in half the dims, shifted in remaining dims)
            for d in 0..dims {
                if d < 4 {
                    row[d] = randn(&mut rng) * 0.4;
                } else {
                    row[d] = 6.5 + randn(&mut rng) * 0.3;
                }
            }
        } else {
            // Global point anomalies
            for d in 0..dims {
                let s = if ((i + d) & 1) == 0 { 1.0 } else { -1.0 };
                row[d] = s * (9.0 + (d as f64) * 0.5) + randn(&mut rng) * 0.2;
            }
        }
    }

    let forest = IsolationForest::fit(&data, num_samples, dims, 64, 128, 0x4242_1337_ABCD_EF01);
    let scores = forest.score_batch(&data, num_samples);

    // Rank indices by descending anomaly score (partial sort top-32)
    let mut ranked: Vec<(usize, f64)> = scores.iter().copied().enumerate().collect();
    ranked.sort_by(|a, b| b.1.total_cmp(&a.1));

    // Compute precision@32 against ground-truth anomalies (indices >= 480)
    let mut hits_at_32 = 0u32;
    for &(idx, _) in &ranked[..32] {
        if idx >= 480 {
            hits_at_32 += 1;
        }
    }

    let mut hasher = Xxh64::new(0x1F04_E575_A110_C0DE);
    hasher.update(&(forest.total_nodes() as u64).to_le_bytes());
    hasher.update(&hits_at_32.to_le_bytes());

    for &s in &scores {
        let q = round(s * 1_048_576.0) as i64;
        hasher.update(&q.to_le_bytes());
    }
    for &(idx, s) in &ranked[..32] {
        hasher.update(&(idx as u32).to_le_bytes());
        let q = round(s * 1_048_576.0) as i64;
        hasher.update(&q.to_le_bytes());
    }

    hasher.digest()
}
