use alloc::vec;
use alloc::vec::Vec;
use glam::Vec3;

use crate::kdtree::{DirLut, KnnQuery};
use crate::photon::PhotonMaps;
use crate::rng::{f32_sqrt, sample_cosine_hemisphere, Rng, INV_PI};
use crate::scene::{refract, schlick_fresnel, HitRecord, MaterialKind, Ray, Scene};

pub const IMG_W: usize = 64;
pub const IMG_H: usize = 64;

pub struct RenderOutput {
    pub rgb8: Vec<u8>,
    pub caustic_sum: f64,
    pub indirect_sum: f64,
    pub direct_sum: f64,
    pub primary_hits: u32,
}

/// Direct area-light illumination with stratified 2x2 shadow rays.
fn direct_illumination(scene: &Scene, hit: &HitRecord, rng: &mut Rng) -> Vec3 {
    let mut sum = Vec3::ZERO;
    let light = &scene.light;
    let origin = hit.pos + hit.normal * 1.5e-3;

    for sy in 0..2 {
        for sx in 0..2 {
            let u = ((sx as f32) + rng.next_f32()) * 0.5 * 2.0 - 1.0;
            let v = ((sy as f32) + rng.next_f32()) * 0.5 * 2.0 - 1.0;
            let lpos = light.center + light.half_u * u + light.half_v * v;
            let to_light = lpos - origin;
            let dist2 = to_light.length_squared();
            let dist = f32_sqrt(dist2);
            let ldir = to_light * (1.0 / dist);

            let cos_surf = hit.normal.dot(ldir);
            let cos_light = (-ldir).dot(light.normal);
            if cos_surf <= 0.0 || cos_light <= 0.0 {
                continue;
            }
            if !scene.occluded(origin, ldir, dist - 2e-3) {
                let geom = (cos_surf * cos_light) / (dist2 + 1e-4);
                sum += light.emission * geom;
            }
        }
    }

    sum * (light.area * 0.25 * INV_PI)
}

/// Recursive Pass-2 radiance evaluation combining direct light, caustic kNN gather,
/// and 1-bounce final gather into the global photon KD-Tree.
fn trace_camera_ray(
    scene: &Scene,
    maps: &PhotonMaps,
    lut: &DirLut,
    knn: &mut KnnQuery,
    ray: Ray,
    depth: u32,
    rng: &mut Rng,
    caustic_acc: &mut f64,
    indirect_acc: &mut f64,
    direct_acc: &mut f64,
) -> Vec3 {
    if depth >= 5 {
        return Vec3::ZERO;
    }

    let hit = match scene.intersect(&ray, 1e-3, 1e4) {
        Some(h) => h,
        None => return Vec3::ZERO,
    };

    let mat = scene.materials[hit.mat_id as usize];
    match mat.kind {
        MaterialKind::Emissive => mat.emission,
        MaterialKind::Diffuse => {
            let direct = direct_illumination(scene, &hit, rng) * mat.albedo;

            // 1. Caustic photon map cone-filtered kNN estimate (k=28, r=0.45, cone_k=1.15)
            knn.reset(28, 0.45);
            knn.locate(&maps.caustic, hit.pos);
            let caustic_irrad = knn.cone_filtered_irradiance(&maps.caustic, lut, hit.normal, 1.15);
            let caustic = caustic_irrad * mat.albedo * INV_PI;

            // 2. Indirect diffuse radiance: 1-bounce Final Gather on primary hit, direct global kNN on deeper bounces
            let indirect = if depth == 0 {
                let mut fg_sum = Vec3::ZERO;
                let fg_samples = 4u32;
                for s in 0..fg_samples {
                    let u1 = ((s as f32) + rng.next_f32()) * 0.25;
                    let u2 = rng.next_f32();
                    let fg_dir = sample_cosine_hemisphere(u1, u2, hit.normal);
                    let fg_ray = Ray::new(hit.pos + hit.normal * 1.5e-3, fg_dir);
                    if let Some(fg_hit) = scene.intersect(&fg_ray, 1e-3, 1e4) {
                        let fg_mat = scene.materials[fg_hit.mat_id as usize];
                        if fg_mat.kind == MaterialKind::Diffuse {
                            knn.reset(24, 0.85);
                            knn.locate(&maps.global, fg_hit.pos);
                            let g_irrad =
                                knn.cone_filtered_irradiance(&maps.global, lut, fg_hit.normal, 1.25);
                            fg_sum += g_irrad * fg_mat.albedo * INV_PI;
                        } else if fg_mat.kind == MaterialKind::Emissive {
                            fg_sum += fg_mat.emission * 0.15;
                        }
                    }
                }
                fg_sum * (mat.albedo * (1.0 / (fg_samples as f32)))
            } else {
                knn.reset(24, 0.85);
                knn.locate(&maps.global, hit.pos);
                let g_irrad = knn.cone_filtered_irradiance(&maps.global, lut, hit.normal, 1.25);
                g_irrad * mat.albedo * INV_PI
            };

            if depth == 0 {
                *direct_acc += (direct.x + direct.y + direct.z) as f64;
                *caustic_acc += (caustic.x + caustic.y + caustic.z) as f64;
                *indirect_acc += (indirect.x + indirect.y + indirect.z) as f64;
            }

            direct + caustic + indirect
        }
        MaterialKind::Mirror => {
            let refl = (ray.dir - hit.normal * (2.0 * ray.dir.dot(hit.normal))).normalize();
            let next_ray = Ray::new(hit.pos + hit.normal * 1.5e-3, refl);
            mat.albedo
                * trace_camera_ray(
                    scene,
                    maps,
                    lut,
                    knn,
                    next_ray,
                    depth + 1,
                    rng,
                    caustic_acc,
                    indirect_acc,
                    direct_acc,
                )
        }
        MaterialKind::Glass => {
            let (eta_i, eta_t) = if hit.front_face {
                (1.0, mat.ior)
            } else {
                (mat.ior, 1.0)
            };
            let eta = eta_i / eta_t;
            let cos_i = (-ray.dir.dot(hit.normal)).clamp(0.0, 1.0);
            let fresnel = schlick_fresnel(cos_i, eta_i, eta_t);
            let refl_dir = (ray.dir - hit.normal * (2.0 * ray.dir.dot(hit.normal))).normalize();

            if let Some(refr_dir) = refract(ray.dir, hit.normal, eta) {
                let refl_col = if fresnel > 0.04 {
                    trace_camera_ray(
                        scene,
                        maps,
                        lut,
                        knn,
                        Ray::new(hit.pos + hit.normal * 1.5e-3, refl_dir),
                        depth + 1,
                        rng,
                        caustic_acc,
                        indirect_acc,
                        direct_acc,
                    )
                } else {
                    Vec3::ZERO
                };
                let refr_col = trace_camera_ray(
                    scene,
                    maps,
                    lut,
                    knn,
                    Ray::new(hit.pos - hit.normal * 1.5e-3, refr_dir),
                    depth + 1,
                    rng,
                    caustic_acc,
                    indirect_acc,
                    direct_acc,
                );
                refl_col * fresnel + refr_col * ((1.0 - fresnel) * mat.albedo)
            } else {
                trace_camera_ray(
                    scene,
                    maps,
                    lut,
                    knn,
                    Ray::new(hit.pos + hit.normal * 1.5e-3, refl_dir),
                    depth + 1,
                    rng,
                    caustic_acc,
                    indirect_acc,
                    direct_acc,
                )
            }
        }
    }
}

/// ACES filmic tone map + fast deterministic gamma encoding to u8 (exercises saturating float-to-int).
#[inline]
fn tonemap_to_u8(v: f32) -> u8 {
    let x = (v * 0.65).max(0.0);
    let mapped = (x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14);
    let clamped = mapped.clamp(0.0, 1.0);
    // Approximate sRGB gamma 2.0 via sqrt for exact cross-engine IEEE-754 determinism
    let gamma = f32_sqrt(clamped);
    (gamma * 255.0 + 0.5) as u8
}

/// Pass 2: Render 64x64 stratified 2x2 supersampled Cornell caustic image.
pub fn render_frame(scene: &Scene, maps: &PhotonMaps, lut: &DirLut) -> RenderOutput {
    let mut rgb8 = vec![0u8; IMG_W * IMG_H * 3];
    let mut knn = KnnQuery::new(32);
    let mut rng = Rng::new(0x9E37_79B9_7F4A_7C15, 0xD1B5_4A32_D192_ED03);

    let cam_pos = Vec3::new(0.0, 1.85, 1.92);
    let cam_target = Vec3::new(0.0, 1.20, -0.45);
    let forward = (cam_target - cam_pos).normalize();
    let right = forward.cross(Vec3::Y).normalize();
    let up = right.cross(forward).normalize();
    let half_fov = 0.74f32;

    let mut caustic_sum = 0.0f64;
    let mut indirect_sum = 0.0f64;
    let mut direct_sum = 0.0f64;
    let mut primary_hits = 0u32;

    for y in 0..IMG_H {
        for x in 0..IMG_W {
            let mut accum = Vec3::ZERO;
            for sy in 0..2 {
                for sx in 0..2 {
                    let px = ((x as f32) + ((sx as f32) + 0.5) * 0.5) / (IMG_W as f32);
                    let py = ((y as f32) + ((sy as f32) + 0.5) * 0.5) / (IMG_H as f32);
                    let ndc_x = (px * 2.0 - 1.0) * half_fov;
                    let ndc_y = (1.0 - py * 2.0) * half_fov;
                    let dir = (forward + right * ndc_x + up * ndc_y).normalize();
                    let col = trace_camera_ray(
                        scene,
                        maps,
                        lut,
                        &mut knn,
                        Ray::new(cam_pos, dir),
                        0,
                        &mut rng,
                        &mut caustic_sum,
                        &mut indirect_sum,
                        &mut direct_sum,
                    );
                    accum += col;
                    primary_hits += 1;
                }
            }
            let avg = accum * 0.25;
            let idx = (y * IMG_W + x) * 3;
            rgb8[idx] = tonemap_to_u8(avg.x);
            rgb8[idx + 1] = tonemap_to_u8(avg.y);
            rgb8[idx + 2] = tonemap_to_u8(avg.z);
        }
    }

    RenderOutput {
        rgb8,
        caustic_sum,
        indirect_sum,
        direct_sum,
        primary_hits,
    }
}
