//! BSDF evaluation and importance sampling (Lambertian, GGX Microfacet, Dielectric Glass).

use core::f32::consts::PI;
use glam::Vec3;
use crate::scene::{Material, MaterialKind};

#[inline]
pub fn make_onb(n: Vec3) -> (Vec3, Vec3) {
    let up = if n.z.abs() < 0.999 { Vec3::Z } else { Vec3::X };
    let t = up.cross(n).normalize_or_zero();
    let b = n.cross(t);
    (t, b)
}

#[inline]
pub fn sample_cosine_hemisphere(n: Vec3, u1: f32, u2: f32) -> (Vec3, f32) {
    let r = libm::sqrtf(u1.max(0.0));
    let phi = 2.0 * PI * u2;
    let x = r * libm::cosf(phi);
    let y = r * libm::sinf(phi);
    let z = libm::sqrtf((1.0 - u1).max(0.0));
    let (t, b) = make_onb(n);
    let dir = (t * x + b * y + n * z).normalize_or_zero();
    let pdf = z * (1.0 / PI);
    (dir, pdf.max(1e-6))
}

#[inline]
fn ggx_d(ndoth: f32, alpha2: f32) -> f32 {
    let denom = ndoth * ndoth * (alpha2 - 1.0) + 1.0;
    alpha2 / (PI * denom * denom).max(1e-6)
}

#[inline]
fn ggx_g1(ndotv: f32, alpha2: f32) -> f32 {
    let ndotv2 = ndotv * ndotv;
    let tan2 = (1.0 - ndotv2) / ndotv2.max(1e-6);
    2.0 / (1.0 + libm::sqrtf(1.0 + alpha2 * tan2))
}

#[inline]
fn fresnel_schlick(cos_theta: f32, f0: Vec3) -> Vec3 {
    let m = (1.0 - cos_theta).clamp(0.0, 1.0);
    let m2 = m * m;
    f0 + (Vec3::ONE - f0) * (m2 * m2 * m)
}

#[inline]
fn fresnel_dielectric(cos_i: f32, eta: f32) -> f32 {
    let r0 = (1.0 - eta) / (1.0 + eta);
    let r02 = r0 * r0;
    let m = (1.0 - cos_i.abs()).clamp(0.0, 1.0);
    let m2 = m * m;
    r02 + (1.0 - r02) * (m2 * m2 * m)
}

pub fn eval_bsdf(mat: &Material, n: Vec3, wo: Vec3, wi: Vec3) -> (Vec3, f32) {
    let ndotl = n.dot(wi);
    let ndotv = n.dot(wo);
    if ndotl <= 0.0 || ndotv <= 0.0 {
        return (Vec3::ZERO, 0.0);
    }
    match mat.kind {
        MaterialKind::Lambertian => {
            (mat.albedo * (1.0 / PI), ndotl * (1.0 / PI))
        }
        MaterialKind::Metal { roughness } => {
            let alpha = (roughness * roughness).max(0.002);
            let alpha2 = alpha * alpha;
            let h = (wo + wi).normalize_or_zero();
            let ndoth = n.dot(h).max(0.0);
            let vdoth = wo.dot(h).max(0.0);
            let d = ggx_d(ndoth, alpha2);
            let g = ggx_g1(ndotv, alpha2) * ggx_g1(ndotl, alpha2);
            let f = fresnel_schlick(vdoth, mat.albedo);
            let brdf = f * (d * g / (4.0 * ndotv * ndotl).max(1e-5));
            let pdf = d * ndoth / (4.0 * vdoth).max(1e-5);
            (brdf, pdf)
        }
        MaterialKind::Dielectric { .. } | MaterialKind::Emissive => (Vec3::ZERO, 0.0),
    }
}

pub struct BsdfSample {
    pub wi: Vec3,
    pub weight: Vec3,
    pub pdf: f32,
    pub is_delta: bool,
}

pub fn sample_bsdf(
    mat: &Material,
    n: Vec3,
    geom_n: Vec3,
    wo: Vec3,
    u1: f32,
    u2: f32,
    u3: f32,
) -> Option<BsdfSample> {
    match mat.kind {
        MaterialKind::Lambertian => {
            let (wi, pdf) = sample_cosine_hemisphere(n, u1, u2);
            Some(BsdfSample { wi, weight: mat.albedo, pdf, is_delta: false })
        }
        MaterialKind::Metal { roughness } => {
            let alpha = (roughness * roughness).max(0.002);
            let alpha2 = alpha * alpha;
            let phi = 2.0 * PI * u2;
            let cos_theta = libm::sqrtf(((1.0 - u1) / (1.0 + (alpha2 - 1.0) * u1)).max(0.0));
            let sin_theta = libm::sqrtf((1.0 - cos_theta * cos_theta).max(0.0));
            let (t, b) = make_onb(n);
            let h = (t * (sin_theta * libm::cosf(phi)) + b * (sin_theta * libm::sinf(phi)) + n * cos_theta).normalize_or_zero();
            let wi = (-wo) + h * (2.0 * wo.dot(h));
            let ndotl = n.dot(wi);
            let ndotv = n.dot(wo);
            if ndotl <= 0.0 || ndotv <= 0.0 {
                return None;
            }
            let ndoth = n.dot(h).max(1e-5);
            let vdoth = wo.dot(h).max(1e-5);
            let d = ggx_d(ndoth, alpha2);
            let g = ggx_g1(ndotv, alpha2) * ggx_g1(ndotl, alpha2);
            let f = fresnel_schlick(vdoth, mat.albedo);
            let weight = f * (g * vdoth / (ndotv * ndoth).max(1e-5));
            let pdf = d * ndoth / (4.0 * vdoth).max(1e-5);
            Some(BsdfSample { wi: wi.normalize_or_zero(), weight, pdf, is_delta: false })
        }
        MaterialKind::Dielectric { ior } => {
            let entering = wo.dot(geom_n) > 0.0;
            let eta = if entering { 1.0 / ior } else { ior };
            let cos_i = wo.dot(n).clamp(0.0, 1.0);
            let sin2_t = eta * eta * (1.0 - cos_i * cos_i);
            let refl_prob = if sin2_t >= 1.0 { 1.0 } else { fresnel_dielectric(cos_i, eta) };
            let dir = if u3 < refl_prob {
                ((-wo) + n * (2.0 * cos_i)).normalize_or_zero()
            } else {
                let cos_t = libm::sqrtf((1.0 - sin2_t).max(0.0));
                ((-wo) * eta + n * (eta * cos_i - cos_t)).normalize_or_zero()
            };
            Some(BsdfSample { wi: dir, weight: mat.albedo, pdf: 1.0, is_delta: true })
        }
        MaterialKind::Emissive => None,
    }
}
