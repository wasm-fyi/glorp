use crate::svd3::sym_eigen_3x3;
use nalgebra::{Matrix3, Vector3};

#[link(wasm_import_module = "plastic_v3")]
extern "C" {
    pub fn plastic_v3_reset();
    pub fn eval_yield_stress(law: i32, sy0: f64, h: f64, alpha: f64) -> f64;
    pub fn guard_jacobian_det(det: f64, min_det: f64) -> f64;
    pub fn archive_elem_state(elem_id: i32, alpha_p: f64, vm_stress: f64);
    pub fn archive_digest(num_elems: i32) -> u64;
}

#[derive(Clone, Copy)]
pub struct PlasticParams {
    pub mu: f64,        // Shear modulus (Pa)
    pub kappa: f64,     // Bulk modulus (Pa)
    pub sigma_y0: f64,  // Initial uniaxial yield stress (Pa)
    pub hard_mod: f64,  // Hardening modulus H (Pa)
    pub hard_law: i32,  // 0 = linear isotropic, 1 = saturation Voce
}

#[derive(Clone, Copy)]
pub struct PlasticState {
    pub be: Matrix3<f64>, // Elastic left Cauchy-Green tensor b_e = F_e * F_e^T
    pub alpha_p: f64,     // Equivalent plastic strain
    pub last_vm: f64,     // Last Von Mises stress
}

impl PlasticState {
    pub fn new() -> Self {
        Self {
            be: Matrix3::identity(),
            alpha_p: 0.0,
            last_vm: 0.0,
        }
    }
}

/// Finite-strain multiplicative J2 (Von Mises) elastoplasticity with Hencky logarithmic strain
/// and radial return mapping in principal stretch space.
pub fn update_hencky_von_mises(
    f_incr: &Matrix3<f64>,
    state: &mut PlasticState,
    mat: &PlasticParams,
) -> (Matrix3<f64>, f64) {
    // Trial elastic left Cauchy-Green tensor: b_e^trial = F_incr * b_e^n * F_incr^T
    let mut be_trial = f_incr * state.be * f_incr.transpose();
    // Symmetrize for numerical exactness
    be_trial = (be_trial + be_trial.transpose()) * 0.5;

    let (eig_vals, vecs) = sym_eigen_3x3(&be_trial);

    // Principal Hencky logarithmic elastic strains: eps_i = 0.5 * ln(lambda_i^2)
    let e0 = 0.5 * libm::log(eig_vals[0].max(1e-6));
    let e1 = 0.5 * libm::log(eig_vals[1].max(1e-6));
    let e2 = 0.5 * libm::log(eig_vals[2].max(1e-6));
    let eps_trial = Vector3::new(e0, e1, e2);

    let tr_eps = eps_trial[0] + eps_trial[1] + eps_trial[2];
    let mean_eps = tr_eps / 3.0;
    let eps_dev = Vector3::new(
        eps_trial[0] - mean_eps,
        eps_trial[1] - mean_eps,
        eps_trial[2] - mean_eps,
    );

    // Trial deviatoric Kirchhoff stress s_trial = 2 * mu * eps_dev
    let s_trial = eps_dev * (2.0 * mat.mu);
    let s_norm = libm::sqrt(s_trial.norm_squared());
    let q_trial = libm::sqrt(1.5) * s_norm;

    let sy_curr = unsafe { eval_yield_stress(mat.hard_law, mat.sigma_y0, mat.hard_mod, state.alpha_p) };
    let f_yield = q_trial - sy_curr;

    let mut eps_e = eps_trial;
    let mut s_final = s_trial;
    let mut vm_stress = q_trial;

    if f_yield > 0.0 && s_norm > 1e-12 {
        // Radial return mapping on yield surface
        let mut d_gamma = f_yield / (3.0 * mat.mu + mat.hard_mod);
        // 2-step Newton polish for nonlinear saturation hardening
        for _ in 0..2 {
            let sy_next = unsafe {
                eval_yield_stress(
                    mat.hard_law,
                    mat.sigma_y0,
                    mat.hard_mod,
                    state.alpha_p + d_gamma,
                )
            };
            let sy_eps = unsafe {
                eval_yield_stress(
                    mat.hard_law,
                    mat.sigma_y0,
                    mat.hard_mod,
                    state.alpha_p + d_gamma + 1e-6,
                )
            };
            let h_tan = ((sy_eps - sy_next) * 1e6).max(0.0);
            let res = q_trial - 3.0 * mat.mu * d_gamma - sy_next;
            d_gamma = (d_gamma + res / (3.0 * mat.mu + h_tan)).max(0.0);
        }

        let n_hat = s_trial / s_norm;
        let factor = libm::sqrt(1.5) * d_gamma;
        eps_e = eps_trial - n_hat * factor;
        s_final = s_trial - n_hat * (2.0 * mat.mu * factor);
        state.alpha_p += d_gamma;
        vm_stress = libm::sqrt(1.5) * libm::sqrt(s_final.norm_squared());
    }

    // Reconstruct updated elastic left Cauchy-Green tensor b_e = V * diag(exp(2 * eps_e)) * V^T
    let l0 = libm::exp(2.0 * eps_e[0]);
    let l1 = libm::exp(2.0 * eps_e[1]);
    let l2 = libm::exp(2.0 * eps_e[2]);
    let d_be = Matrix3::from_diagonal(&Vector3::new(l0, l1, l2));
    state.be = vecs * d_be * vecs.transpose();
    state.last_vm = vm_stress;

    // Principal Kirchhoff stress tau_i = p + s_i -> Cauchy stress sigma = (1/J) * V * diag(tau) * V^T
    let p_kirch = mat.kappa * tr_eps;
    let tau_diag = Vector3::new(p_kirch + s_final[0], p_kirch + s_final[1], p_kirch + s_final[2]);
    let tau = vecs * Matrix3::from_diagonal(&tau_diag) * vecs.transpose();

    let j_el = libm::exp(tr_eps).max(0.1);
    let sigma = tau * (1.0 / j_el);
    (sigma, vm_stress)
}
