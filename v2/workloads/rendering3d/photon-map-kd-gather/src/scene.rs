use crate::rng::f32_sqrt;
use glam::{Vec3, Vec3A};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum MaterialKind {
    Diffuse,
    Mirror,
    Glass,
    Emissive,
}

#[derive(Clone, Copy)]
pub struct Material {
    pub kind: MaterialKind,
    pub albedo: Vec3,
    pub emission: Vec3,
    pub ior: f32,
}

#[derive(Clone, Copy)]
pub struct Ray {
    pub origin: Vec3,
    pub dir: Vec3,
}

impl Ray {
    #[inline]
    pub fn new(origin: Vec3, dir: Vec3) -> Self {
        Self { origin, dir }
    }

    #[inline]
    pub fn at(&self, t: f32) -> Vec3 {
        self.origin + self.dir * t
    }
}

#[derive(Clone, Copy)]
pub struct HitRecord {
    pub pos: Vec3,
    pub normal: Vec3,
    pub front_face: bool,
    pub mat_id: u8,
}

#[derive(Clone, Copy)]
pub struct Sphere {
    pub center: Vec3,
    pub radius: f32,
    pub mat_id: u8,
}

#[derive(Clone, Copy)]
pub struct BoxPrim {
    pub min: Vec3,
    pub max: Vec3,
    pub mat_id: u8,
}

#[derive(Clone, Copy)]
pub struct AreaLight {
    pub center: Vec3,
    pub half_u: Vec3,
    pub half_v: Vec3,
    pub normal: Vec3,
    pub area: f32,
    pub emission: Vec3,
}

pub struct Scene {
    pub materials: [Material; 11],
    /// Exactly 4 spheres packed in SoA layout for SIMD128 4-lane intersection.
    pub spheres: [Sphere; 4],
    pub sph_cx: [f32; 4],
    pub sph_cy: [f32; 4],
    pub sph_cz: [f32; 4],
    pub sph_r2: [f32; 4],
    pub boxes: [BoxPrim; 2],
    pub light: AreaLight,
}

pub const MAT_WHITE_WALL: u8 = 0;
pub const MAT_RED_WALL: u8 = 1;
pub const MAT_GREEN_WALL: u8 = 2;
pub const MAT_BLUE_TINT: u8 = 3;
pub const MAT_GLASS_CROWN: u8 = 4;
pub const MAT_GLASS_FLINT: u8 = 5;
pub const MAT_CHROME: u8 = 6;
pub const MAT_GOLD_SPEC: u8 = 7;
pub const MAT_PEDESTAL: u8 = 8;
pub const MAT_MONOLITH: u8 = 9;
pub const MAT_LIGHT: u8 = 10;

impl Scene {
    pub fn cornell_caustic_scene() -> Self {
        let materials = [
            // 0: White matte plaster
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.76, 0.74, 0.70),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 1: Cornell left crimson wall
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.72, 0.14, 0.12),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 2: Cornell right emerald wall
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.14, 0.62, 0.18),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 3: Back wall soft slate
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.62, 0.68, 0.76),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 4: Crown glass refractive sphere (IOR 1.52)
            Material {
                kind: MaterialKind::Glass,
                albedo: Vec3::new(0.96, 0.99, 0.97),
                emission: Vec3::ZERO,
                ior: 1.52,
            },
            // 5: Dense flint glass sphere (IOR 1.66)
            Material {
                kind: MaterialKind::Glass,
                albedo: Vec3::new(0.98, 0.94, 0.88),
                emission: Vec3::ZERO,
                ior: 1.66,
            },
            // 6: Polished silver mirror sphere
            Material {
                kind: MaterialKind::Mirror,
                albedo: Vec3::new(0.93, 0.94, 0.96),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 7: Warm brass mirror orb
            Material {
                kind: MaterialKind::Mirror,
                albedo: Vec3::new(0.94, 0.78, 0.42),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 8: Pedestal diffuse block
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.80, 0.76, 0.68),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 9: Tall left monolith
            Material {
                kind: MaterialKind::Diffuse,
                albedo: Vec3::new(0.68, 0.66, 0.64),
                emission: Vec3::ZERO,
                ior: 1.0,
            },
            // 10: Ceiling area luminaire
            Material {
                kind: MaterialKind::Emissive,
                albedo: Vec3::ONE,
                emission: Vec3::new(22.0, 19.5, 16.0),
                ior: 1.0,
            },
        ];

        // Room bounds: x in [-2.0, 2.0], y in [0.0, 4.0], z in [-2.0, 2.0]
        let spheres = [
            // Primary caustic crown-glass sphere
            Sphere {
                center: Vec3::new(0.58, 0.72, -0.25),
                radius: 0.72,
                mat_id: MAT_GLASS_CROWN,
            },
            // Secondary flint-glass sphere resting on pedestal
            Sphere {
                center: Vec3::new(-0.82, 1.38, 0.35),
                radius: 0.48,
                mat_id: MAT_GLASS_FLINT,
            },
            // Mirror chrome sphere
            Sphere {
                center: Vec3::new(-0.78, 0.62, -0.78),
                radius: 0.62,
                mat_id: MAT_CHROME,
            },
            // Small brass caustic reflector orb
            Sphere {
                center: Vec3::new(1.05, 0.36, 0.85),
                radius: 0.36,
                mat_id: MAT_GOLD_SPEC,
            },
        ];

        let boxes = [
            // Pedestal under flint-glass sphere
            BoxPrim {
                min: Vec3::new(-1.32, 0.0, -0.15),
                max: Vec3::new(-0.32, 0.90, 0.85),
                mat_id: MAT_PEDESTAL,
            },
            // Right-rear architectural baffle box
            BoxPrim {
                min: Vec3::new(0.85, 0.0, -1.72),
                max: Vec3::new(1.75, 1.55, -1.05),
                mat_id: MAT_MONOLITH,
            },
        ];

        let light = AreaLight {
            center: Vec3::new(0.0, 3.98, 0.0),
            half_u: Vec3::new(0.75, 0.0, 0.0),
            half_v: Vec3::new(0.0, 0.0, 0.75),
            normal: Vec3::new(0.0, -1.0, 0.0),
            area: 1.5 * 1.5,
            emission: Vec3::new(22.0, 19.5, 16.0),
        };

        let sph_cx = [
            spheres[0].center.x,
            spheres[1].center.x,
            spheres[2].center.x,
            spheres[3].center.x,
        ];
        let sph_cy = [
            spheres[0].center.y,
            spheres[1].center.y,
            spheres[2].center.y,
            spheres[3].center.y,
        ];
        let sph_cz = [
            spheres[0].center.z,
            spheres[1].center.z,
            spheres[2].center.z,
            spheres[3].center.z,
        ];
        let sph_r2 = [
            spheres[0].radius * spheres[0].radius,
            spheres[1].radius * spheres[1].radius,
            spheres[2].radius * spheres[2].radius,
            spheres[3].radius * spheres[3].radius,
        ];

        Self {
            materials,
            spheres,
            sph_cx,
            sph_cy,
            sph_cz,
            sph_r2,
            boxes,
            light,
        }
    }

    /// SIMD128 4-sphere simultaneous ray-sphere intersection test.
    #[inline]
    fn intersect_spheres_simd(&self, ray: &Ray, t_min: f32, t_max: f32) -> (f32, i32) {
        #[cfg(target_arch = "wasm32")]
        unsafe {
            use core::arch::wasm32::*;
            let ox = f32x4_splat(ray.origin.x);
            let oy = f32x4_splat(ray.origin.y);
            let oz = f32x4_splat(ray.origin.z);
            let dx = f32x4_splat(ray.dir.x);
            let dy = f32x4_splat(ray.dir.y);
            let dz = f32x4_splat(ray.dir.z);

            let cx = v128_load(self.sph_cx.as_ptr() as *const v128);
            let cy = v128_load(self.sph_cy.as_ptr() as *const v128);
            let cz = v128_load(self.sph_cz.as_ptr() as *const v128);
            let r2 = v128_load(self.sph_r2.as_ptr() as *const v128);

            let ocx = f32x4_sub(ox, cx);
            let ocy = f32x4_sub(oy, cy);
            let ocz = f32x4_sub(oz, cz);

            let b = f32x4_add(
                f32x4_add(f32x4_mul(ocx, dx), f32x4_mul(ocy, dy)),
                f32x4_mul(ocz, dz),
            );
            let c = f32x4_sub(
                f32x4_add(
                    f32x4_add(f32x4_mul(ocx, ocx), f32x4_mul(ocy, ocy)),
                    f32x4_mul(ocz, ocz),
                ),
                r2,
            );
            let disc = f32x4_sub(f32x4_mul(b, b), c);
            let zero = f32x4_splat(0.0);
            let hit_mask = f32x4_ge(disc, zero);
            if !v128_any_true(hit_mask) {
                return (t_max, -1);
            }
            let safe_disc = f32x4_max(disc, zero);
            let sqrt_d = f32x4_sqrt(safe_disc);
            let neg_b = f32x4_neg(b);
            let t0 = f32x4_sub(neg_b, sqrt_d);
            let t1 = f32x4_add(neg_b, sqrt_d);

            let mut t0_arr = [0.0f32; 4];
            let mut t1_arr = [0.0f32; 4];
            let mut d_arr = [0.0f32; 4];
            v128_store(t0_arr.as_mut_ptr() as *mut v128, t0);
            v128_store(t1_arr.as_mut_ptr() as *mut v128, t1);
            v128_store(d_arr.as_mut_ptr() as *mut v128, disc);

            let mut best_t = t_max;
            let mut best_idx = -1i32;
            for i in 0..4 {
                if d_arr[i] >= 0.0 {
                    let cand = if t0_arr[i] > t_min {
                        t0_arr[i]
                    } else if t1_arr[i] > t_min {
                        t1_arr[i]
                    } else {
                        continue;
                    };
                    if cand < best_t {
                        best_t = cand;
                        best_idx = i as i32;
                    }
                }
            }
            (best_t, best_idx)
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut best_t = t_max;
            let mut best_idx = -1i32;
            for i in 0..4 {
                let oc = ray.origin - self.spheres[i].center;
                let b = oc.dot(ray.dir);
                let c = oc.length_squared() - self.sph_r2[i];
                let disc = b * b - c;
                if disc >= 0.0 {
                    let sq = f32_sqrt(disc);
                    let t0 = -b - sq;
                    let t1 = -b + sq;
                    let cand = if t0 > t_min {
                        t0
                    } else if t1 > t_min {
                        t1
                    } else {
                        continue;
                    };
                    if cand < best_t {
                        best_t = cand;
                        best_idx = i as i32;
                    }
                }
            }
            (best_t, best_idx)
        }
    }

    pub fn intersect(&self, ray: &Ray, t_min: f32, t_max: f32) -> Option<HitRecord> {
        let mut closest_t = t_max;
        let mut hit_normal = Vec3::Y;
        let mut hit_mat: u8 = 0;
        let mut found = false;

        // 1. SIMD 4-sphere intersection
        let (st, sidx) = self.intersect_spheres_simd(ray, t_min, closest_t);
        if sidx >= 0 {
            closest_t = st;
            let sph = self.spheres[sidx as usize];
            let p = ray.at(st);
            hit_normal = (p - sph.center) * (1.0 / sph.radius);
            hit_mat = sph.mat_id;
            found = true;
        }

        // 2. Axis-aligned boxes using glam Vec3A
        let orig_a = Vec3A::from(ray.origin);
        let inv_dir = Vec3A::new(
            if ray.dir.x.abs() > 1e-8 { 1.0 / ray.dir.x } else { 1e8 },
            if ray.dir.y.abs() > 1e-8 { 1.0 / ray.dir.y } else { 1e8 },
            if ray.dir.z.abs() > 1e-8 { 1.0 / ray.dir.z } else { 1e8 },
        );

        for b in &self.boxes {
            let t0 = (Vec3A::from(b.min) - orig_a) * inv_dir;
            let t1 = (Vec3A::from(b.max) - orig_a) * inv_dir;
            let tmin_v = t0.min(t1);
            let tmax_v = t0.max(t1);
            let tenter = tmin_v.max_element();
            let texit = tmax_v.min_element();
            if texit >= tenter.max(t_min) && tenter < closest_t {
                let t_hit = if tenter > t_min { tenter } else { texit };
                if t_hit > t_min && t_hit < closest_t {
                    closest_t = t_hit;
                    let p = ray.at(t_hit);
                    let eps = 1e-3;
                    hit_normal = if (p.x - b.min.x).abs() < eps {
                        -Vec3::X
                    } else if (p.x - b.max.x).abs() < eps {
                        Vec3::X
                    } else if (p.y - b.min.y).abs() < eps {
                        -Vec3::Y
                    } else if (p.y - b.max.y).abs() < eps {
                        Vec3::Y
                    } else if (p.z - b.min.z).abs() < eps {
                        -Vec3::Z
                    } else {
                        Vec3::Z
                    };
                    hit_mat = b.mat_id;
                    found = true;
                }
            }
        }

        // 3. Cornell room walls (x in [-2, 2], y in [0, 4], z in [-2, 2])
        // Floor y = 0
        if ray.dir.y.abs() > 1e-7 {
            let t = -ray.origin.y / ray.dir.y;
            if t > t_min && t < closest_t {
                let p = ray.at(t);
                if p.x >= -2.01 && p.x <= 2.01 && p.z >= -2.01 && p.z <= 2.01 {
                    closest_t = t;
                    hit_normal = Vec3::Y;
                    hit_mat = MAT_WHITE_WALL;
                    found = true;
                }
            }
            // Ceiling y = 4.0 (with inset area light)
            let tc = (4.0 - ray.origin.y) / ray.dir.y;
            if tc > t_min && tc < closest_t {
                let p = ray.at(tc);
                if p.x >= -2.01 && p.x <= 2.01 && p.z >= -2.01 && p.z <= 2.01 {
                    closest_t = tc;
                    hit_normal = -Vec3::Y;
                    if p.x.abs() <= 0.75 && p.z.abs() <= 0.75 {
                        hit_mat = MAT_LIGHT;
                    } else {
                        hit_mat = MAT_WHITE_WALL;
                    }
                    found = true;
                }
            }
        }

        // Left wall x = -2.0 (Red) & Right wall x = 2.0 (Green)
        if ray.dir.x.abs() > 1e-7 {
            let tl = (-2.0 - ray.origin.x) / ray.dir.x;
            if tl > t_min && tl < closest_t {
                let p = ray.at(tl);
                if p.y >= -0.01 && p.y <= 4.01 && p.z >= -2.01 && p.z <= 2.01 {
                    closest_t = tl;
                    hit_normal = Vec3::X;
                    hit_mat = MAT_RED_WALL;
                    found = true;
                }
            }
            let tr = (2.0 - ray.origin.x) / ray.dir.x;
            if tr > t_min && tr < closest_t {
                let p = ray.at(tr);
                if p.y >= -0.01 && p.y <= 4.01 && p.z >= -2.01 && p.z <= 2.01 {
                    closest_t = tr;
                    hit_normal = -Vec3::X;
                    hit_mat = MAT_GREEN_WALL;
                    found = true;
                }
            }
        }

        // Back wall z = -2.0 & Front wall z = 2.0
        if ray.dir.z.abs() > 1e-7 {
            let tb = (-2.0 - ray.origin.z) / ray.dir.z;
            if tb > t_min && tb < closest_t {
                let p = ray.at(tb);
                if p.x >= -2.01 && p.x <= 2.01 && p.y >= -0.01 && p.y <= 4.01 {
                    closest_t = tb;
                    hit_normal = Vec3::Z;
                    hit_mat = MAT_BLUE_TINT;
                    found = true;
                }
            }
            let tf = (2.0 - ray.origin.z) / ray.dir.z;
            if tf > t_min && tf < closest_t {
                let p = ray.at(tf);
                if p.x >= -2.01 && p.x <= 2.01 && p.y >= -0.01 && p.y <= 4.01 {
                    closest_t = tf;
                    hit_normal = -Vec3::Z;
                    hit_mat = MAT_WHITE_WALL;
                    found = true;
                }
            }
        }

        if !found {
            return None;
        }

        let pos = ray.at(closest_t);
        let front_face = ray.dir.dot(hit_normal) < 0.0;
        let normal = if front_face { hit_normal } else { -hit_normal };
        Some(HitRecord {
            pos,
            normal,
            front_face,
            mat_id: hit_mat,
        })
    }

    /// Fast shadow occlusion test between `origin` and a target distance `max_dist`.
    pub fn occluded(&self, origin: Vec3, dir: Vec3, max_dist: f32) -> bool {
        let ray = Ray::new(origin, dir);
        let (st, sidx) = self.intersect_spheres_simd(&ray, 1e-3, max_dist);
        if sidx >= 0 && st < max_dist {
            // Glass spheres still cast partial shadow, opaque spheres cast full shadow;
            // caustics add back the focused transmitted energy!
            return true;
        }
        let orig_a = Vec3A::from(origin);
        let inv_dir = Vec3A::new(
            if dir.x.abs() > 1e-8 { 1.0 / dir.x } else { 1e8 },
            if dir.y.abs() > 1e-8 { 1.0 / dir.y } else { 1e8 },
            if dir.z.abs() > 1e-8 { 1.0 / dir.z } else { 1e8 },
        );
        for b in &self.boxes {
            let t0 = (Vec3A::from(b.min) - orig_a) * inv_dir;
            let t1 = (Vec3A::from(b.max) - orig_a) * inv_dir;
            let tenter = t0.min(t1).max_element();
            let texit = t0.max(t1).min_element();
            if texit >= tenter.max(1e-3) && tenter < max_dist {
                return true;
            }
        }
        false
    }
}

/// Schlick Fresnel approximation for dielectric reflectance.
#[inline]
pub fn schlick_fresnel(cos_theta: f32, eta_i: f32, eta_t: f32) -> f32 {
    let r0 = (eta_i - eta_t) / (eta_i + eta_t);
    let r0_sq = r0 * r0;
    let m = (1.0 - cos_theta).clamp(0.0, 1.0);
    let m2 = m * m;
    r0_sq + (1.0 - r0_sq) * m2 * m2 * m
}

/// Snell's law refraction; returns None on Total Internal Reflection.
#[inline]
pub fn refract(incident: Vec3, normal: Vec3, eta: f32) -> Option<Vec3> {
    let cos_i = (-incident.dot(normal)).clamp(-1.0, 1.0);
    let sin2_t = eta * eta * (1.0 - cos_i * cos_i).max(0.0);
    if sin2_t >= 1.0 {
        return None;
    }
    let cos_t = f32_sqrt((1.0 - sin2_t).max(0.0));
    Some((incident * eta + normal * (eta * cos_i - cos_t)).normalize())
}
