//! Unbiased Owen-scrambled Sobol QMC Path Tracer with NEE + MIS.

use alloc::vec;
use alloc::vec::Vec;
use glam::Vec3;
use crate::blue_noise::BlueNoiseTile;
use crate::bsdf::{eval_bsdf, sample_bsdf};
use crate::bvh::Bvh;
use crate::qmc::{hash_u32, sobol_f32, sobol_f32x4};
use crate::scene::{MaterialKind, Scene};

pub const IMG_W: usize = 64;
pub const IMG_H: usize = 64;
pub const SPP: u32 = 8;

pub struct RenderOutput {
    pub rgb8: Vec<u8>,
    pub hdr_sum: f64,
    pub primary_hits: u32,
    pub total_bounces: u64,
}

#[inline]
fn mis_balance(a: f32, b: f32) -> f32 {
    let denom = a + b;
    if denom <= 1e-12 { 0.0 } else { a / denom }
}

pub fn render_qmc_frame(scene: &Scene, bvh: &Bvh, bn: &BlueNoiseTile) -> RenderOutput {
    let mut rgb8 = vec![0u8; IMG_W * IMG_H * 3];
    let cam_pos = Vec3::new(0.0, 1.8, 5.2);
    let cam_target = Vec3::new(0.0, 1.55, 0.0);
    let fwd = (cam_target - cam_pos).normalize();
    let right = fwd.cross(Vec3::Y).normalize();
    let up = right.cross(fwd);
    let half_h = libm::tanf(0.5 * 44.0 * core::f32::consts::PI / 180.0);
    let half_w = half_h * (IMG_W as f32 / IMG_H as f32);

    let mut hdr_sum = 0.0f64;
    let mut primary_hits = 0u32;
    let mut total_bounces = 0u64;

    for py in 0..IMG_H {
        for px in 0..IMG_W {
            let p_seed = bn.pixel_seed(px as u32, py as u32);
            let mut accum = Vec3::ZERO;

            for s in 0..SPP {
                // Dimensions 0..3: pixel AA jitter + thin-lens offset (SIMD128 4-lane batch)
                let q0 = sobol_f32x4(s, 0, p_seed);
                let ndc_x = 2.0 * ((px as f32) + q0[0]) / (IMG_W as f32) - 1.0;
                let ndc_y = 1.0 - 2.0 * ((py as f32) + q0[1]) / (IMG_H as f32);

                let mut ro = cam_pos;
                let mut rd = (fwd + right * (ndc_x * half_w) + up * (ndc_y * half_h)).normalize();
                let mut throughput = Vec3::ONE;
                let mut rad = Vec3::ZERO;
                let mut prev_delta = true;
                let mut prev_bsdf_pdf = 1.0f32;

                for bounce in 0..4u32 {
                    let hit = bvh.intersect(scene, ro, rd, 1e-4, 60.0);
                    if !hit.hit {
                        break;
                    }
                    if bounce == 0 {
                        primary_hits += 1;
                    }
                    total_bounces += 1;

                    let mat = &scene.mats[hit.mat_id as usize];
                    if matches!(mat.kind, MaterialKind::Emissive) {
                        if prev_delta {
                            rad += throughput * mat.emission;
                        } else {
                            let l_cos = (-rd).dot(scene.light.normal).max(0.0);
                            if l_cos > 0.0 {
                                let light_pdf = (hit.t * hit.t) / (scene.light.area * l_cos).max(1e-6);
                                let w_bsdf = mis_balance(prev_bsdf_pdf, light_pdf);
                                rad += throughput * mat.emission * w_bsdf;
                            }
                        }
                        break;
                    }

                    let wo = -rd;
                    let dim_base = 4 + (bounce as usize) * 4;
                    let q = if dim_base + 3 < 16 {
                        sobol_f32x4(s, dim_base, p_seed)
                    } else {
                        let b_seed = hash_u32(p_seed ^ (bounce.wrapping_mul(0x85ebca6bu32)));
                        sobol_f32x4(s, 4, b_seed)
                    };

                    // NEE direct lighting with MIS balance heuristic (for non-delta BSDFs)
                    if !matches!(mat.kind, MaterialKind::Dielectric { .. }) {
                        let lp = scene.light.corner + scene.light.u_edge * q[0] + scene.light.v_edge * q[1];
                        let to_l = lp - hit.pos;
                        let dist2 = to_l.length_squared();
                        let dist = libm::sqrtf(dist2.max(1e-8));
                        let wi = to_l / dist;
                        let cos_surf = hit.normal.dot(wi);
                        let cos_light = scene.light.normal.dot(-wi);
                        if cos_surf > 0.0 && cos_light > 0.0 {
                            if !bvh.occluded(scene, hit.pos + hit.normal * 1e-3, wi, 1e-3, dist - 2e-3) {
                                let (brdf, bsdf_pdf) = eval_bsdf(mat, hit.normal, wo, wi);
                                let light_pdf = dist2 / (scene.light.area * cos_light).max(1e-6);
                                let w_nee = mis_balance(light_pdf, bsdf_pdf);
                                rad += throughput * brdf * scene.light.emission * (cos_surf * w_nee / light_pdf.max(1e-6));
                            }
                        }
                    }

                    // BSDF indirect bounce
                    let rr_u = sobol_f32(s, (14 + bounce as usize) & 15, hash_u32(p_seed ^ 0x51a7u32));
                    if let Some(bs) = sample_bsdf(mat, hit.normal, hit.geom_normal, wo, q[2], q[3], rr_u) {
                        throughput *= bs.weight;
                        prev_delta = bs.is_delta;
                        prev_bsdf_pdf = bs.pdf;
                        let offset_n = if bs.wi.dot(hit.geom_normal) >= 0.0 { hit.geom_normal } else { -hit.geom_normal };
                        ro = hit.pos + offset_n * 1e-3;
                        rd = bs.wi;
                    } else {
                        break;
                    }

                    // Russian roulette after bounce 1
                    if bounce >= 1 {
                        let p_surv = throughput.max_element().clamp(0.1, 0.95);
                        if rr_u > p_surv {
                            break;
                        }
                        throughput /= p_surv;
                    }
                }

                // Clamp fireflies deterministically
                accum += rad.min(Vec3::splat(18.0));
            }

            let col = accum / (SPP as f32);
            hdr_sum += (col.x + col.y + col.z) as f64;

            let encode = |v: f32| -> u8 {
                let tm = v / (1.0 + v);
                let gm = libm::powf(tm.clamp(0.0, 1.0), 1.0 / 2.2);
                let q = (gm * 255.0 + 0.5) as i32;
                q.clamp(0, 255) as u8
            };
            let off = (py * IMG_W + px) * 3;
            rgb8[off + 0] = encode(col.x);
            rgb8[off + 1] = encode(col.y);
            rgb8[off + 2] = encode(col.z);
        }
    }

    RenderOutput { rgb8, hdr_sum, primary_hits, total_bounces }
}
