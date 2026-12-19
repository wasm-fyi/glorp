use core::arch::wasm32::*;
use glam::Vec3;

use crate::foil_geom::{HydrofoilMesh, VortexRing};

#[derive(Clone, Copy)]
pub struct WakeRing {
    pub corners: [Vec3; 4],
    pub gamma: f32,
}

/// Vatistas-regularized Biot-Savart velocity induced by vortex segment a -> b with unit circulation.
#[inline(always)]
pub fn biot_savart_segment(p: Vec3, a: Vec3, b: Vec3, rc2: f32) -> Vec3 {
    let r0 = b - a;
    let r1 = p - a;
    let r2 = p - b;

    let r1_x_r2 = r1.cross(r2);
    let cross2 = r1_x_r2.length_squared();
    let r0_len2 = r0.length_squared();
    if cross2 < 1e-14 || r0_len2 < 1e-14 {
        return Vec3::ZERO;
    }

    let r1_len = r1.length();
    let r2_len = r2.length();
    if r1_len < 1e-6 || r2_len < 1e-6 {
        return Vec3::ZERO;
    }

    // Perpendicular distance squared h^2 = |r1 x r2|^2 / |r0|^2, Vatistas n=2 core factor
    let h2 = cross2 / r0_len2;
    let denom = libm::sqrtf(h2 * h2 + rc2 * rc2) * r0_len2;
    let k_proj = r0.dot(r1) / r1_len - r0.dot(r2) / r2_len;
    let scale = (0.07957747154594767 * k_proj) / denom; // 1 / (4 * pi) = 0.07957747...

    // Use Wasm 3.0 relaxed SIMD FMA to accumulate scaled segment contribution
    let v_cross = f32x4(r1_x_r2.x, r1_x_r2.y, r1_x_r2.z, 0.0);
    let v_scale = f32x4_splat(scale);
    let res = f32x4_relaxed_madd(v_cross, v_scale, f32x4_splat(0.0));
    Vec3::new(
        f32x4_extract_lane::<0>(res),
        f32x4_extract_lane::<1>(res),
        f32x4_extract_lane::<2>(res),
    )
}

/// Induced velocity at point `p` from a closed 4-segment vortex ring with unit circulation.
#[inline]
pub fn ring_induced_unit(p: Vec3, corners: &[Vec3; 4], rc2: f32) -> Vec3 {
    let v0 = biot_savart_segment(p, corners[0], corners[1], rc2);
    let v1 = biot_savart_segment(p, corners[1], corners[2], rc2);
    let v2 = biot_savart_segment(p, corners[2], corners[3], rc2);
    let v3 = biot_savart_segment(p, corners[3], corners[0], rc2);
    v0 + v1 + v2 + v3
}

/// Assembles dense Aerodynamic Influence Coefficient (AIC) matrix for bound vortex rings.
pub fn assemble_aic(mesh: &HydrofoilMesh, rc2: f32) -> Vec<f32> {
    let n = mesh.panels.len();
    let mut aic = vec![0.0f32; n * n];
    for i in 0..n {
        let pi = mesh.panels[i].collocation;
        let ni = mesh.panels[i].normal;
        for j in 0..n {
            let vj = ring_induced_unit(pi, &mesh.panels[j].corners, rc2);
            aic[i * n + j] = vj.dot(ni);
        }
    }
    aic
}

/// Solves dense linear system A x = b via Gaussian elimination with partial pivoting.
pub fn solve_dense_linear(a_in: &[f32], b_in: &[f32], n: usize) -> Vec<f32> {
    let mut a = a_in.to_vec();
    let mut b = b_in.to_vec();

    for k in 0..n {
        let mut piv = k;
        let mut max_v = a[k * n + k].abs();
        for i in (k + 1)..n {
            let v = a[i * n + k].abs();
            if v > max_v {
                max_v = v;
                piv = i;
            }
        }
        if piv != k {
            for j in k..n {
                a.swap(k * n + j, piv * n + j);
            }
            b.swap(k, piv);
        }
        let diag = a[k * n + k];
        let inv_diag = if diag.abs() > 1e-12 { 1.0 / diag } else { 1.0 };

        for i in (k + 1)..n {
            let factor = a[i * n + k] * inv_diag;
            if factor.abs() > 1e-15 {
                let vf = f32x4_splat(-factor);
                let mut j = k + 1;
                while j + 4 <= n {
                    let row_i = unsafe { v128_load(a.as_ptr().add(i * n + j) as *const v128) };
                    let row_k = unsafe { v128_load(a.as_ptr().add(k * n + j) as *const v128) };
                    let updated = f32x4_relaxed_madd(vf, row_k, row_i);
                    unsafe {
                        v128_store(a.as_mut_ptr().add(i * n + j) as *mut v128, updated);
                    }
                    j += 4;
                }
                while j < n {
                    a[i * n + j] -= factor * a[k * n + j];
                    j += 1;
                }
                b[i] -= factor * b[k];
            }
        }
    }

    let mut x = vec![0.0f32; n];
    for i in (0..n).rev() {
        let mut s = b[i];
        for j in (i + 1)..n {
            s -= a[i * n + j] * x[j];
        }
        let d = a[i * n + i];
        x[i] = if d.abs() > 1e-12 { s / d } else { 0.0 };
    }
    x
}

/// Evaluates wake-induced velocity at point `p`.
pub fn wake_induced_velocity(p: Vec3, wake: &[WakeRing], rc2: f32) -> Vec3 {
    let mut sum = Vec3::ZERO;
    for w in wake {
        if w.gamma.abs() > 1e-9 {
            sum += ring_induced_unit(p, &w.corners, rc2) * w.gamma;
        }
    }
    sum
}

/// Sheds a new row of trailing-edge wake vortex rings and convects existing wake rings.
pub fn shed_and_convect_wake(
    mesh: &HydrofoilMesh,
    wake: &mut Vec<WakeRing>,
    u_inf: Vec3,
    dt: f32,
    max_wake_rows: usize,
    rc2: f32,
) {
    // Convect existing wake ring corners (first-order Lagrangian convection)
    let bound_rings: &[VortexRing] = &mesh.panels;
    for w in wake.iter_mut() {
        for c in 0..4 {
            let mut v = u_inf;
            // Self-induction from bound rings (fast coarse sum)
            for b in bound_rings {
                v += ring_induced_unit(w.corners[c], &b.corners, rc2) * b.gamma;
            }
            w.corners[c] += v * dt;
        }
    }

    // Shed new row from trailing edge panels (ic == n_chord - 1)
    let n_span = mesh.n_span;
    let n_chord = mesh.n_chord;
    let mut new_row = Vec::with_capacity(n_span);
    for is in 0..n_span {
        let te_panel = &mesh.panels[is * n_chord + (n_chord - 1)];
        let p_in = mesh.te_nodes[is];
        let p_out = mesh.te_nodes[is + 1];
        let adv = u_inf * (dt * 0.9);
        new_row.push(WakeRing {
            corners: [p_in, p_out, p_out + adv, p_in + adv],
            gamma: te_panel.gamma,
        });
    }

    // Prepend new row and trim oldest row beyond max_wake_rows
    let max_rings = max_wake_rows * n_span;
    let mut next_wake = Vec::with_capacity((wake.len() + n_span).min(max_rings));
    next_wake.extend_from_slice(&new_row);
    let keep = max_rings.saturating_sub(n_span).min(wake.len());
    next_wake.extend_from_slice(&wake[..keep]);
    *wake = next_wake;
}
