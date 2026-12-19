use core::arch::wasm32::*;
use glam::Vec3;

pub const NUM_PANELS: usize = 12;

#[derive(Clone, Copy)]
pub struct CanopyPanel {
    pub local_pos: Vec3,
    pub area: f32,
    pub chord: f32,
    pub dihedral: f32, // roll tilt of panel normal (rad)
    pub is_left: bool,
}

/// Evaluates aerodynamic lift & drag coefficients for a cambered ram-air parafoil section
/// with smooth stall blending and trailing-edge brake deflection.
#[inline]
pub fn parafoil_polar(alpha: f32, brake: f32, depower: f32) -> (f32, f32) {
    let alpha_eff = alpha - 0.22 * depower + 0.18 * brake;
    // Linear attached-flow region blended with flat-plate post-stall
    let cl_lin = 0.28 + 4.4 * alpha_eff;
    let stall_blend = 1.0 / (1.0 + libm::expf(-14.0 * (alpha_eff.abs() - 0.32)));
    let cl_stall = 1.55 * libm::sinf(2.0 * alpha_eff);
    let cl = cl_lin * (1.0 - stall_blend) + cl_stall * stall_blend;

    let cd_0 = 0.038 + 0.045 * brake * brake;
    let cd_ind = 0.085 * cl * cl;
    let cd_stall = 1.25 * libm::sinf(alpha_eff) * libm::sinf(alpha_eff) * stall_blend;
    let cd = cd_0 + cd_ind + cd_stall;
    (cl, cd)
}

/// SIMD128 4-wide dynamic pressure + lift/drag scalar accumulator across canopy panels.
#[inline]
pub fn compute_panel_forces_simd(
    v_rel: &[Vec3; NUM_PANELS],
    cl: &[f32; NUM_PANELS],
    cd: &[f32; NUM_PANELS],
    area: &[f32; NUM_PANELS],
    rho: f32,
    out_q_area: &mut [f32; NUM_PANELS],
    out_lift_mag: &mut [f32; NUM_PANELS],
    out_drag_mag: &mut [f32; NUM_PANELS],
) {
    let half_rho = f32x4_splat(0.5 * rho);
    let mut i = 0;
    while i < NUM_PANELS {
        let vx = f32x4(v_rel[i].x, v_rel[i + 1].x, v_rel[i + 2].x, v_rel[i + 3].x);
        let vy = f32x4(v_rel[i].y, v_rel[i + 1].y, v_rel[i + 2].y, v_rel[i + 3].y);
        let vz = f32x4(v_rel[i].z, v_rel[i + 1].z, v_rel[i + 2].z, v_rel[i + 3].z);

        let v2 = f32x4_add(f32x4_mul(vx, vx), f32x4_add(f32x4_mul(vy, vy), f32x4_mul(vz, vz)));
        let va = f32x4(area[i], area[i + 1], area[i + 2], area[i + 3]);
        let qa = f32x4_mul(half_rho, f32x4_mul(v2, va));

        let vcl = f32x4(cl[i], cl[i + 1], cl[i + 2], cl[i + 3]);
        let vcd = f32x4(cd[i], cd[i + 1], cd[i + 2], cd[i + 3]);

        let fl = f32x4_mul(qa, vcl);
        let fd = f32x4_mul(qa, vcd);

        unsafe {
            v128_store(out_q_area.as_mut_ptr().add(i) as *mut v128, qa);
            v128_store(out_lift_mag.as_mut_ptr().add(i) as *mut v128, fl);
            v128_store(out_drag_mag.as_mut_ptr().add(i) as *mut v128, fd);
        }
        i += 4;
    }
}
