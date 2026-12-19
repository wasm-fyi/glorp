mod cavitation;
mod foil_geom;
mod vortex_lattice;

use cavitation::compute_loads_and_cavitation;
use foil_geom::build_hydrofoil_mesh;
use glam::Vec3;
use vortex_lattice::{
    assemble_aic, shed_and_convect_wake, solve_dense_linear, wake_induced_velocity, WakeRing,
};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "env")]
extern "C" {
    fn foil_wake_tail_energy(n: i32, seed: f32) -> f32;
}

#[inline]
fn quant_f32(v: f32, scale: f64) -> u64 {
    if !v.is_finite() {
        return 0;
    }
    let s = (v as f64) * scale;
    let clamped = s.clamp(-1e15, 1e15);
    libm::round(clamped) as i64 as u64
}

fn run_flutter_cavitation_scenario(
    speed_mps: f32,
    alpha_mean_deg: f32,
    pitch_amp_deg: f32,
    heave_amp_m: f32,
    sigma: f32,
    steps: usize,
    seed_salt: u64,
) -> u64 {
    let mut mesh = build_hydrofoil_mesh(10, 4, 4.2, 0.52, 0.28, 18.0, 6.0, 0.025);
    let rc2 = (0.04 * mesh.mean_chord) * (0.04 * mesh.mean_chord);
    let aic = assemble_aic(&mesh, rc2);
    let n = mesh.panels.len();

    let mut wake: Vec<WakeRing> = Vec::with_capacity(20 * mesh.n_span);
    let dt = 0.012f32;
    let omega = 18.0f32; // flutter frequency rad/s

    let mut words: Vec<u64> = Vec::with_capacity(steps * 8 + 8);
    words.push(seed_salt);
    words.push(n as u64);

    let mut total_cav_events: u64 = 0;

    for step in 0..steps {
        let t = (step as f32) * dt;
        let alpha_deg = alpha_mean_deg + pitch_amp_deg * libm::sinf(omega * t);
        let alpha_rad = alpha_deg.to_radians();
        let heave_vel_z = heave_amp_m * omega * libm::cosf(omega * t);

        let u_inf = Vec3::new(
            speed_mps * libm::cosf(alpha_rad),
            0.0,
            speed_mps * libm::sinf(alpha_rad),
        );

        let mut rhs = vec![0.0f32; n];
        for i in 0..n {
            let p = &mesh.panels[i];
            let v_wake = wake_induced_velocity(p.collocation, &wake, rc2);
            // Kinematic boundary condition: (U_inf + v_wake + v_heave) . n = 0
            let v_rel = u_inf + v_wake + Vec3::new(0.0, 0.0, -heave_vel_z);
            rhs[i] = -v_rel.dot(p.normal);
        }

        let gamma_new = solve_dense_linear(&aic, &rhs, n);
        for i in 0..n {
            mesh.panels[i].prev_gamma = mesh.panels[i].gamma;
            mesh.panels[i].gamma = gamma_new[i];
        }

        let metrics =
            compute_loads_and_cavitation(&mut mesh, &wake, u_inf, alpha_rad, sigma, dt, rc2);
        total_cav_events += metrics.cavitating_panels as u64;

        shed_and_convect_wake(&mesh, &mut wake, u_inf, dt, 14, rc2);

        if step % 3 == 0 || step + 1 == steps {
            let tail_e = unsafe { foil_wake_tail_energy(wake.len().min(64) as i32, metrics.cl.abs() + 0.1) };
            words.push(quant_f32(metrics.cl, 1e5));
            words.push(quant_f32(metrics.cdi, 1e6));
            words.push(quant_f32(metrics.cm, 1e5));
            words.push(quant_f32(metrics.min_cp, 1e5));
            words.push(quant_f32(metrics.cavity_area_frac, 1e5));
            words.push(quant_f32(metrics.cavity_volume, 1e7));
            words.push(quant_f32(tail_e, 1e5));
        }
    }

    words.push(total_cav_events);
    words.push(wake.len() as u64);

    let bytes = unsafe {
        core::slice::from_raw_parts(
            words.as_ptr() as *const u8,
            words.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh64(bytes, seed_salt)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // Scenario 1: AC75 foiling at 42 knots (21.6 m/s) with mild flutter & cavitation onset
    let h1 = run_flutter_cavitation_scenario(21.6, 4.2, 2.8, 0.06, 0.55, 20, 0xAC75_0001);
    // Scenario 2: High-speed 50 knots (25.7 m/s) surge with deep sheet cavitation & vapor limiter
    let h2 = run_flutter_cavitation_scenario(25.7, 5.6, 3.4, 0.08, 0.36, 18, 0xAC75_0002);

    let pair = [h1, h2];
    let bytes = unsafe {
        core::slice::from_raw_parts(pair.as_ptr() as *const u8, core::mem::size_of::<[u64; 2]>())
    };
    xxh64(bytes, 0xF011_CA71)
}
