use libm::{cosf, sinf};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub const N_CELLS: usize = 144;
pub const N_GENES: usize = 32; // multiple of 4 for SIMD

pub struct SingleCellCohort {
    pub expr: Vec<f32>, // N_CELLS * N_GENES
    pub true_time: Vec<f32>,
    pub true_branch: Vec<u8>, // 0 = trunk, 1 = branch A, 2 = branch B
}

fn next_normal(rng: &mut ChaCha8Rng) -> f32 {
    let u1 = ((rng.next_u32() >> 8) as f32 + 1.0) / 16777217.0;
    let u2 = ((rng.next_u32() >> 8) as f32) / 16777216.0;
    let r = libm::sqrtf(-2.0 * libm::logf(u1));
    r * cosf(2.0 * core::f32::consts::PI * u2)
}

/// Synthesize a branching single-cell differentiation manifold (Progenitor -> Erythroid / Myeloid)
/// with realistic transcriptional programs, cell-cycle oscillation, and variable cell density.
pub fn synthesize_branching_cohort(seed: u64, skewed_density: bool) -> SingleCellCohort {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut expr = vec![0.0f32; N_CELLS * N_GENES];
    let mut true_time = vec![0.0f32; N_CELLS];
    let mut true_branch = vec![0u8; N_CELLS];

    for i in 0..N_CELLS {
        let (branch, t) = if i < 52 {
            // Progenitor trunk t in [0.0, 0.42]
            let frac = i as f32 / 51.0;
            let t = if skewed_density {
                0.42 * libm::powf(frac, 1.35)
            } else {
                0.42 * frac
            };
            (0u8, t)
        } else if i < 100 {
            // Branch A (Erythroid) t in [0.43, 1.0]
            let frac = (i - 52) as f32 / 47.0;
            let t = 0.43 + 0.57 * frac;
            (1u8, t)
        } else {
            // Branch B (Myeloid) t in [0.43, 0.96]
            let frac = (i - 100) as f32 / 43.0;
            let t = 0.43 + 0.53 * frac;
            (2u8, t)
        };

        true_time[i] = t;
        true_branch[i] = branch;

        let post_bif = if t > 0.42 { (t - 0.42) / 0.58 } else { 0.0 };
        let row = &mut expr[i * N_GENES..(i + 1) * N_GENES];

        for g in 0..N_GENES {
            let signal = match g {
                0..=7 => {
                    // Stemness genes decay smoothly along differentiation
                    3.2 * libm::expf(-3.0 * t) + 0.4 * cosf(0.5 * g as f32 + t)
                }
                8..=15 => {
                    // Shared commitment genes peak near bifurcation
                    let d = (t - 0.44) / 0.24;
                    2.8 * libm::expf(-d * d) + 0.5 * sinf(g as f32 * 0.4 + t * 2.0)
                }
                16..=23 => {
                    // Erythroid lineage program (Branch 1 up, Branch 2 suppressed)
                    if branch == 1 {
                        3.8 * post_bif + 0.3 * sinf(g as f32 * t)
                    } else if branch == 2 {
                        -0.8 * post_bif
                    } else {
                        0.15 * t
                    }
                }
                _ => {
                    // Myeloid lineage program (Branch 2 up, Branch 1 suppressed)
                    if branch == 2 {
                        3.6 * post_bif + 0.3 * cosf(g as f32 * t)
                    } else if branch == 1 {
                        -0.7 * post_bif
                    } else {
                        0.12 * t
                    }
                }
            };

            let cell_cycle = 0.14 * sinf((i as f32) * 0.73 + (g as f32) * 0.41);
            let noise = 0.18 * next_normal(&mut rng);
            row[g] = signal + cell_cycle + noise;
        }
    }

    SingleCellCohort {
        expr,
        true_time,
        true_branch,
    }
}
