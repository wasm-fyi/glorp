//! particle-swarm-pso: Clerc Constriction-Factor Particle Swarm Optimization with Ring Topology.

mod objectives;
mod pso;

use xxhash_rust::xxh64::xxh64;

use crate::objectives::{eval_objective, ObjectiveKind};
use crate::pso::run_pso;

fn run_case(
    kind: ObjectiveKind,
    dim: usize,
    n_particles: usize,
    iters: u32,
    ring_radius: usize,
    seed: u64,
    max_tol: f64,
    acc: u64,
) -> u64 {
    let res = run_pso(kind, dim, n_particles, iters, ring_radius, seed);
    let check_fit = eval_objective(kind, &res.best_pos);
    if !res.best_fitness.is_finite() || (res.best_fitness - check_fit).abs() > 1e-9 {
        core::arch::wasm32::unreachable();
    }
    if res.best_fitness > max_tol {
        core::arch::wasm32::unreachable();
    }

    let q_fit = (res.best_fitness * 1e4).round() as i64;
    let mut bytes = Vec::with_capacity(24 + res.best_pos.len() * 8);
    bytes.extend_from_slice(&(q_fit as u64).to_le_bytes());
    bytes.extend_from_slice(&res.evals.to_le_bytes());
    bytes.extend_from_slice(&res.improvements.to_le_bytes());
    for &x in &res.best_pos {
        let qx = (x * 1e3).round() as i64;
        bytes.extend_from_slice(&(qx as u64).to_le_bytes());
    }
    xxh64(&bytes, acc ^ 0x9E37_79B9_7F4A_7C15)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h = 0x5053_4F33_0000_0001_u64;
    // 1. Sphere D=16 (unimodal baseline -> near-zero)
    h = run_case(ObjectiveKind::Sphere, 16, 44, 280, 2, 0x1111_2222_3333_4444, 1e-2, h);
    // 2. Rastrigin D=8 (highly multimodal)
    h = run_case(ObjectiveKind::Rastrigin, 8, 48, 280, 2, 0x2222_3333_4444_5555, 12.0, h);
    // 3. Rosenbrock D=8 (narrow curved valley)
    h = run_case(ObjectiveKind::Rosenbrock, 8, 48, 300, 2, 0x3333_4444_5555_6666, 12.0, h);
    // 4. Ackley D=12 (deep multimodal basin)
    h = run_case(ObjectiveKind::Ackley, 12, 44, 280, 2, 0x4444_5555_6666_7777, 0.5, h);
    // 5. Griewank D=12
    h = run_case(ObjectiveKind::Griewank, 12, 44, 280, 2, 0x5555_6666_7777_8888, 0.5, h);
    h
}
