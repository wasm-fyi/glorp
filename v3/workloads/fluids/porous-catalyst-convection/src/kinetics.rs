use libm::exp;
use nalgebra::{Matrix4, Vector4};

#[link(wasm_import_module = "cat_v3")]
extern "C" {
    pub fn cat_eval_regime(regime: i32, temp: f64, c_co: f64, c_o2: f64) -> f64;
    pub fn cat_guard_step(temp: f64, c_min: f64) -> i32;
}

/// Evaluates Langmuir-Hinshelwood reaction rates (r_co, r_hc) and exothermic heat source.
#[inline]
pub fn langmuir_hinshelwood_rates(c_co: f64, c_hc: f64, c_o2: f64, temp: f64) -> (f64, f64, f64) {
    let t = temp.clamp(300.0, 1450.0);
    let inv_t = 1.0 / t;

    // Arrhenius rate constants and adsorption equilibrium terms
    let k_co = 4.2e6 * exp(-10800.0 * inv_t);
    let k_hc = 2.6e6 * exp(-12400.0 * inv_t);
    let k_ads_co = 65.5 * exp(961.0 * inv_t);
    let k_ads_hc = 2.08e3 * exp(361.0 * inv_t);

    let c_co_p = c_co.max(0.0);
    let c_hc_p = c_hc.max(0.0);
    let c_o2_p = c_o2.max(0.0);

    let denom = 1.0 + k_ads_co * c_co_p + k_ads_hc * c_hc_p;
    let inhib = denom * denom;

    // Wasm 3.0 typed-function-reference regime modulation
    let regime = if t < 485.0 { 0 } else if t < 740.0 { 1 } else { 2 };
    let reg_mod = unsafe { cat_eval_regime(regime, t, c_co_p, c_o2_p) };

    let r_co = (k_co * c_co_p * c_o2_p) / inhib + 0.015 * reg_mod;
    let r_hc = (k_hc * c_hc_p * c_o2_p) / inhib;

    // Exothermic heat release (scaled to adiabatic temperature rise in K/s)
    let q_heat = 28500.0 * r_co + 64000.0 * r_hc;
    (r_co, r_hc, q_heat)
}

/// Implicit Backward-Euler + Newton-Raphson stiff ODE substep for one porous washcoat cell.
/// Uses nalgebra::Matrix4::lu() on the 4x4 chemical-thermal Jacobian.
pub fn integrate_reaction_ode(
    c_co: &mut f64,
    c_hc: &mut f64,
    c_o2: &mut f64,
    temp: &mut f64,
    dt: f64,
) {
    let mut substeps = 1usize;
    let guard = unsafe { cat_guard_step(*temp, (*c_co).min(*c_hc).min(*c_o2)) };
    if guard == 2 {
        substeps = 2;
    }

    let h = dt / (substeps as f64);
    for _ in 0..substeps {
        let y0 = Vector4::new(*c_co, *c_hc, *c_o2, *temp);
        let mut y = y0;

        for _newton in 0..3 {
            let (r_co, r_hc, q_heat) = langmuir_hinshelwood_rates(y[0], y[1], y[2], y[3]);
            // F(y) = y - y0 - h * S(y)
            let s = Vector4::new(-r_co, -r_hc, -0.5 * r_co - 4.5 * r_hc, q_heat);
            let f_val = y - y0 - h * s;

            // Numerical Jacobian column-by-column via finite perturbation
            let mut jac = Matrix4::<f64>::identity();
            let eps = [1e-6, 1e-6, 1e-6, 1e-3];
            for col in 0..4 {
                let mut yp = y;
                yp[col] += eps[col];
                let (rc2, rh2, q2) = langmuir_hinshelwood_rates(yp[0], yp[1], yp[2], yp[3]);
                let sp = Vector4::new(-rc2, -rh2, -0.5 * rc2 - 4.5 * rh2, q2);
                let ds = (sp - s) / eps[col];
                for row in 0..4 {
                    jac[(row, col)] -= h * ds[row];
                }
            }

            if let Some(dy) = jac.lu().solve(&f_val) {
                y -= dy;
                y[0] = y[0].clamp(0.0, 0.25);
                y[1] = y[1].clamp(0.0, 0.25);
                y[2] = y[2].clamp(0.0, 0.30);
                y[3] = y[3].clamp(300.0, 1360.0);
                if dy.norm_squared() < 1e-12 {
                    break;
                }
            } else {
                break;
            }
        }

        *c_co = y[0];
        *c_hc = y[1];
        *c_o2 = y[2];
        *temp = y[3];
    }

    let post_guard = unsafe { cat_guard_step(*temp, (*c_co).min(*c_hc).min(*c_o2)) };
    if post_guard == 1 {
        *c_co = (*c_co).max(0.0);
        *c_hc = (*c_hc).max(0.0);
        *c_o2 = (*c_o2).max(0.0);
    } else if post_guard == 2 {
        *temp = (*temp).min(1275.0);
    }
}
