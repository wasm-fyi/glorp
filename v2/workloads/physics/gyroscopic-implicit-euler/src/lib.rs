mod inertia;
mod integrator;
mod scenes;

use core::arch::wasm32::{f32x4_mul, f32x4_splat, i32x4_extract_lane, i32x4_trunc_sat_f32x4, v128, v128_load};
use glam::{Quat, Vec3A};
use inertia::GyroBody;
use integrator::{step_explicit_gyro, step_implicit_gyro};
use scenes::{run_dzhanibekov_ensemble, run_precessing_tops, run_reaction_wheel_satellites};

const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(FNV_PRIME)
}

#[inline]
fn hash_vec4_sat(mut h: u64, data: &[f32; 4], scale: f32) -> u64 {
    unsafe {
        let v: v128 = v128_load(data.as_ptr() as *const v128);
        let scaled = f32x4_mul(v, f32x4_splat(scale));
        let q = i32x4_trunc_sat_f32x4(scaled);
        h = fnv1a64(h, i32x4_extract_lane::<0>(q) as u32 as u64);
        h = fnv1a64(h, i32x4_extract_lane::<1>(q) as u32 as u64);
        h = fnv1a64(h, i32x4_extract_lane::<2>(q) as u32 as u64);
        h = fnv1a64(h, i32x4_extract_lane::<3>(q) as u32 as u64);
    }
    h
}

fn self_check_energy_stability() -> u64 {
    let base = GyroBody {
        quat: Quat::IDENTITY,
        omega_body: Vec3A::new(1.5, 18.0, 2.2),
        inertia_diag: Vec3A::new(120.0, 12.0, 1.0),
        rotor_bias_body: Vec3A::ZERO,
        com_offset_body: Vec3A::ZERO,
        mass: 1.0,
    };
    let e0 = base.kinetic_energy();
    let l0 = base.angular_momentum_world().length();

    // 1. Coarse-timestep stability (120 Hz): explicit Euler blows up, implicit stays bounded
    let mut imp_coarse = base;
    let mut exp_coarse = base;
    for _ in 0..80 {
        step_implicit_gyro(&mut imp_coarse, Vec3A::ZERO, 1.0 / 120.0, 1);
        step_explicit_gyro(&mut exp_coarse, 1.0 / 120.0);
    }
    let e_imp_coarse = imp_coarse.kinetic_energy();
    let e_exp_coarse = exp_coarse.kinetic_energy();
    if !e_imp_coarse.is_finite() { return 0xDEAD0010; }
    if e_imp_coarse > e0 * 1.01 { return 0xDEAD_0001_0000_0000 | (e_imp_coarse as u32 as u64); }
    if e_imp_coarse <= 0.0 { return 0xDEAD0019; }
    if e_exp_coarse.is_finite() && e_exp_coarse <= e0 * 2.0 {
        return 0xDEAD0012;
    }

    // 2. Fine-timestep conservation (720 Hz): implicit remains strictly passive and bounded
    let mut imp_fine = base;
    for _ in 0..180 {
        step_implicit_gyro(&mut imp_fine, Vec3A::ZERO, 1.0 / 720.0, 1);
    }
    let e_imp_fine = imp_fine.kinetic_energy();
    let l_imp_fine = imp_fine.angular_momentum_world().length();
    if !e_imp_fine.is_finite() || e_imp_fine > e0 * 1.01 || e_imp_fine < e0 * 0.20 {
        return 0xDEAD0013;
    }
    if !l_imp_fine.is_finite() || l_imp_fine > l0 * 1.01 || l_imp_fine < l0 * 0.40 {
        return 0xDEAD0014;
    }
    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let sc = self_check_energy_stability();
    if sc != 0 {
        return sc;
    }

    let mut all_bodies: Vec<GyroBody> = Vec::with_capacity(64);
    let (max_e_ratio, max_l_drift) = run_dzhanibekov_ensemble(&mut all_bodies);
    if !max_e_ratio.is_finite() || max_e_ratio > 1.02 || !max_l_drift.is_finite() || max_l_drift > 0.99 {
        return 0xDEAD0002;
    }

    let max_top_omega = run_precessing_tops(&mut all_bodies);
    if !max_top_omega.is_finite() || max_top_omega > 600.0 {
        return 0xDEAD0003;
    }

    run_reaction_wheel_satellites(&mut all_bodies);

    let mut h = FNV_OFFSET;
    h = fnv1a64(h, all_bodies.len() as u64);
    let diag = [max_e_ratio, max_l_drift, max_top_omega, 0.0];
    h = hash_vec4_sat(h, &diag, 10000.0);

    for b in &all_bodies {
        let w_arr = [b.omega_body.x, b.omega_body.y, b.omega_body.z, b.kinetic_energy()];
        let q_arr = b.quat.to_array();
        h = hash_vec4_sat(h, &w_arr, 1000.0);
        h = hash_vec4_sat(h, &q_arr, 100000.0);
    }
    h
}
