use glam::Vec3;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::{
    f32x4, f32x4_add, f32x4_div, f32x4_extract_lane, f32x4_mul, f32x4_relaxed_madd,
    f32x4_relaxed_max, f32x4_relaxed_nmadd, f32x4_splat, f32x4_sqrt, f32x4_sub,
};

#[inline]
pub fn luminance(c: Vec3) -> f32 {
    0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
}

/// Cook-Torrance GGX microfacet BRDF evaluation * cos(theta_i).
#[inline]
pub fn eval_pbr_brdf_cos(
    n: Vec3,
    v: Vec3,
    l: Vec3,
    albedo: Vec3,
    metallic: f32,
    roughness: f32,
) -> Vec3 {
    let ndl = n.dot(l);
    let ndv = n.dot(v).max(1e-4);
    if ndl <= 1e-5 {
        return Vec3::ZERO;
    }

    let h = (v + l).normalize_or_zero();
    let ndh = n.dot(h).max(0.0);
    let vdh = v.dot(h).max(0.0);

    let alpha = (roughness * roughness).clamp(0.02, 1.0);
    let a2 = alpha * alpha;

    // Trowbridge-Reitz GGX NDF
    let denom = ndh * ndh * (a2 - 1.0) + 1.0;
    let d = a2 / (core::f32::consts::PI * denom * denom + 1e-6);

    // Height-correlated Smith G2
    let gv = ndl * libm::sqrtf(a2 + (1.0 - a2) * ndv * ndv);
    let gl = ndv * libm::sqrtf(a2 + (1.0 - a2) * ndl * ndl);
    let vis = 0.5 / (gv + gl + 1e-6);

    // Schlick Fresnel
    let f0 = Vec3::splat(0.04).lerp(albedo, metallic);
    let one_m_vdh = (1.0 - vdh).clamp(0.0, 1.0);
    let pow5 = one_m_vdh * one_m_vdh * one_m_vdh * one_m_vdh * one_m_vdh;
    let fresnel = f0 + (Vec3::ONE - f0) * pow5;

    let kd = (Vec3::ONE - fresnel) * (1.0 - metallic);
    let diffuse = kd * albedo * core::f32::consts::FRAC_1_PI;
    let specular = fresnel * (d * vis);

    (diffuse + specular) * ndl
}

/// Scalar ReSTIR target PDF p_hat(x) = luminance(f_r * L_e * G) (without visibility).
#[inline]
pub fn eval_target_pdf(
    surf_pos: Vec3,
    surf_n: Vec3,
    view_dir: Vec3,
    albedo: Vec3,
    metallic: f32,
    roughness: f32,
    light_pos: Vec3,
    light_n: Vec3,
    light_emission: Vec3,
) -> f32 {
    let to_l = light_pos - surf_pos;
    let dist_sq = to_l.length_squared();
    if dist_sq < 1e-5 {
        return 0.0;
    }
    let inv_dist = 1.0 / libm::sqrtf(dist_sq);
    let l = to_l * inv_dist;
    let cos_light = (-l).dot(light_n);
    if cos_light <= 1e-4 {
        return 0.0;
    }
    let brdf_cos = eval_pbr_brdf_cos(surf_n, view_dir, l, albedo, metallic, roughness);
    let geom = cos_light / (dist_sq + 0.02);
    luminance(brdf_cos * light_emission * geom).max(0.0)
}

/// 4-wide Wasm 3.0 relaxed-SIMD batch target PDF evaluator for RIS candidate streaming!
/// Evaluates 4 area-light candidates simultaneously using f32x4_relaxed_madd / nmadd / max.
#[inline]
pub fn eval_target_pdf_4(
    surf_pos: Vec3,
    surf_n: Vec3,
    view_dir: Vec3,
    albedo: Vec3,
    metallic: f32,
    roughness: f32,
    lpos_x: [f32; 4],
    lpos_y: [f32; 4],
    lpos_z: [f32; 4],
    ln_x: [f32; 4],
    ln_y: [f32; 4],
    ln_z: [f32; 4],
    le_lum: [f32; 4],
) -> [f32; 4] {
    #[cfg(target_arch = "wasm32")]
    {
        let zero = f32x4_splat(0.0);
        let one = f32x4_splat(1.0);
        let eps = f32x4_splat(1e-5);

        let dx = f32x4_sub(f32x4(lpos_x[0], lpos_x[1], lpos_x[2], lpos_x[3]), f32x4_splat(surf_pos.x));
        let dy = f32x4_sub(f32x4(lpos_y[0], lpos_y[1], lpos_y[2], lpos_y[3]), f32x4_splat(surf_pos.y));
        let dz = f32x4_sub(f32x4(lpos_z[0], lpos_z[1], lpos_z[2], lpos_z[3]), f32x4_splat(surf_pos.z));

        let dist_sq = f32x4_relaxed_madd(dz, dz, f32x4_relaxed_madd(dy, dy, f32x4_mul(dx, dx)));
        let safe_d2 = f32x4_relaxed_max(dist_sq, eps);
        let inv_d = f32x4_div(one, f32x4_sqrt(safe_d2));

        let lx = f32x4_mul(dx, inv_d);
        let ly = f32x4_mul(dy, inv_d);
        let lz = f32x4_mul(dz, inv_d);

        let nx = f32x4_splat(surf_n.x);
        let ny = f32x4_splat(surf_n.y);
        let nz = f32x4_splat(surf_n.z);

        let ndl = f32x4_relaxed_max(
            f32x4_relaxed_madd(nz, lz, f32x4_relaxed_madd(ny, ly, f32x4_mul(nx, lx))),
            zero,
        );

        let lnx = f32x4(ln_x[0], ln_x[1], ln_x[2], ln_x[3]);
        let lny = f32x4(ln_y[0], ln_y[1], ln_y[2], ln_y[3]);
        let lnz = f32x4(ln_z[0], ln_z[1], ln_z[2], ln_z[3]);
        let cos_l = f32x4_relaxed_max(
            f32x4_sub(zero, f32x4_relaxed_madd(lnz, lz, f32x4_relaxed_madd(lny, ly, f32x4_mul(lnx, lx)))),
            zero,
        );

        // Half vector h = normalize(v + l)
        let hx = f32x4_add(lx, f32x4_splat(view_dir.x));
        let hy = f32x4_add(ly, f32x4_splat(view_dir.y));
        let hz = f32x4_add(lz, f32x4_splat(view_dir.z));
        let hlen = f32x4_sqrt(f32x4_relaxed_max(
            f32x4_relaxed_madd(hz, hz, f32x4_relaxed_madd(hy, hy, f32x4_mul(hx, hx))),
            eps,
        ));
        let inv_h = f32x4_div(one, hlen);
        let ndh = f32x4_relaxed_max(
            f32x4_mul(
                f32x4_relaxed_madd(nz, hz, f32x4_relaxed_madd(ny, hy, f32x4_mul(nx, hx))),
                inv_h,
            ),
            zero,
        );

        let alpha = (roughness * roughness).clamp(0.02, 1.0);
        let a2 = f32x4_splat(alpha * alpha);
        let a2_m1 = f32x4_splat(alpha * alpha - 1.0);
        let denom = f32x4_relaxed_madd(f32x4_mul(ndh, ndh), a2_m1, one);
        let ndf = f32x4_div(
            a2,
            f32x4_relaxed_madd(
                f32x4_mul(denom, denom),
                f32x4_splat(core::f32::consts::PI),
                eps,
            ),
        );

        let alb_lum = luminance(albedo);
        let diff_w = f32x4_splat(alb_lum * (1.0 - metallic) * core::f32::consts::FRAC_1_PI);
        let spec_w = f32x4_splat(0.04 + (alb_lum - 0.04) * metallic);
        let brdf_approx = f32x4_relaxed_madd(ndf, f32x4_mul(spec_w, f32x4_splat(0.25)), diff_w);
        let geom = f32x4_div(f32x4_mul(ndl, cos_l), f32x4_add(safe_d2, f32x4_splat(0.02)));
        let lum = f32x4(le_lum[0], le_lum[1], le_lum[2], le_lum[3]);
        // Mask out degenerate zero-cos lanes cleanly
        let phat = f32x4_relaxed_nmadd(zero, zero, f32x4_mul(f32x4_mul(brdf_approx, geom), lum));

        [
            f32x4_extract_lane::<0>(phat),
            f32x4_extract_lane::<1>(phat),
            f32x4_extract_lane::<2>(phat),
            f32x4_extract_lane::<3>(phat),
        ]
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut out = [0.0f32; 4];
        for i in 0..4 {
            let lpos = Vec3::new(lpos_x[i], lpos_y[i], lpos_z[i]);
            let ln = Vec3::new(ln_x[i], ln_y[i], ln_z[i]);
            out[i] = eval_target_pdf(
                surf_pos,
                surf_n,
                view_dir,
                albedo,
                metallic,
                roughness,
                lpos,
                ln,
                Vec3::splat(le_lum[i]),
            );
        }
        out
    }
}

#[inline]
pub fn aces_tonemap(x: Vec3) -> Vec3 {
    let a = 2.51;
    let b = 0.03;
    let c = 2.43;
    let d = 0.59;
    let e = 0.14;
    let num = x * (a * x + Vec3::splat(b));
    let den = x * (c * x + Vec3::splat(d)) + Vec3::splat(e);
    (num / den).clamp(Vec3::ZERO, Vec3::ONE)
}
