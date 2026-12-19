use alloc::vec;
use alloc::vec::Vec;
use core::f64::consts::PI;
use libm::{atan2, cos, log, sin, sqrt};
use nalgebra::{DMatrix, DVector};

use crate::airfoil::MultiElementAirfoil;

pub struct AeroSolution {
    pub cl_pressure: f64,
    pub cl_kutta: f64,
    pub cm_quarter: f64,
    pub cd_pressure: f64,
    pub cp: Vec<f64>,
    pub vt: Vec<f64>,
    pub gammas: Vec<f64>,
}

/// Computes local-frame unit-strength source velocity (us, vs) and vortex velocity (uv, vv)
/// induced by panel j at collocation point i.
#[inline]
fn panel_influence_global(
    xi: f64,
    yi: f64,
    xj1: f64,
    yj1: f64,
    len_j: f64,
    cos_j: f64,
    sin_j: f64,
    self_panel: bool,
) -> (f64, f64, f64, f64) {
    let (us_loc, vs_loc, uv_loc, vv_loc) = if self_panel {
        // Self-induced principal value limits at midpoint (x* = s/2, y* = 0+)
        (0.0, 0.5, 0.5, 0.0)
    } else {
        let dx = xi - xj1;
        let dy = yi - yj1;
        let x_loc = dx * cos_j + dy * sin_j;
        let y_loc = -dx * sin_j + dy * cos_j;

        let r1 = sqrt(x_loc * x_loc + y_loc * y_loc).max(1e-12);
        let r2 = sqrt((x_loc - len_j) * (x_loc - len_j) + y_loc * y_loc).max(1e-12);
        let ln_r2_r1 = log(r2 / r1);
        let beta = atan2(y_loc * len_j, x_loc * (x_loc - len_j) + y_loc * y_loc);

        let inv_2pi = 0.5 / PI;
        let us = -inv_2pi * ln_r2_r1;
        let vs = inv_2pi * beta;
        let uv = inv_2pi * beta;
        let vv = inv_2pi * ln_r2_r1;
        (us, vs, uv, vv)
    };

    // Rotate from panel j local frame back to global (x, y)
    let us_g = us_loc * cos_j - vs_loc * sin_j;
    let vs_g = us_loc * sin_j + vs_loc * cos_j;
    let uv_g = uv_loc * cos_j - vv_loc * sin_j;
    let vv_g = uv_loc * sin_j + vv_loc * cos_j;

    (us_g, vs_g, uv_g, vv_g)
}

pub fn solve_hess_smith(airfoil: &MultiElementAirfoil, alpha_deg: f64, v_inf: f64) -> Option<AeroSolution> {
    let n = airfoil.panels.len();
    let e_cnt = airfoil.elements.len();
    let dim = n + e_cnt;

    let alpha = alpha_deg * PI / 180.0;
    let vx_inf = v_inf * cos(alpha);
    let vy_inf = v_inf * sin(alpha);

    // Precompute tangential and normal influence coefficients A_ij^n, A_ij^t, B_ie^n, B_ie^t
    let mut a_mat = DMatrix::<f64>::zeros(dim, dim);
    let mut rhs = DVector::<f64>::zeros(dim);

    // Store tangential influence matrices for post-solve velocity & Kutta assembly
    let mut tang_src = vec![0.0f64; n * n];
    let mut tang_vort = vec![0.0f64; n * e_cnt];

    for i in 0..n {
        let pi = &airfoil.panels[i];
        for j in 0..n {
            let pj = &airfoil.panels[j];
            let (us, vs, uv, vv) = panel_influence_global(
                pi.xc,
                pi.yc,
                pj.x1,
                pj.y1,
                pj.length,
                pj.cos_th,
                pj.sin_th,
                i == j,
            );

            let an_ij = us * pi.nx + vs * pi.ny;
            let at_ij = us * pi.tx + vs * pi.ty;
            let bn_ij = uv * pi.nx + vv * pi.ny;
            let bt_ij = uv * pi.tx + vv * pi.ty;

            a_mat[(i, j)] = an_ij;
            a_mat[(i, n + pj.element_id)] += bn_ij;

            tang_src[i * n + j] = at_ij;
            tang_vort[i * e_cnt + pj.element_id] += bt_ij;
        }

        // Impermeability RHS: V_inf . n_i + induced . n_i = 0
        rhs[i] = -(vx_inf * pi.nx + vy_inf * pi.ny);
    }

    // Kutta trailing-edge rows: V_t[first] + V_t[last] = 0 for each element
    for (e, elem) in airfoil.elements.iter().enumerate() {
        let f = elem.start_panel;
        let l = elem.end_panel - 1;
        let row = n + e;

        for j in 0..n {
            a_mat[(row, j)] = tang_src[f * n + j] + tang_src[l * n + j];
        }
        for ee in 0..e_cnt {
            a_mat[(row, n + ee)] = tang_vort[f * e_cnt + ee] + tang_vort[l * e_cnt + ee];
        }

        let vt_inf_f = vx_inf * airfoil.panels[f].tx + vy_inf * airfoil.panels[f].ty;
        let vt_inf_l = vx_inf * airfoil.panels[l].tx + vy_inf * airfoil.panels[l].ty;
        rhs[row] = -(vt_inf_f + vt_inf_l);
    }

    let sol = a_mat.lu().solve(&rhs)?;

    let mut vt = Vec::with_capacity(n);
    let mut cp = Vec::with_capacity(n);
    let mut cx = 0.0;
    let mut cy = 0.0;
    let mut cm_quarter = 0.0;
    let c_ref = airfoil.ref_chord;

    for i in 0..n {
        let pi = &airfoil.panels[i];
        let mut vti = vx_inf * pi.tx + vy_inf * pi.ty;
        for j in 0..n {
            vti += tang_src[i * n + j] * sol[j];
        }
        for ee in 0..e_cnt {
            vti += tang_vort[i * e_cnt + ee] * sol[n + ee];
        }
        let cpi = 1.0 - (vti / v_inf) * (vti / v_inf);
        vt.push(vti);
        cp.push(cpi);

        // Pressure acts inward (-n_i)
        let dfx = -cpi * pi.length * pi.nx;
        let dfy = -cpi * pi.length * pi.ny;
        cx += dfx;
        cy += dfy;

        // Moment about (0.25 * c_ref, 0) nose-up positive
        let rx = pi.xc - 0.25 * c_ref;
        let ry = pi.yc;
        cm_quarter += -(rx * dfy - ry * dfx);
    }

    let cl_pressure = (-cx * sin(alpha) + cy * cos(alpha)) / c_ref;
    let cd_pressure = (cx * cos(alpha) + cy * sin(alpha)) / c_ref;
    cm_quarter /= c_ref * c_ref;

    let mut gammas = Vec::with_capacity(e_cnt);
    let mut total_circ = 0.0;
    for (e, elem) in airfoil.elements.iter().enumerate() {
        let g = sol[n + e];
        gammas.push(g);
        let mut perim = 0.0;
        for k in elem.start_panel..elem.end_panel {
            perim += airfoil.panels[k].length;
        }
        total_circ += g * perim;
    }
    let cl_kutta = 2.0 * total_circ / (v_inf * c_ref);

    Some(AeroSolution {
        cl_pressure,
        cl_kutta,
        cm_quarter,
        cd_pressure,
        cp,
        vt,
        gammas,
    })
}
