use core::arch::wasm32::{
    f32x4, f32x4_add, f32x4_extract_lane, f32x4_relaxed_madd, f32x4_relaxed_max, f32x4_splat,
};
use libm::expf;

use crate::topo::{VolcanicDomain, CELLS};

/// Update surface heightfield surf = z_bed + h via relaxed-SIMD FMA
/// and compute temperature-coupled Arrhenius viscosity & Bingham yield stress.
pub fn update_rheology_and_surface(dom: &mut VolcanicDomain) {
    let one = f32x4_splat(1.0);
    let zero = f32x4_splat(0.0);
    let mut i = 0;
    while i + 4 <= CELLS {
        let vz = f32x4(dom.z_bed[i], dom.z_bed[i + 1], dom.z_bed[i + 2], dom.z_bed[i + 3]);
        let vh = f32x4(dom.h[i], dom.h[i + 1], dom.h[i + 2], dom.h[i + 3]);
        let vh_pos = f32x4_relaxed_max(vh, zero);
        let vs = f32x4_relaxed_madd(vh_pos, one, vz);
        let _ = f32x4_add(vs, zero);
        dom.surf[i] = f32x4_extract_lane::<0>(vs);
        dom.surf[i + 1] = f32x4_extract_lane::<1>(vs);
        dom.surf[i + 2] = f32x4_extract_lane::<2>(vs);
        dom.surf[i + 3] = f32x4_extract_lane::<3>(vs);
        i += 4;
    }

    // Arrhenius-type viscosity: eta(T) = eta_0 * exp(B / (T - T_glass))
    // Bingham yield stress: tau_y(T) = tau_0 * exp(beta * (T_ref - T))
    const ETA_0: f32 = 120.0;
    const T_GLASS: f32 = 760.0;
    const B_ARR: f32 = 3400.0;
    const TAU_0: f32 = 350.0;
    const T_REF: f32 = 1360.0;

    for k in 0..CELLS {
        if dom.h[k] <= 1.0e-4 {
            dom.eta[k] = 1.0e9;
            dom.tau_y[k] = 1.0e6;
            continue;
        }
        let tk = dom.temp[k].clamp(790.0, 1420.0);
        let arg = (B_ARR / (tk - T_GLASS)).clamp(1.0, 14.0);
        dom.eta[k] = (ETA_0 * expf(arg)).min(1.0e8);

        let cool_frac = ((T_REF - tk) * 0.011).clamp(-1.0, 12.0);
        dom.tau_y[k] = (TAU_0 * expf(cool_frac)).min(2.0e6);
    }
}

/// Depth-averaged Bingham-plastic mobility M = (h^2 / (3 * eta)) * (1 - 1.5*y + 0.5*y^3)
/// where y = min(1, h_crit / h) and h_crit = tau_y / (rho * g * |grad surf|).
#[inline]
pub fn bingham_mobility(h_face: f32, grad_s: f32, eta_face: f32, tau_face: f32) -> f32 {
    if h_face <= 1.0e-4 || grad_s <= 1.0e-5 {
        return 0.0;
    }
    const RHO_G: f32 = 2650.0 * 9.81;
    let h_crit = tau_face / (RHO_G * grad_s);
    if h_crit >= h_face {
        // Below Bingham yield stress -> plug solidified!
        return 0.0;
    }
    let y = (h_crit / h_face).clamp(0.0, 1.0);
    let plastic_factor = 1.0 - 1.5 * y + 0.5 * y * y * y;
    let mob = (RHO_G * h_face * h_face * h_face / (3.0 * eta_face)) * plastic_factor;
    mob.clamp(0.0, 45.0)
}
