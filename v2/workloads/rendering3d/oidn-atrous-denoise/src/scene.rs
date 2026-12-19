use core::arch::wasm32::{f32x4_extract_lane, f32x4_floor, f32x4_splat, f32x4_sqrt};
use glam::Vec3;

#[inline]
fn sqrt_f32(x: f32) -> f32 {
    f32x4_extract_lane::<0>(f32x4_sqrt(f32x4_splat(x)))
}

#[inline]
fn floor_f32(x: f32) -> f32 {
    f32x4_extract_lane::<0>(f32x4_floor(f32x4_splat(x)))
}

pub const IMG_W: usize = 96;
pub const IMG_H: usize = 96;
pub const PIXELS: usize = IMG_W * IMG_H;

#[derive(Clone, Copy)]
pub struct PixelGuide {
    pub albedo: [f32; 4],
    pub normal: [f32; 4],
    pub depth: f32,
    pub grad_z_x: f32,
    pub grad_z_y: f32,
}

pub struct GBuffer {
    pub noisy: [[f32; 4]; PIXELS],
    pub reference: [[f32; 4]; PIXELS],
    pub variance: [f32; PIXELS],
    pub guide: [PixelGuide; PIXELS],
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn rand_f32(state: &mut u64) -> f32 {
    let u = (splitmix64(state) >> 40) as u32;
    (u as f32) * (1.0 / 16777216.0)
}

#[inline]
fn intersect_sphere(ro: Vec3, rd: Vec3, center: Vec3, radius: f32) -> Option<(f32, Vec3)> {
    let oc = ro - center;
    let b = oc.dot(rd);
    let c = oc.dot(oc) - radius * radius;
    let disc = b * b - c;
    if disc < 0.0 {
        return None;
    }
    let s = sqrt_f32(disc);
    let t = -b - s;
    if t > 0.01 {
        let p = ro + rd * t;
        Some((t, (p - center).normalize()))
    } else {
        None
    }
}

pub fn synthesize_cornell_gbuffer(gb: &mut GBuffer) {
    let ro = Vec3::new(0.0, 1.0, 3.6);
    let light_pos = Vec3::new(0.0, 1.92, 0.0);
    let mut rng: u64 = 0x4F49444E44454E31;

    for y in 0..IMG_H {
        let ny = 1.0 - 2.0 * ((y as f32 + 0.5) / IMG_H as f32);
        for x in 0..IMG_W {
            let nx = 2.0 * ((x as f32 + 0.5) / IMG_W as f32) - 1.0;
            let rd = Vec3::new(nx * 0.62, ny * 0.62, -1.0).normalize();

            let mut best_t = 100.0_f32;
            let mut hit_n = Vec3::new(0.0, 0.0, 1.0);
            let mut albedo = Vec3::new(0.72, 0.72, 0.72);
            let mut is_light = false;

            // Cornell box walls (x in [-1.4, 1.4], y in [0.0, 2.0], z in [-1.4, 1.4])
            if rd.y < -1e-4 {
                let t = -ro.y / rd.y;
                if t > 0.01 && t < best_t {
                    let p = ro + rd * t;
                    if p.x.abs() <= 1.4 && p.z >= -1.4 && p.z <= 1.4 {
                        best_t = t;
                        hit_n = Vec3::new(0.0, 1.0, 0.0);
                        // Checkerboard subtle floor albedo
                        let chk = ((floor_f32(p.x * 2.0) + floor_f32(p.z * 2.0)) as i32) & 1;
                        albedo = if chk == 0 {
                            Vec3::new(0.75, 0.73, 0.70)
                        } else {
                            Vec3::new(0.55, 0.54, 0.52)
                        };
                    }
                }
            }
            if rd.y > 1e-4 {
                let t = (2.0 - ro.y) / rd.y;
                if t > 0.01 && t < best_t {
                    let p = ro + rd * t;
                    if p.x.abs() <= 1.4 && p.z >= -1.4 && p.z <= 1.4 {
                        best_t = t;
                        hit_n = Vec3::new(0.0, -1.0, 0.0);
                        if p.x.abs() < 0.4 && p.z.abs() < 0.4 {
                            albedo = Vec3::new(1.0, 0.96, 0.88);
                            is_light = true;
                        } else {
                            albedo = Vec3::new(0.74, 0.74, 0.74);
                        }
                    }
                }
            }
            if rd.x < -1e-4 {
                let t = (-1.4 - ro.x) / rd.x;
                if t > 0.01 && t < best_t {
                    let p = ro + rd * t;
                    if p.y >= 0.0 && p.y <= 2.0 && p.z >= -1.4 && p.z <= 1.4 {
                        best_t = t;
                        hit_n = Vec3::new(1.0, 0.0, 0.0);
                        albedo = Vec3::new(0.78, 0.14, 0.12); // Red left wall
                    }
                }
            }
            if rd.x > 1e-4 {
                let t = (1.4 - ro.x) / rd.x;
                if t > 0.01 && t < best_t {
                    let p = ro + rd * t;
                    if p.y >= 0.0 && p.y <= 2.0 && p.z >= -1.4 && p.z <= 1.4 {
                        best_t = t;
                        hit_n = Vec3::new(-1.0, 0.0, 0.0);
                        albedo = Vec3::new(0.14, 0.72, 0.22); // Green right wall
                    }
                }
            }
            if rd.z < -1e-4 {
                let t = (-1.4 - ro.z) / rd.z;
                if t > 0.01 && t < best_t {
                    let p = ro + rd * t;
                    if p.x.abs() <= 1.4 && p.y >= 0.0 && p.y <= 2.0 {
                        best_t = t;
                        hit_n = Vec3::new(0.0, 0.0, 1.0);
                        albedo = Vec3::new(0.72, 0.72, 0.74);
                    }
                }
            }

            // Two foreground spheres (warm ceramic + cool glass/jade)
            if let Some((t, n)) = intersect_sphere(ro, rd, Vec3::new(-0.52, 0.48, -0.35), 0.48) {
                if t < best_t {
                    best_t = t;
                    hit_n = n;
                    albedo = Vec3::new(0.88, 0.76, 0.48);
                    is_light = false;
                }
            }
            if let Some((t, n)) = intersect_sphere(ro, rd, Vec3::new(0.50, 0.38, 0.12), 0.38) {
                if t < best_t {
                    best_t = t;
                    hit_n = n;
                    albedo = Vec3::new(0.32, 0.62, 0.86);
                    is_light = false;
                }
            }

            let hit_p = ro + rd * best_t;
            let clean = if is_light {
                Vec3::new(3.2, 3.0, 2.7)
            } else {
                let to_l = light_pos - hit_p;
                let d2 = to_l.dot(to_l) + 0.35;
                let l_dir = to_l / sqrt_f32(d2);
                let ndotl = hit_n.dot(l_dir).max(0.0);
                let direct = albedo * (2.6 * ndotl / d2);
                // Smooth indirect color bleeding approximation from red/green walls
                let bleed_r = ((1.4 - hit_p.x) * 0.35).max(0.0) * 0.16;
                let bleed_g = ((1.4 + hit_p.x) * 0.35).max(0.0) * 0.14;
                let indirect = albedo * Vec3::new(0.18 + bleed_r, 0.18 + bleed_g, 0.18);
                direct + indirect
            };

            // Add 1-spp Monte Carlo variance proportional to indirect bounce & grazing angle
            let noise_sigma = if is_light {
                0.02
            } else {
                0.14 + 0.18 * (1.0 - hit_n.dot(-rd).abs()).max(0.0)
            };
            let n_r = (rand_f32(&mut rng) + rand_f32(&mut rng) - 1.0) * noise_sigma;
            let n_g = (rand_f32(&mut rng) + rand_f32(&mut rng) - 1.0) * noise_sigma;
            let n_b = (rand_f32(&mut rng) + rand_f32(&mut rng) - 1.0) * noise_sigma;

            let noisy_c = Vec3::new(
                (clean.x + clean.x * n_r + n_r * 0.35).max(0.0),
                (clean.y + clean.y * n_g + n_g * 0.35).max(0.0),
                (clean.z + clean.z * n_b + n_b * 0.35).max(0.0),
            );

            let idx = y * IMG_W + x;
            gb.reference[idx] = [clean.x, clean.y, clean.z, 1.0];
            gb.noisy[idx] = [noisy_c.x, noisy_c.y, noisy_c.z, 1.0];
            gb.variance[idx] = noise_sigma * noise_sigma;
            gb.guide[idx] = PixelGuide {
                albedo: [albedo.x, albedo.y, albedo.z, 0.0],
                normal: [hit_n.x, hit_n.y, hit_n.z, 0.0],
                depth: best_t,
                grad_z_x: 0.0,
                grad_z_y: 0.0,
            };
        }
    }

    // Compute screen-space depth gradients for edge-stopping depth test
    for y in 0..IMG_H {
        for x in 0..IMG_W {
            let idx = y * IMG_W + x;
            let xl = if x > 0 { x - 1 } else { x };
            let xr = if x + 1 < IMG_W { x + 1 } else { x };
            let yu = if y > 0 { y - 1 } else { y };
            let yd = if y + 1 < IMG_H { y + 1 } else { y };
            gb.guide[idx].grad_z_x = 0.5 * (gb.guide[y * IMG_W + xr].depth - gb.guide[y * IMG_W + xl].depth);
            gb.guide[idx].grad_z_y = 0.5 * (gb.guide[yd * IMG_W + x].depth - gb.guide[yu * IMG_W + x].depth);
        }
    }
}
