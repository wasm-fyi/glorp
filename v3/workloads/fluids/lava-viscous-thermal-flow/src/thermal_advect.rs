use libm::expf;

use crate::rheology::{bingham_mobility, update_rheology_and_surface};
use crate::topo::{idx, lava_store_dual, VolcanicDomain, CELLS, DX, NX, NY};

pub fn step_lava_flow(dom: &mut VolcanicDomain, dt: f32, step_idx: usize) {
    // 1. Vent effusion injection around (12, 32)
    if step_idx < 28 {
        for y in 29..=35 {
            for x in 9..=15 {
                let d2 = ((x as f32 - 12.0) * (x as f32 - 12.0)
                    + (y as f32 - 32.0) * (y as f32 - 32.0)) as f32;
                if d2 <= 9.0 {
                    let rate = 0.42 * expf(-d2 * 0.25) * dt;
                    let id = idx(x, y);
                    let h_old = dom.h[id];
                    let h_new = h_old + rate;
                    dom.temp[id] = (dom.temp[id] * h_old + 1365.0 * rate) / h_new.max(1.0e-5);
                    dom.h[id] = h_new;
                }
            }
        }
    }

    update_rheology_and_surface(dom);

    // 2. Finite-volume depth-averaged Bingham-plastic mass & enthalpy fluxes
    let inv_dx = 1.0 / DX;
    for i in 0..CELLS {
        dom.h_next[i] = dom.h[i];
        dom.temp_next[i] = dom.temp[i] * dom.h[i];
    }

    // X-direction face fluxes
    for y in 1..(NY - 1) {
        for x in 1..(NX - 2) {
            let il = idx(x, y);
            let ir = idx(x + 1, y);
            let ds_dx = (dom.surf[ir] - dom.surf[il]) * inv_dx;
            let grad_s = if ds_dx < 0.0 { -ds_dx } else { ds_dx };
            // Upwind thickness & harmonic-like viscosity on face
            let (h_up, t_up, eta_up, tau_up) = if ds_dx <= 0.0 {
                (dom.h[il], dom.temp[il], dom.eta[il], dom.tau_y[il])
            } else {
                (dom.h[ir], dom.temp[ir], dom.eta[ir], dom.tau_y[ir])
            };
            // Mobile molten thickness excludes solidified top crust
            let h_mob = (h_up - dom.crust[if ds_dx <= 0.0 { il } else { ir }]).max(0.0);
            let mob = bingham_mobility(h_mob, grad_s, eta_up, tau_up);
            let qx = -mob * ds_dx;
            let max_flux = 0.22 * h_up * DX / dt;
            let qx_clamped = qx.clamp(-max_flux, max_flux);
            let dh = dt * inv_dx * qx_clamped;

            dom.h_next[il] -= dh;
            dom.h_next[ir] += dh;
            dom.temp_next[il] -= dh * t_up;
            dom.temp_next[ir] += dh * t_up;
        }
    }

    // Y-direction face fluxes
    for y in 1..(NY - 2) {
        for x in 1..(NX - 1) {
            let ib = idx(x, y);
            let it = idx(x, y + 1);
            let ds_dy = (dom.surf[it] - dom.surf[ib]) * inv_dx;
            let grad_s = if ds_dy < 0.0 { -ds_dy } else { ds_dy };
            let (h_up, t_up, eta_up, tau_up) = if ds_dy <= 0.0 {
                (dom.h[ib], dom.temp[ib], dom.eta[ib], dom.tau_y[ib])
            } else {
                (dom.h[it], dom.temp[it], dom.eta[it], dom.tau_y[it])
            };
            let h_mob = (h_up - dom.crust[if ds_dy <= 0.0 { ib } else { it }]).max(0.0);
            let mob = bingham_mobility(h_mob, grad_s, eta_up, tau_up);
            let qy = -mob * ds_dy;
            let max_flux = 0.22 * h_up * DX / dt;
            let qy_clamped = qy.clamp(-max_flux, max_flux);
            let dh = dt * inv_dx * qy_clamped;

            dom.h_next[ib] -= dh;
            dom.h_next[it] += dh;
            dom.temp_next[ib] -= dh * t_up;
            dom.temp_next[it] += dh * t_up;
        }
    }

    // 3. Radiative + convective + basal conductive cooling & crust growth
    const SIGMA_SB: f32 = 5.67e-8;
    const EMISS: f32 = 0.92;
    const RHO_CP: f32 = 2650.0 * 1150.0;
    const T_AMB: f32 = 300.0;
    const T_SOL: f32 = 1040.0;

    for i in 0..CELLS {
        let hn = dom.h_next[i].max(0.0);
        dom.h[i] = hn;
        if hn <= 1.0e-4 {
            dom.temp[i] = T_AMB;
            dom.crust[i] = 0.0;
        } else {
            let t_adv = (dom.temp_next[i] / hn).clamp(T_AMB, 1400.0);
            // Effective surface skin temperature depressed by crust insulation
            let crust_ins = 1.0 / (1.0 + 4.5 * dom.crust[i]);
            let t_surf = T_AMB + (t_adv - T_AMB) * (0.55 + 0.45 * crust_ins);
            let t_s2 = t_surf * t_surf;
            let q_rad = EMISS * SIGMA_SB * (t_s2 * t_s2 - T_AMB * T_AMB * T_AMB * T_AMB);
            let q_conv = 14.0 * (t_surf - T_AMB);
            let q_base = 8.5 * (t_adv - T_AMB) / (hn + 0.15);
            let d_temp = -dt * (q_rad + q_conv + q_base) / (RHO_CP * hn.max(0.08));
            let t_new = (t_adv + d_temp).clamp(T_AMB, 1400.0);
            dom.temp[i] = t_new;

            // Crust thickening when core temperature approaches solidus
            if t_new < T_SOL + 160.0 {
                let growth = 0.015 * dt * ((T_SOL + 160.0 - t_new) / 160.0);
                dom.crust[i] = (dom.crust[i] + growth).min(hn * 0.92);
            }
        }
        unsafe { lava_store_dual(i as i64, dom.h[i], dom.temp[i], dom.crust[i]) };
    }
}
