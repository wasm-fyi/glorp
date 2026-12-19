use crate::bvh::SceneBvh;
use crate::medium::{
    henyey_greenstein_pdf, make_orthonormal_basis, sample_henyey_greenstein, HeterogeneousMedium,
};
use crate::sobol::SobolQmc;
use glam::Vec3;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[link(wasm_import_module = "v3_tally")]
extern "C" {
    fn tally_reset();
    fn tally_record(bin: i32, direct: f64, scatter: f64);
    fn tally_digest() -> u64;
}

#[inline]
fn next_f32(rng: &mut ChaCha8Rng) -> f32 {
    ((rng.next_u32() >> 8) as f32 * (1.0 / 16_777_216.0)).clamp(1e-6, 0.999999)
}

fn sample_cosine_hemisphere(n: Vec3, u1: f32, u2: f32) -> Vec3 {
    let r = libm::sqrtf(u1);
    let phi = 2.0 * core::f32::consts::PI * u2;
    let x = r * libm::cosf(phi);
    let y = r * libm::sinf(phi);
    let z = libm::sqrtf((1.0 - u1).max(0.0));
    let (t, b) = make_orthonormal_basis(n);
    (t * x + b * y + n * z).normalize()
}

/// Evaluates ratio-tracking transmittance along shadow ray to point light.
fn shadow_transmittance(
    bvh: &SceneBvh,
    medium: &HeterogeneousMedium,
    orig: Vec3,
    target: Vec3,
    rng: &mut ChaCha8Rng,
    visits: &mut u64,
) -> Vec3 {
    let delta = target - orig;
    let dist = delta.length();
    if dist < 1e-4 {
        return Vec3::ONE;
    }
    let dir = delta / dist;
    if bvh.intersect_ray(orig, dir, dist - 1e-3, visits).is_some() {
        return Vec3::ZERO;
    }

    // Ratio tracking through heterogeneous medium
    let mut tr = Vec3::ONE;
    let mut t = 0.0f32;
    let inv_maj = 1.0 / medium.sigma_maj;
    for _ in 0..16 {
        t += -libm::logf(next_f32(rng)) * inv_maj;
        if t >= dist {
            break;
        }
        let vox = medium.sample_voxel(orig + dir * t);
        let sigma_t = vox.sigma_a + vox.sigma_s;
        tr *= (Vec3::ONE - sigma_t * inv_maj).max(Vec3::ZERO);
        if tr.max_element() < 1e-4 {
            return Vec3::ZERO;
        }
    }
    tr
}

pub fn run_monte_carlo_transport() -> (u64, u64, f64) {
    unsafe { tally_reset() };

    let bvh = SceneBvh::build_reactor_scene();
    let medium = HeterogeneousMedium::build();
    let mut sobol = SobolQmc::new(0x5048_4F54_4F4E_4D43);
    let mut rng = ChaCha8Rng::seed_from_u64(0x9E37_79B9_7F4A_7C15);

    let light_pos = Vec3::new(-1.15, 1.35, -1.05);
    let light_power = Vec3::new(18.0, 15.5, 13.0);

    let mut total_visits: u64 = 0;
    let mut total_energy: f64 = 0.0;
    const NUM_PATHS: usize = 2048;

    for _p in 0..NUM_PATHS {
        let q = sobol.next_point();
        // Sample isotropic / collimated photon emission from spherical source
        let cos_th = 1.0 - 2.0 * q[0];
        let sin_th = libm::sqrtf((1.0 - cos_th * cos_th).max(0.0));
        let phi = 2.0 * core::f32::consts::PI * q[1];
        let mut dir = Vec3::new(
            sin_th * libm::cosf(phi),
            cos_th,
            sin_th * libm::sinf(phi),
        )
        .normalize();
        let mut pos = light_pos + dir * 0.08;
        let mut beta = light_power * 0.01;
        let mut last_nee_direct = 0.0f64;

        for bounce in 0..10 {
            let hit_opt = bvh.intersect_ray(pos, dir, 12.0, &mut total_visits);
            let t_surf = hit_opt.as_ref().map(|h| h.t).unwrap_or(12.0);

            // Woodcock delta-tracking free-flight distance sampling
            let mut t_med = 0.0f32;
            let mut medium_scatter = false;
            for _step in 0..24 {
                let u_dist = if bounce == 0 && _step == 0 {
                    q[2].max(1e-5)
                } else {
                    next_f32(&mut rng)
                };
                t_med += -libm::logf(u_dist) / medium.sigma_maj;
                if t_med >= t_surf {
                    break;
                }
                let p_cand = pos + dir * t_med;
                let vox = medium.sample_voxel(p_cand);
                let sigma_t = (vox.sigma_a + vox.sigma_s).max_element();
                let u_null = if bounce == 0 && _step == 0 { q[3] } else { next_f32(&mut rng) };
                if u_null < sigma_t / medium.sigma_maj {
                    // Real medium collision
                    pos = p_cand;
                    let albedo_m = vox.sigma_s / (vox.sigma_a + vox.sigma_s).max(Vec3::splat(1e-5));
                    beta *= albedo_m;

                    // Next-Event Estimation (NEE) toward source
                    let to_light = light_pos - pos;
                    let d2 = to_light.length_squared().max(0.05);
                    let l_dir = to_light / libm::sqrtf(d2);
                    let tr = shadow_transmittance(&bvh, &medium, pos, light_pos, &mut rng, &mut total_visits);
                    let phase = henyey_greenstein_pdf(dir.dot(l_dir), vox.g);
                    let nee = beta * tr * light_power * (phase / d2);
                    let lum = (nee.x + nee.y + nee.z) as f64 * (1.0 / 3.0);
                    last_nee_direct += lum;

                    let (u1, u2) = if bounce == 0 {
                        (q[4], q[5])
                    } else {
                        (next_f32(&mut rng), next_f32(&mut rng))
                    };
                    dir = sample_henyey_greenstein(dir, vox.g, u1, u2);
                    medium_scatter = true;
                    break;
                }
            }

            if !medium_scatter {
                let hit = match hit_opt {
                    Some(h) => h,
                    None => break,
                };
                pos += dir * hit.t + hit.normal * 1e-3;
                let mat = &bvh.mats[hit.mat_id as usize];

                if mat.is_detector {
                    let bx = (((pos.x + 2.0) * 1.5) as i32).clamp(0, 5);
                    let by = (((pos.y + 2.0) * 1.5) as i32).clamp(0, 4);
                    let bin = mat.bin_base as i32 + (by * 6 + bx);
                    let scatter_val = ((beta.x + beta.y + beta.z) as f64) * (1.0 / 3.0);
                    unsafe { tally_record(bin, last_nee_direct, scatter_val) };
                    total_energy += last_nee_direct + scatter_val;
                    last_nee_direct = 0.0;
                }

                // NEE on diffuse surface bounce
                let to_light = light_pos - pos;
                let d2 = to_light.length_squared().max(0.05);
                let l_dir = to_light / libm::sqrtf(d2);
                let ndl = hit.normal.dot(l_dir).max(0.0);
                if ndl > 0.0 {
                    let tr = shadow_transmittance(&bvh, &medium, pos, light_pos, &mut rng, &mut total_visits);
                    let brdf = mat.albedo * core::f32::consts::FRAC_1_PI;
                    let nee = beta * brdf * tr * light_power * (ndl / d2);
                    last_nee_direct += ((nee.x + nee.y + nee.z) as f64) * (1.0 / 3.0);
                }

                let (u_spec, u1, u2) = if bounce < 2 {
                    (q[6 + bounce], q[8 + bounce], q[10 + bounce.min(1)])
                } else {
                    (next_f32(&mut rng), next_f32(&mut rng), next_f32(&mut rng))
                };

                if u_spec < mat.spec_prob {
                    dir = (dir - hit.normal * (2.0 * dir.dot(hit.normal))).normalize();
                } else {
                    dir = sample_cosine_hemisphere(hit.normal, u1, u2);
                }
                beta *= mat.albedo;
            }

            // Russian roulette path termination after bounce 2
            if bounce >= 2 {
                let surv = beta.max_element().clamp(0.05, 0.92);
                if next_f32(&mut rng) > surv {
                    break;
                }
                beta /= surv;
            }
        }
    }

    let digest = unsafe { tally_digest() };
    (digest, total_visits, total_energy)
}
