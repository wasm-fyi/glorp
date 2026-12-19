use glam::Vec3;

use crate::foil_geom::HydrofoilMesh;
use crate::vortex_lattice::{ring_induced_unit, wake_induced_velocity, WakeRing};

#[link(wasm_import_module = "env")]
extern "C" {
    fn foil_cavitation_branch_hint(cp_neg: f32, sigma: f32, alpha: f32) -> i32;
}

pub struct FoilAeroMetrics {
    pub cl: f32,
    pub cdi: f32,
    pub cm: f32,
    pub min_cp: f32,
    pub cavity_area_frac: f32,
    pub cavity_volume: f32,
    pub cavitating_panels: u32,
}

/// Computes unsteady Bernoulli pressure distribution, lift/drag/moment coefficients,
/// and vapor-pressure cavitation inception / sheet cavity extent (`-Cp > sigma`).
pub fn compute_loads_and_cavitation(
    mesh: &mut HydrofoilMesh,
    wake: &[WakeRing],
    u_inf: Vec3,
    alpha_rad: f32,
    sigma: f32,
    dt: f32,
    rc2: f32,
) -> FoilAeroMetrics {
    let u_mag = u_inf.length();
    let q_dyn = 0.5 * u_mag * u_mag;
    let n_span = mesh.n_span;
    let n_chord = mesh.n_chord;

    let mut total_area = 0.0f32;
    let mut total_lift = 0.0f32;
    let mut total_drag_i = 0.0f32;
    let mut total_moment = 0.0f32;
    let mut min_cp = 1.0f32;
    let mut cav_area = 0.0f32;
    let mut cav_vol = 0.0f32;
    let mut cav_count = 0u32;

    // Lift direction perpendicular to freestream in X-Z plane
    let e_drag = u_inf.normalize();
    let e_lift = Vec3::new(-e_drag.z, 0.0, e_drag.x).normalize();

    for is in 0..n_span {
        for ic in 0..n_chord {
            let idx = is * n_chord + ic;
            let p = mesh.panels[idx];

            // Tangential jump delta_gamma along chord
            let gamma_up = if ic == 0 {
                0.0
            } else {
                mesh.panels[is * n_chord + (ic - 1)].gamma
            };
            let d_gamma = p.gamma - gamma_up;
            let d_gamma_dt = (p.gamma - p.prev_gamma) / dt;

            // Local velocity at panel collocation from freestream + wake
            let v_wake = wake_induced_velocity(p.collocation, wake, rc2);
            // Also include local downwash from all bound vortex rings
            let mut v_bound = Vec3::ZERO;
            for j in 0..mesh.panels.len() {
                v_bound += ring_induced_unit(p.collocation, &mesh.panels[j].corners, rc2)
                    * mesh.panels[j].gamma;
            }
            let v_loc = u_inf + v_wake + v_bound;

            // Unsteady Bernoulli delta_p / rho = (v_loc . chord_hat) * (d_gamma / c_panel) + d_gamma_dt
            let c_len = p.chord_vec.length().max(1e-4);
            let c_hat = p.chord_vec / c_len;
            let dp_over_rho = v_loc.dot(c_hat) * (d_gamma / c_len) + d_gamma_dt;
            let delta_cp = dp_over_rho / q_dyn.max(1e-4);

            // Upper (suction) surface Cp estimate including leading-edge thickness suction peak
            let xi_panel = ((ic as f32) + 0.5) / (n_chord as f32);
            let thickness_suction = -0.26 * libm::expf(-3.5 * xi_panel);
            let mut cp_upper = thickness_suction - 0.58 * delta_cp.max(-0.5);

            // Vapor-pressure cavitation inception & sheet-cavity limiter via Wasm 3.0 branch-hinted guard
            let neg_cp = -cp_upper;
            let is_cav = unsafe { foil_cavitation_branch_hint(neg_cp, sigma, alpha_rad) };
            let mut cav_frac = 0.0f32;
            let mut lift_scale = 1.0f32;

            if is_cav != 0 {
                cav_count += 1;
                let excess = (neg_cp - sigma).max(0.0);
                // Sheet cavity length fraction from partial-cavitation potential theory
                cav_frac = (excess / (sigma + 0.35)).min(1.0);
                // Vapor-pressure limiter clamps suction peak to -sigma, reducing net delta_Cp
                cp_upper = -sigma;
                lift_scale = 1.0 - 0.32 * cav_frac;
                cav_area += p.area * cav_frac;
                cav_vol += p.area * c_len * 0.08 * cav_frac * cav_frac;
            }

            mesh.panels[idx].cp_upper = cp_upper;
            mesh.panels[idx].cavity_frac = cav_frac;
            if cp_upper < min_cp {
                min_cp = cp_upper;
            }

            // Kutta-Joukowski sectional force: dF = rho * (U_loc x span_vec) * d_gamma * lift_scale
            let force_over_rho = v_loc.cross(p.span_vec) * (d_gamma * lift_scale);
            let d_lift = force_over_rho.dot(e_lift);
            let d_drag = (-(v_wake + v_bound).dot(p.normal)) * p.area * delta_cp.abs() * 0.15
                + force_over_rho.dot(e_drag).max(0.0);

            total_lift += d_lift;
            total_drag_i += d_drag;
            total_moment += d_lift * (0.25 * mesh.mean_chord - p.collocation.x);
            total_area += p.area;
        }
    }

    let s_ref = total_area.max(1e-4);
    FoilAeroMetrics {
        cl: total_lift / (q_dyn * s_ref),
        cdi: total_drag_i / (q_dyn * s_ref),
        cm: total_moment / (q_dyn * s_ref * mesh.mean_chord),
        min_cp,
        cavity_area_frac: cav_area / s_ref,
        cavity_volume: cav_vol,
        cavitating_panels: cav_count,
    }
}
