use nalgebra::SVector;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub const STATE_DIM: usize = 4;

pub struct OdeDataset {
    pub z0: Vec<SVector<f32, STATE_DIM>>,
    pub z1_target: Vec<SVector<f32, STATE_DIM>>,
}

#[inline]
fn next_f32(rng: &mut ChaCha8Rng) -> f32 {
    let bits = rng.next_u64() >> 40;
    (bits as f32) / 16777216.0
}

/// True ground-truth nonlinear damped coupled oscillator flow:
///   dz0/dt = -0.35 * z0 + 1.15 * z1 - 0.12 * z0 * z2^2
///   dz1/dt = -1.15 * z0 - 0.28 * z1 + 0.18 * sin(z3)
///   dz2/dt = -0.25 * z2 + 0.90 * z3 - 0.10 * z2^3
///   dz3/dt = -0.90 * z2 - 0.22 * z3 + 0.15 * cos(z0)
fn true_flow(z: &SVector<f32, STATE_DIM>, t: f32) -> SVector<f32, STATE_DIM> {
    let mod_t = 1.0f32 + 0.15f32 * libm::sinf(core::f32::consts::PI * t);
    SVector::<f32, STATE_DIM>::new(
        mod_t * (-0.35 * z[0] + 1.15 * z[1] - 0.12 * z[0] * z[2] * z[2]),
        mod_t * (-1.15 * z[0] - 0.28 * z[1] + 0.18 * libm::sinf(z[3])),
        mod_t * (-0.25 * z[2] + 0.90 * z[3] - 0.10 * z[2] * z[2] * z[2]),
        mod_t * (-0.90 * z[2] - 0.22 * z[3] + 0.15 * libm::cosf(z[0])),
    )
}

fn integrate_true_rk4(z0: SVector<f32, STATE_DIM>, steps: usize) -> SVector<f32, STATE_DIM> {
    let h = 1.0f32 / (steps as f32);
    let mut z = z0;
    let mut t = 0.0f32;
    for _ in 0..steps {
        let k1 = true_flow(&z, t);
        let k2 = true_flow(&(z + k1 * (0.5 * h)), t + 0.5 * h);
        let k3 = true_flow(&(z + k2 * (0.5 * h)), t + 0.5 * h);
        let k4 = true_flow(&(z + k3 * h), t + h);
        z += (k1 + k2 * 2.0 + k3 * 2.0 + k4) * (h / 6.0);
        t += h;
    }
    z
}

pub fn synthesize_flow_dataset(num_samples: usize, seed: u64) -> OdeDataset {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut z0 = Vec::with_capacity(num_samples);
    let mut z1_target = Vec::with_capacity(num_samples);

    for i in 0..num_samples {
        let angle = (i as f32) * 0.23 + next_f32(&mut rng) * 0.35;
        let radius = 0.55 + 0.75 * next_f32(&mut rng);
        let s = SVector::<f32, STATE_DIM>::new(
            radius * libm::cosf(angle),
            radius * libm::sinf(angle),
            0.5 * (next_f32(&mut rng) - 0.5) * 2.0,
            0.5 * libm::sinf(angle * 1.7 + 0.4),
        );
        let target = integrate_true_rk4(s, 16);
        z0.push(s);
        z1_target.push(target);
    }

    OdeDataset { z0, z1_target }
}
