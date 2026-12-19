use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub const NUM_CLASSES: usize = 6;
pub const FEAT_DIM: usize = 24;
pub const TRAIN_PER_CLASS: usize = 80;
pub const TEST_PER_CLASS: usize = 40;

pub struct Dataset {
    pub train_x: Vec<f32>,
    pub train_y: Vec<usize>,
    pub test_x: Vec<f32>,
    pub test_y: Vec<usize>,
}

#[inline]
fn next_uniform(rng: &mut ChaCha8Rng) -> f64 {
    let bits = rng.next_u64() >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

fn next_normal(rng: &mut ChaCha8Rng) -> f64 {
    let u1 = next_uniform(rng).max(1e-12);
    let u2 = next_uniform(rng);
    let r = libm::sqrt(-2.0 * libm::log(u1));
    let theta = 2.0 * core::f64::consts::PI * u2;
    r * libm::cos(theta)
}

pub fn synthesize_multiclass_dataset(seed: u64) -> Dataset {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);

    // Construct orthonormal-ish discriminative class centroids in FEAT_DIM
    let mut class_means = vec![0.0f64; NUM_CLASSES * FEAT_DIM];
    for c in 0..NUM_CLASSES {
        for d in 0..FEAT_DIM {
            let angle = (c as f64 + 1.0) * 0.73 * (d as f64 + 1.0) * 0.29;
            let base = if d < NUM_CLASSES * 2 {
                1.65 * libm::sin(angle) + 0.85 * libm::cos(0.41 * (c as f64) + 0.19 * (d as f64))
            } else {
                0.22 * libm::sin(angle * 0.5)
            };
            class_means[c * FEAT_DIM + d] = base;
        }
    }

    // Shared correlated noise mixing matrix L_cov (lower-triangular Toeplitz + harmonic coupling)
    let mut cov_mix = vec![0.0f64; FEAT_DIM * FEAT_DIM];
    for i in 0..FEAT_DIM {
        cov_mix[i * FEAT_DIM + i] = 0.75;
        for j in 0..i {
            let diff = (i - j) as f64;
            cov_mix[i * FEAT_DIM + j] = 0.38 * libm::exp(-0.22 * diff) * libm::cos(0.35 * diff);
        }
    }

    let n_train = NUM_CLASSES * TRAIN_PER_CLASS;
    let n_test = NUM_CLASSES * TEST_PER_CLASS;
    let mut train_x = vec![0.0f32; n_train * FEAT_DIM];
    let mut train_y = Vec::with_capacity(n_train);
    let mut test_x = vec![0.0f32; n_test * FEAT_DIM];
    let mut test_y = Vec::with_capacity(n_test);

    let mut sample_into = |c: usize, out: &mut [f32], offset: usize| {
        let mut z = [0.0f64; FEAT_DIM];
        for d in 0..FEAT_DIM {
            z[d] = next_normal(&mut rng);
        }
        let c_scale = 0.85 + 0.08 * (c as f64);
        for i in 0..FEAT_DIM {
            let mut acc = class_means[c * FEAT_DIM + i];
            for j in 0..=i {
                acc += c_scale * cov_mix[i * FEAT_DIM + j] * z[j];
            }
            out[offset + i] = acc as f32;
        }
    };

    for c in 0..NUM_CLASSES {
        for s in 0..TRAIN_PER_CLASS {
            let idx = (c * TRAIN_PER_CLASS + s) * FEAT_DIM;
            sample_into(c, &mut train_x, idx);
            train_y.push(c);
        }
        for s in 0..TEST_PER_CLASS {
            let idx = (c * TEST_PER_CLASS + s) * FEAT_DIM;
            sample_into(c, &mut test_x, idx);
            test_y.push(c);
        }
    }

    Dataset {
        train_x,
        train_y,
        test_x,
        test_y,
    }
}
