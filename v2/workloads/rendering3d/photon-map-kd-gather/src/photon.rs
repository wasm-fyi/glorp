use alloc::vec::Vec;
use glam::Vec3;

use crate::kdtree::{Photon, PhotonKdTree};
use crate::rng::{f32_sqrt, halton, sample_cone, sample_cosine_hemisphere, Rng, PI};
use crate::scene::{refract, schlick_fresnel, MaterialKind, Ray, Scene};

pub struct PhotonMaps {
    pub global: PhotonKdTree,
    pub caustic: PhotonKdTree,
    pub global_emitted: u32,
    pub caustic_emitted: u32,
}

/// Trace a single photon path with Russian Roulette until absorption or max depth.
fn trace_photon(
    scene: &Scene,
    mut ray: Ray,
    mut power: Vec3,
    caustic_only: bool,
    rng: &mut Rng,
    out: &mut Vec<Photon>,
) {
    let mut had_specular = false;

    for depth in 0..8u32 {
        let hit = match scene.intersect(&ray, 1e-3, 1e4) {
            Some(h) => h,
            None => break,
        };

        let mat = scene.materials[hit.mat_id as usize];
        match mat.kind {
            MaterialKind::Emissive => break,
            MaterialKind::Diffuse => {
                if caustic_only {
                    // Caustic photon map only stores L S+ D paths
                    if had_specular {
                        out.push(Photon::new(hit.pos, power, ray.dir));
                    }
                    break;
                } else {
                    // Global photon map stores diffuse hits (skipping caustic-only duplicates after specular)
                    if !had_specular {
                        out.push(Photon::new(hit.pos, power, ray.dir));
                    }
                    // Russian roulette continuation based on max spectral reflectance
                    let p_survive = mat.albedo.max_element().clamp(0.05, 0.90);
                    if depth >= 1 && rng.next_f32() > p_survive {
                        break;
                    }
                    let inv_p = if depth >= 1 { 1.0 / p_survive } else { 1.0 };
                    power = power * mat.albedo * inv_p;

                    let u1 = rng.next_f32();
                    let u2 = rng.next_f32();
                    let new_dir = sample_cosine_hemisphere(u1, u2, hit.normal);
                    ray = Ray::new(hit.pos + hit.normal * 1e-3, new_dir);
                    had_specular = false;
                }
            }
            MaterialKind::Mirror => {
                had_specular = true;
                let refl = ray.dir - hit.normal * (2.0 * ray.dir.dot(hit.normal));
                power *= mat.albedo;
                ray = Ray::new(hit.pos + hit.normal * 1e-3, refl.normalize());
            }
            MaterialKind::Glass => {
                had_specular = true;
                let (eta_i, eta_t) = if hit.front_face {
                    (1.0, mat.ior)
                } else {
                    (mat.ior, 1.0)
                };
                let eta = eta_i / eta_t;
                let cos_i = (-ray.dir.dot(hit.normal)).clamp(0.0, 1.0);
                let fresnel = schlick_fresnel(cos_i, eta_i, eta_t);

                if rng.next_f32() < fresnel {
                    let refl = ray.dir - hit.normal * (2.0 * ray.dir.dot(hit.normal));
                    ray = Ray::new(hit.pos + hit.normal * 1e-3, refl.normalize());
                } else if let Some(refr) = refract(ray.dir, hit.normal, eta) {
                    power *= mat.albedo;
                    ray = Ray::new(hit.pos - hit.normal * 1e-3, refr);
                } else {
                    // Total internal reflection
                    let refl = ray.dir - hit.normal * (2.0 * ray.dir.dot(hit.normal));
                    ray = Ray::new(hit.pos + hit.normal * 1e-3, refl.normalize());
                }
            }
        }
    }
}

/// Pass 1: Emit and trace Global + Caustic photon maps and build left-balanced 3D KD-Trees.
pub fn build_photon_maps(scene: &Scene) -> PhotonMaps {
    let global_emitted: u32 = 12_000;
    let caustic_emitted: u32 = 10_000;

    let total_light_flux = scene.light.emission * (scene.light.area * PI);
    let mut rng = Rng::new(0xC0FFEE_2026_1218, 0x517CC1B727220A95);

    // 1. Global photon pass using Halton quasi-Monte Carlo emission
    let mut global_raw = Vec::with_capacity(20_000);
    for i in 1..=global_emitted {
        let lu = halton(i, 2) * 2.0 - 1.0;
        let lv = halton(i, 3) * 2.0 - 1.0;
        let origin = scene.light.center
            + scene.light.half_u * lu
            + scene.light.half_v * lv
            + scene.light.normal * 1e-3;
        let du = halton(i, 5);
        let dv = halton(i, 7);
        let dir = sample_cosine_hemisphere(du, dv, scene.light.normal);
        trace_photon(
            scene,
            Ray::new(origin, dir),
            total_light_flux,
            false,
            &mut rng,
            &mut global_raw,
        );
    }

    // 2. Caustic photon pass: projection-map directly toward the 4 specular/glass spheres
    let mut caustic_raw = Vec::with_capacity(14_000);
    let per_sphere = caustic_emitted / 4;
    for s_idx in 0..4usize {
        let sph = scene.spheres[s_idx];
        for i in 1..=per_sphere {
            let idx = (s_idx as u32) * per_sphere + i;
            let lu = halton(idx, 2) * 2.0 - 1.0;
            let lv = halton(idx, 3) * 2.0 - 1.0;
            let origin = scene.light.center
                + scene.light.half_u * lu
                + scene.light.half_v * lv
                + scene.light.normal * 1e-3;

            let to_sph = sph.center - origin;
            let dist = to_sph.length();
            let axis = to_sph * (1.0 / dist);
            let sin_max = (sph.radius * 1.04 / dist).clamp(0.01, 0.98);
            let cos_max = f32_sqrt((1.0 - sin_max * sin_max).max(0.0));

            let u1 = rng.next_f32();
            let u2 = rng.next_f32();
            let (dir, solid_angle) = sample_cone(u1, u2, axis, cos_max);
            let cos_emit = dir.dot(scene.light.normal).max(0.0);
            // Weight caustic photon flux by projected solid angle fraction
            let weight = (solid_angle * cos_emit) / PI;
            if weight > 1e-5 {
                let power = total_light_flux * weight;
                trace_photon(
                    scene,
                    Ray::new(origin, dir),
                    power,
                    true,
                    &mut rng,
                    &mut caustic_raw,
                );
            }
        }
    }

    let mut global_tree = PhotonKdTree::build(global_raw);
    global_tree.scale_powers(1.0 / (global_emitted as f32));

    let mut caustic_tree = PhotonKdTree::build(caustic_raw);
    caustic_tree.scale_powers(1.0 / (per_sphere as f32));

    PhotonMaps {
        global: global_tree,
        caustic: caustic_tree,
        global_emitted,
        caustic_emitted,
    }
}
