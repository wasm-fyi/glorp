//! Clerc constriction-factor Particle Swarm Optimization with local ring topology.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

use crate::objectives::{eval_objective, ObjectiveKind};

pub struct PsoResult {
    pub best_fitness: f64,
    pub best_pos: Vec<f64>,
    pub evals: u64,
    pub improvements: u64,
}

struct SwarmState {
    n_particles: usize,
    dim: usize,
    bound: f64,
    vmax: f64,
    chi: f64,
    c1: f64,
    c2: f64,
    ring_radius: usize,
    kind: ObjectiveKind,
    pos: Vec<f64>,
    vel: Vec<f64>,
    pbest_pos: Vec<f64>,
    pbest_fit: Vec<f64>,
    gbest_pos: Vec<f64>,
    gbest_fit: f64,
    r1_buf: Vec<f64>,
    r2_buf: Vec<f64>,
    rng: ChaCha8Rng,
    evals: u64,
    improvements: u64,
}

#[inline]
fn next_unit_f64(rng: &mut ChaCha8Rng) -> f64 {
    let bits = rng.next_u64() >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

/// Update one particle's velocity and position using Wasm 3.0 relaxed-SIMD.
#[inline]
fn update_particle_simd(
    pos: &mut [f64],
    vel: &mut [f64],
    pbest: &[f64],
    lbest: &[f64],
    r1: &[f64],
    r2: &[f64],
    chi: f64,
    c1: f64,
    c2: f64,
    vmax: f64,
    bound: f64,
) {
    let dim = pos.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vchi = f64x2_splat(chi);
        let vc1 = f64x2_splat(c1);
        let vc2 = f64x2_splat(c2);
        let vvmax = f64x2_splat(vmax);
        let vvmin = f64x2_splat(-vmax);
        let vhi = f64x2_splat(bound);
        let vlo = f64x2_splat(-bound);

        let mut j = 0;
        while j + 2 <= dim {
            let vx = v128_load(pos.as_ptr().add(j) as *const v128);
            let vv = v128_load(vel.as_ptr().add(j) as *const v128);
            let vp = v128_load(pbest.as_ptr().add(j) as *const v128);
            let vl = v128_load(lbest.as_ptr().add(j) as *const v128);
            let vr1 = v128_load(r1.as_ptr().add(j) as *const v128);
            let vr2 = v128_load(r2.as_ptr().add(j) as *const v128);

            let dp = f64x2_sub(vp, vx);
            let dl = f64x2_sub(vl, vx);
            let cog = f64x2_mul(vc1, vr1);
            let soc = f64x2_mul(vc2, vr2);

            let sum1 = f64x2_relaxed_madd(cog, dp, vv);
            let sum2 = f64x2_relaxed_madd(soc, dl, sum1);
            let v_raw = f64x2_mul(vchi, sum2);
            let v_clamped = f64x2_relaxed_min(f64x2_relaxed_max(v_raw, vvmin), vvmax);

            let x_raw = f64x2_add(vx, v_clamped);
            let x_clamped = f64x2_relaxed_min(f64x2_relaxed_max(x_raw, vlo), vhi);

            // Dampen velocity on boundary hit
            let hit_hi = f64x2_gt(x_raw, vhi);
            let hit_lo = f64x2_lt(x_raw, vlo);
            let hit = v128_or(hit_hi, hit_lo);
            let v_damp = f64x2_mul(v_clamped, f64x2_splat(-0.5));
            let v_final = v128_bitselect(v_damp, v_clamped, hit);

            v128_store(vel.as_mut_ptr().add(j) as *mut v128, v_final);
            v128_store(pos.as_mut_ptr().add(j) as *mut v128, x_clamped);
            j += 2;
        }
        while j < dim {
            let v_raw = chi
                * (vel[j]
                    + c1 * r1[j] * (pbest[j] - pos[j])
                    + c2 * r2[j] * (lbest[j] - pos[j]));
            let mut v_new = v_raw.max(-vmax).min(vmax);
            let x_raw = pos[j] + v_new;
            let x_new = if x_raw > bound {
                v_new *= -0.5;
                bound
            } else if x_raw < -bound {
                v_new *= -0.5;
                -bound
            } else {
                x_raw
            };
            vel[j] = v_new;
            pos[j] = x_new;
            j += 1;
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        for j in 0..dim {
            let v_raw = chi
                * (vel[j]
                    + c1 * r1[j] * (pbest[j] - pos[j])
                    + c2 * r2[j] * (lbest[j] - pos[j]));
            let mut v_new = v_raw.max(-vmax).min(vmax);
            let x_raw = pos[j] + v_new;
            let x_new = if x_raw > bound {
                v_new *= -0.5;
                bound
            } else if x_raw < -bound {
                v_new *= -0.5;
                -bound
            } else {
                x_raw
            };
            vel[j] = v_new;
            pos[j] = x_new;
        }
    }
}

/// Tail-recursive PSO generation driver (emits Wasm 3.0 `return_call` under `+tail-call`).
#[inline(never)]
fn step_generations(state: &mut SwarmState, remaining: u32) {
    if remaining == 0 {
        return;
    }
    let n = state.n_particles;
    let d = state.dim;

    // Identify local ring-topology best neighbor index for every particle
    let mut lbest_idx = vec![0usize; n];
    for i in 0..n {
        let mut best_k = i;
        let mut best_f = state.pbest_fit[i];
        for off in 1..=state.ring_radius {
            let left = (i + n - off) % n;
            if state.pbest_fit[left] < best_f {
                best_f = state.pbest_fit[left];
                best_k = left;
            }
            let right = (i + off) % n;
            if state.pbest_fit[right] < best_f {
                best_f = state.pbest_fit[right];
                best_k = right;
            }
        }
        lbest_idx[i] = best_k;
    }

    for i in 0..n {
        for j in 0..d {
            state.r1_buf[j] = next_unit_f64(&mut state.rng);
            state.r2_buf[j] = next_unit_f64(&mut state.rng);
        }
        let off = i * d;
        let l_off = lbest_idx[i] * d;

        // Copy lbest slice (to satisfy borrow checker cleanly when l_off == off)
        let lbest_copy: Vec<f64> = state.pbest_pos[l_off..l_off + d].to_vec();

        update_particle_simd(
            &mut state.pos[off..off + d],
            &mut state.vel[off..off + d],
            &state.pbest_pos[off..off + d],
            &lbest_copy,
            &state.r1_buf,
            &state.r2_buf,
            state.chi,
            state.c1,
            state.c2,
            state.vmax,
            state.bound,
        );

        let f = eval_objective(state.kind, &state.pos[off..off + d]);
        state.evals += 1;
        if f < state.pbest_fit[i] {
            state.pbest_fit[i] = f;
            state.pbest_pos[off..off + d].copy_from_slice(&state.pos[off..off + d]);
            if f < state.gbest_fit {
                state.gbest_fit = f;
                state.gbest_pos.copy_from_slice(&state.pos[off..off + d]);
                state.improvements += 1;
            }
        }
    }

    step_generations(state, remaining - 1);
}

pub fn run_pso(
    kind: ObjectiveKind,
    dim: usize,
    n_particles: usize,
    iters: u32,
    ring_radius: usize,
    seed: u64,
) -> PsoResult {
    let c1 = 2.05_f64;
    let c2 = 2.05_f64;
    let phi = c1 + c2;
    let chi = 2.0 / (2.0 - phi - (phi * phi - 4.0 * phi).sqrt()).abs();
    let bound = kind.bounds();
    let vmax = 0.25 * bound;

    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut pos = vec![0.0_f64; n_particles * dim];
    let mut vel = vec![0.0_f64; n_particles * dim];
    let mut pbest_pos = vec![0.0_f64; n_particles * dim];
    let mut pbest_fit = vec![f64::INFINITY; n_particles];
    let mut gbest_pos = vec![0.0_f64; dim];
    let mut gbest_fit = f64::INFINITY;

    for i in 0..n_particles {
        let off = i * dim;
        for j in 0..dim {
            let u = next_unit_f64(&mut rng);
            let v = next_unit_f64(&mut rng);
            pos[off + j] = (u * 2.0 - 1.0) * bound;
            vel[off + j] = (v * 2.0 - 1.0) * vmax * 0.5;
        }
        let f = eval_objective(kind, &pos[off..off + dim]);
        pbest_fit[i] = f;
        pbest_pos[off..off + dim].copy_from_slice(&pos[off..off + dim]);
        if f < gbest_fit {
            gbest_fit = f;
            gbest_pos.copy_from_slice(&pos[off..off + dim]);
        }
    }

    let mut state = SwarmState {
        n_particles,
        dim,
        bound,
        vmax,
        chi,
        c1,
        c2,
        ring_radius,
        kind,
        pos,
        vel,
        pbest_pos,
        pbest_fit,
        gbest_pos,
        gbest_fit,
        r1_buf: vec![0.0; dim],
        r2_buf: vec![0.0; dim],
        rng,
        evals: n_particles as u64,
        improvements: 1,
    };

    step_generations(&mut state, iters);

    PsoResult {
        best_fitness: state.gbest_fit,
        best_pos: state.gbest_pos,
        evals: state.evals,
        improvements: state.improvements,
    }
}
