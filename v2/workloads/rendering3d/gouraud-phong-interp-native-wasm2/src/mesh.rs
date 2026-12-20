use core::f32::consts::TAU;
use glam::Vec3;

pub const MAX_VERTS: usize = 768;
pub const MAX_TRIS: usize = 1280;

#[derive(Clone, Copy)]
pub struct Vertex {
    pub pos: Vec3,
    pub normal: Vec3,
    pub albedo: Vec3,
    pub shininess: f32,
}

impl Vertex {
    pub const fn zero() -> Self {
        Self {
            pos: Vec3::ZERO,
            normal: Vec3::Z,
            albedo: Vec3::ONE,
            shininess: 32.0,
        }
    }
}

#[derive(Clone, Copy)]
pub struct Tri {
    pub i0: u16,
    pub i1: u16,
    pub i2: u16,
}

impl Tri {
    pub const fn zero() -> Self {
        Self { i0: 0, i1: 0, i2: 0 }
    }
}

pub struct SceneMesh {
    pub verts: [Vertex; MAX_VERTS],
    pub num_verts: usize,
    pub tris: [Tri; MAX_TRIS],
    pub num_tris: usize,
}

impl SceneMesh {
    pub const fn new() -> Self {
        Self {
            verts: [Vertex::zero(); MAX_VERTS],
            num_verts: 0,
            tris: [Tri::zero(); MAX_TRIS],
            num_tris: 0,
        }
    }

    pub fn clear(&mut self) {
        self.num_verts = 0;
        self.num_tris = 0;
    }

    fn add_sphere(
        &mut self,
        center: Vec3,
        radius: f32,
        albedo: Vec3,
        shininess: f32,
        rings: usize,
        sectors: usize,
    ) {
        let base = self.num_verts;
        let mut r = 0usize;
        while r <= rings {
            let theta = core::f32::consts::PI * (r as f32) / (rings as f32);
            let st = libm::sinf(theta);
            let ct = libm::cosf(theta);
            let mut s = 0usize;
            while s < sectors {
                if self.num_verts >= MAX_VERTS {
                    return;
                }
                let phi = TAU * (s as f32) / (sectors as f32);
                let sp = libm::sinf(phi);
                let cp = libm::cosf(phi);
                let n = Vec3::new(st * cp, ct, st * sp).normalize();
                self.verts[self.num_verts] = Vertex {
                    pos: center + n * radius,
                    normal: n,
                    albedo,
                    shininess,
                };
                self.num_verts += 1;
                s += 1;
            }
            r += 1;
        }

        let mut rr = 0usize;
        while rr < rings {
            let mut ss = 0usize;
            while ss < sectors {
                if self.num_tris + 2 > MAX_TRIS {
                    return;
                }
                let ns = (ss + 1) % sectors;
                let a = (base + rr * sectors + ss) as u16;
                let b = (base + (rr + 1) * sectors + ss) as u16;
                let c = (base + (rr + 1) * sectors + ns) as u16;
                let d = (base + rr * sectors + ns) as u16;
                if rr > 0 {
                    self.tris[self.num_tris] = Tri { i0: a, i1: d, i2: c };
                    self.num_tris += 1;
                }
                if rr + 1 < rings {
                    self.tris[self.num_tris] = Tri { i0: a, i1: c, i2: b };
                    self.num_tris += 1;
                }
                ss += 1;
            }
            rr += 1;
        }
    }

    fn add_torus(
        &mut self,
        center: Vec3,
        major_r: f32,
        minor_r: f32,
        albedo: Vec3,
        shininess: f32,
        seg_u: usize,
        seg_v: usize,
    ) {
        let base = self.num_verts;
        let mut iu = 0usize;
        while iu < seg_u {
            let u = TAU * (iu as f32) / (seg_u as f32);
            let cu = libm::cosf(u);
            let su = libm::sinf(u);
            let mut iv = 0usize;
            while iv < seg_v {
                if self.num_verts >= MAX_VERTS {
                    return;
                }
                let v = TAU * (iv as f32) / (seg_v as f32);
                let cv = libm::cosf(v);
                let sv = libm::sinf(v);
                let r = major_r + minor_r * cv;
                let pos = center + Vec3::new(r * cu, minor_r * sv, r * su);
                let n = Vec3::new(cu * cv, sv, su * cv).normalize();
                self.verts[self.num_verts] = Vertex {
                    pos,
                    normal: n,
                    albedo,
                    shininess,
                };
                self.num_verts += 1;
                iv += 1;
            }
            iu += 1;
        }

        let mut u0 = 0usize;
        while u0 < seg_u {
            let u1 = (u0 + 1) % seg_u;
            let mut v0 = 0usize;
            while v0 < seg_v {
                if self.num_tris + 2 > MAX_TRIS {
                    return;
                }
                let v1 = (v0 + 1) % seg_v;
                let a = (base + u0 * seg_v + v0) as u16;
                let b = (base + u1 * seg_v + v0) as u16;
                let c = (base + u1 * seg_v + v1) as u16;
                let d = (base + u0 * seg_v + v1) as u16;
                self.tris[self.num_tris] = Tri { i0: a, i1: b, i2: c };
                self.num_tris += 1;
                self.tris[self.num_tris] = Tri { i0: a, i1: c, i2: d };
                self.num_tris += 1;
                v0 += 1;
            }
            u0 += 1;
        }
    }

    pub fn build_comparison_scene(&mut self) {
        self.clear();
        // 1. Coarse glossy hero sphere (6x8 = low tessellation so interior Blinn-Phong highlights
        //    diverge sharply from Gouraud vertex-only interpolation!)
        self.add_sphere(
            Vec3::new(-0.95, 0.25, 0.15),
            1.05,
            Vec3::new(0.86, 0.24, 0.20),
            64.0,
            7,
            10,
        );
        // 2. Medium-tessellation metallic blue sphere
        self.add_sphere(
            Vec3::new(1.15, 0.10, -0.25),
            0.85,
            Vec3::new(0.18, 0.56, 0.92),
            48.0,
            10,
            14,
        );
        // 3. Glossy gold torus encircling the foreground
        self.add_torus(
            Vec3::new(0.10, -0.55, 0.65),
            0.95,
            0.28,
            Vec3::new(0.94, 0.74, 0.26),
            72.0,
            18,
            10,
        );
    }
}
