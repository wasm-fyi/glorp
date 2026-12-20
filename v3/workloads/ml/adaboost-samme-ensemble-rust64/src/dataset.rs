use alloc::vec;
use alloc::vec::Vec;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub struct Dataset {
    pub n_samples: usize,
    pub n_features: usize,
    pub n_classes: usize,
    /// Row-major features: x[i * n_features + f]
    pub x: Vec<f64>,
    pub y: Vec<u8>,
}

#[inline]
fn uniform_f64(rng: &mut ChaCha8Rng) -> f64 {
    let bits = rng.next_u64() >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

/// Box-Muller deterministic Gaussian sample using libm.
fn normal_f64(rng: &mut ChaCha8Rng) -> f64 {
    let u1 = uniform_f64(rng).max(1e-12);
    let u2 = uniform_f64(rng);
    let r = libm::sqrt(-2.0 * libm::log(u1));
    r * libm::cos(2.0 * core::f64::consts::PI * u2)
}

/// Generates a synthetic multi-class classification benchmark with informative axes,
/// non-linear cross-quadrant interactions, correlated features, and label noise.
pub fn generate_multiclass_dataset(
    n_samples: usize,
    n_features: usize,
    n_classes: usize,
    seed: u64,
) -> Dataset {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut x = vec![0.0; n_samples * n_features];
    let mut y = vec![0u8; n_samples];

    // Class prototypes over the first 4 primary coordinates
    let centers: [[f64; 4]; 4] = [
        [-1.4, -1.2, 0.8, -0.6],
        [1.4, -1.1, -0.9, 0.7],
        [-1.1, 1.5, -0.7, 1.1],
        [1.3, 1.3, 1.1, -1.0],
    ];

    for i in 0..n_samples {
        let base_cls = i % n_classes;
        let row = &mut x[i * n_features..(i + 1) * n_features];
        let c = &centers[base_cls & 3];

        for f in 0..4.min(n_features) {
            row[f] = c[f] + 0.75 * normal_f64(&mut rng);
        }
        // Features 4..6: radial / interaction combinations informative for boosting
        if n_features > 4 {
            row[4] = 0.65 * row[0] * row[1] + 0.45 * normal_f64(&mut rng);
        }
        if n_features > 5 {
            row[5] = 0.55 * (row[2] - row[3]) + 0.50 * normal_f64(&mut rng);
        }
        if n_features > 6 {
            row[6] = libm::sin(row[0] + row[1]) + 0.35 * normal_f64(&mut rng);
        }
        for f in 7..n_features {
            row[f] = 0.9 * normal_f64(&mut rng);
        }

        // Introduce 4% deterministic label perturbation to exercise weight reweighting
        let flip = uniform_f64(&mut rng);
        y[i] = if flip < 0.04 {
            ((base_cls + 1) % n_classes) as u8
        } else {
            base_cls as u8
        };
    }

    Dataset {
        n_samples,
        n_features,
        n_classes,
        x,
        y,
    }
}
