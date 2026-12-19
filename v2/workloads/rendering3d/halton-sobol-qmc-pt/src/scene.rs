//! Cornell-gallery scene with area luminaire, rotated blocks, and metallic/dielectric spheres.

use alloc::vec::Vec;
use glam::Vec3;

#[derive(Clone, Copy)]
pub enum MaterialKind {
    Lambertian,
    Metal { roughness: f32 },
    Dielectric { ior: f32 },
    Emissive,
}

#[derive(Clone, Copy)]
pub struct Material {
    pub albedo: Vec3,
    pub emission: Vec3,
    pub kind: MaterialKind,
}

#[derive(Clone, Copy)]
pub struct Triangle {
    pub v0: Vec3,
    pub e1: Vec3,
    pub e2: Vec3,
    pub normal: Vec3,
    pub mat_id: u32,
}

#[derive(Clone, Copy)]
pub struct Sphere {
    pub center: Vec3,
    pub radius: f32,
    pub mat_id: u32,
}

pub struct AreaLight {
    pub corner: Vec3,
    pub u_edge: Vec3,
    pub v_edge: Vec3,
    pub normal: Vec3,
    pub emission: Vec3,
    pub area: f32,
}

pub struct Scene {
    pub tris: Vec<Triangle>,
    pub spheres: Vec<Sphere>,
    pub mats: Vec<Material>,
    pub light: AreaLight,
}

fn push_quad(tris: &mut Vec<Triangle>, a: Vec3, b: Vec3, c: Vec3, d: Vec3, mat_id: u32) {
    let n1 = (b - a).cross(c - a).normalize_or_zero();
    tris.push(Triangle { v0: a, e1: b - a, e2: c - a, normal: n1, mat_id });
    let n2 = (c - a).cross(d - a).normalize_or_zero();
    tris.push(Triangle { v0: a, e1: c - a, e2: d - a, normal: n2, mat_id });
}

fn add_box(tris: &mut Vec<Triangle>, center: Vec3, half: Vec3, yaw: f32, mat_id: u32) {
    let cs = libm::cosf(yaw);
    let sn = libm::sinf(yaw);
    let rot = |lx: f32, ly: f32, lz: f32| -> Vec3 {
        Vec3::new(
            center.x + lx * cs - lz * sn,
            center.y + ly,
            center.z + lx * sn + lz * cs,
        )
    };
    let v = [
        rot(-half.x, -half.y, -half.z),
        rot( half.x, -half.y, -half.z),
        rot( half.x,  half.y, -half.z),
        rot(-half.x,  half.y, -half.z),
        rot(-half.x, -half.y,  half.z),
        rot( half.x, -half.y,  half.z),
        rot( half.x,  half.y,  half.z),
        rot(-half.x,  half.y,  half.z),
    ];
    push_quad(tris, v[0], v[3], v[2], v[1], mat_id); // -Z
    push_quad(tris, v[4], v[5], v[6], v[7], mat_id); // +Z
    push_quad(tris, v[0], v[1], v[5], v[4], mat_id); // -Y
    push_quad(tris, v[3], v[7], v[6], v[2], mat_id); // +Y
    push_quad(tris, v[0], v[4], v[7], v[3], mat_id); // -X
    push_quad(tris, v[1], v[2], v[6], v[5], mat_id); // +X
}

impl Scene {
    pub fn cornell_qmc_scene() -> Self {
        let mut tris = Vec::with_capacity(64);

        // Materials:
        // 0: white wall, 1: red wall, 2: green wall, 3: ceiling light,
        // 4: brushed gold GGX, 5: smooth silver metal, 6: crown glass, 7: slate floor
        let mats = alloc::vec![
            Material { albedo: Vec3::new(0.74, 0.73, 0.70), emission: Vec3::ZERO, kind: MaterialKind::Lambertian },
            Material { albedo: Vec3::new(0.66, 0.14, 0.12), emission: Vec3::ZERO, kind: MaterialKind::Lambertian },
            Material { albedo: Vec3::new(0.14, 0.56, 0.18), emission: Vec3::ZERO, kind: MaterialKind::Lambertian },
            Material { albedo: Vec3::ZERO, emission: Vec3::new(16.0, 14.5, 11.5), kind: MaterialKind::Emissive },
            Material { albedo: Vec3::new(0.92, 0.72, 0.30), emission: Vec3::ZERO, kind: MaterialKind::Metal { roughness: 0.16 } },
            Material { albedo: Vec3::new(0.88, 0.90, 0.94), emission: Vec3::ZERO, kind: MaterialKind::Metal { roughness: 0.06 } },
            Material { albedo: Vec3::new(0.94, 0.98, 1.00), emission: Vec3::ZERO, kind: MaterialKind::Dielectric { ior: 1.52 } },
            Material { albedo: Vec3::new(0.58, 0.59, 0.62), emission: Vec3::ZERO, kind: MaterialKind::Lambertian },
        ];

        // Cornell box [-2, 2] x [0, 3.6] x [-2, 2]
        // Floor y = 0
        push_quad(&mut tris, Vec3::new(-2.0, 0.0, -2.0), Vec3::new(-2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 0.0, -2.0), 7);
        // Ceiling y = 3.6
        push_quad(&mut tris, Vec3::new(-2.0, 3.6, -2.0), Vec3::new(2.0, 3.6, -2.0), Vec3::new(2.0, 3.6, 2.0), Vec3::new(-2.0, 3.6, 2.0), 0);
        // Back wall z = -2
        push_quad(&mut tris, Vec3::new(-2.0, 0.0, -2.0), Vec3::new(2.0, 0.0, -2.0), Vec3::new(2.0, 3.6, -2.0), Vec3::new(-2.0, 3.6, -2.0), 0);
        // Left red wall x = -2
        push_quad(&mut tris, Vec3::new(-2.0, 0.0, 2.0), Vec3::new(-2.0, 0.0, -2.0), Vec3::new(-2.0, 3.6, -2.0), Vec3::new(-2.0, 3.6, 2.0), 1);
        // Right green wall x = 2
        push_quad(&mut tris, Vec3::new(2.0, 0.0, -2.0), Vec3::new(2.0, 0.0, 2.0), Vec3::new(2.0, 3.6, 2.0), Vec3::new(2.0, 3.6, -2.0), 2);

        // Ceiling area light quad (y = 3.59)
        let l_a = Vec3::new(-0.75, 3.59, -0.75);
        let l_b = Vec3::new( 0.75, 3.59, -0.75);
        let l_c = Vec3::new( 0.75, 3.59,  0.75);
        let l_d = Vec3::new(-0.75, 3.59,  0.75);
        push_quad(&mut tris, l_a, l_b, l_c, l_d, 3);

        // Rotated tall matte box & brushed gold pedestal
        add_box(&mut tris, Vec3::new(-0.75, 1.05, -0.65), Vec3::new(0.55, 1.05, 0.55), 0.36, 0);
        add_box(&mut tris, Vec3::new( 0.78, 0.45,  0.42), Vec3::new(0.52, 0.45, 0.52), -0.28, 4);

        // Spheres: mirror chrome sphere on tall box + crown-glass dielectric sphere on floor/pedestal
        let spheres = alloc::vec![
            Sphere { center: Vec3::new(-0.75, 2.52, -0.65), radius: 0.42, mat_id: 5 },
            Sphere { center: Vec3::new( 0.78, 1.38,  0.42), radius: 0.48, mat_id: 6 },
            Sphere { center: Vec3::new(-0.15, 0.42,  0.85), radius: 0.42, mat_id: 4 },
        ];

        let light = AreaLight {
            corner: l_a,
            u_edge: l_b - l_a,
            v_edge: l_d - l_a,
            normal: Vec3::new(0.0, -1.0, 0.0),
            emission: mats[3].emission,
            area: 1.5 * 1.5,
        };

        Self { tris, spheres, mats, light }
    }
}
