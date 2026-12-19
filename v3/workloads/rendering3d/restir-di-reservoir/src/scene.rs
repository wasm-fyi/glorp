use glam::{Mat4, Vec2, Vec3, Vec4};

#[derive(Clone, Copy, Debug)]
pub struct Material {
    pub albedo: Vec3,
    pub metallic: f32,
    pub roughness: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct Triangle {
    pub v0: Vec3,
    pub e1: Vec3,
    pub e2: Vec3,
    pub n0: Vec3,
    pub n1: Vec3,
    pub n2: Vec3,
    pub geom_normal: Vec3,
    pub centroid: Vec3,
    pub bmin: Vec3,
    pub bmax: Vec3,
    pub mat_id: u32,
}

impl Triangle {
    pub fn new(v0: Vec3, v1: Vec3, v2: Vec3, n0: Vec3, n1: Vec3, n2: Vec3, mat_id: u32) -> Self {
        let e1 = v1 - v0;
        let e2 = v2 - v0;
        let geom_normal = e1.cross(e2).normalize_or_zero();
        let centroid = (v0 + v1 + v2) * (1.0 / 3.0);
        let bmin = v0.min(v1).min(v2);
        let bmax = v0.max(v1).max(v2);
        Self {
            v0,
            e1,
            e2,
            n0: n0.normalize_or_zero(),
            n1: n1.normalize_or_zero(),
            n2: n2.normalize_or_zero(),
            geom_normal,
            centroid,
            bmin,
            bmax,
            mat_id,
        }
    }

    pub fn flat(v0: Vec3, v1: Vec3, v2: Vec3, mat_id: u32) -> Self {
        let gn = (v1 - v0).cross(v2 - v0).normalize_or_zero();
        Self::new(v0, v1, v2, gn, gn, gn, mat_id)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct AreaLight {
    pub origin: Vec3,
    pub edge_u: Vec3,
    pub edge_v: Vec3,
    pub normal: Vec3,
    pub area: f32,
    pub emission: Vec3,
    pub power: f32,
}

impl AreaLight {
    pub fn new(center: Vec3, edge_u: Vec3, edge_v: Vec3, emission: Vec3) -> Self {
        let cross = edge_u.cross(edge_v);
        let area = cross.length().max(1e-5);
        let normal = cross / area;
        let lum = 0.2126 * emission.x + 0.7152 * emission.y + 0.0722 * emission.z;
        let power = (lum * area * core::f32::consts::PI).max(1e-5);
        Self {
            origin: center - 0.5 * (edge_u + edge_v),
            edge_u,
            edge_v,
            normal,
            area,
            emission,
            power,
        }
    }

    #[inline]
    pub fn sample_point(&self, uv: Vec2) -> (Vec3, Vec3, f32) {
        let pos = self.origin + self.edge_u * uv.x + self.edge_v * uv.y;
        (pos, self.normal, 1.0 / self.area)
    }
}

/// Vose's Alias Table for O(1) importance sampling of lights proportional to radiant power.
#[derive(Clone, Debug)]
pub struct AliasTable {
    pub prob: Vec<f32>,
    pub alias: Vec<u32>,
    pub pdf: Vec<f32>,
}

impl AliasTable {
    pub fn build(lights: &[AreaLight]) -> Self {
        let n = lights.len();
        let total_power: f32 = lights.iter().map(|l| l.power).sum::<f32>().max(1e-6);
        let mut prob = vec![0.0f32; n];
        let mut alias = vec![0u32; n];
        let mut pdf = vec![0.0f32; n];
        let mut scaled = vec![0.0f32; n];
        let mut small = Vec::with_capacity(n);
        let mut large = Vec::with_capacity(n);

        for (i, l) in lights.iter().enumerate() {
            let p = l.power / total_power;
            pdf[i] = p;
            let s = p * (n as f32);
            scaled[i] = s;
            if s < 1.0 {
                small.push(i);
            } else {
                large.push(i);
            }
        }

        while let (Some(s), Some(l)) = (small.pop(), large.pop()) {
            prob[s] = scaled[s];
            alias[s] = l as u32;
            scaled[l] = (scaled[l] + scaled[s]) - 1.0;
            if scaled[l] < 1.0 {
                small.push(l);
            } else {
                large.push(l);
            }
        }
        for l in large {
            prob[l] = 1.0;
            alias[l] = l as u32;
        }
        for s in small {
            prob[s] = 1.0;
            alias[s] = s as u32;
        }

        Self {
            prob,
            alias,
            pdf,
        }
    }

    #[inline]
    pub fn sample(&self, u1: f32, u2: f32) -> (usize, f32) {
        let n = self.prob.len();
        let col = ((u1 * (n as f32)) as usize).min(n - 1);
        let idx = if u2 < self.prob[col] {
            col
        } else {
            self.alias[col] as usize
        };
        (idx, self.pdf[idx])
    }
}

pub struct Scene {
    pub materials: Vec<Material>,
    pub triangles: Vec<Triangle>,
    pub lights: Vec<AreaLight>,
    pub alias_table: AliasTable,
}

fn push_quad(tris: &mut Vec<Triangle>, a: Vec3, b: Vec3, c: Vec3, d: Vec3, mat: u32) {
    tris.push(Triangle::flat(a, b, c, mat));
    tris.push(Triangle::flat(a, c, d, mat));
}

fn push_box(tris: &mut Vec<Triangle>, xform: Mat4, half: Vec3, mat: u32) {
    let corners = [
        Vec3::new(-half.x, -half.y, -half.z),
        Vec3::new(half.x, -half.y, -half.z),
        Vec3::new(half.x, half.y, -half.z),
        Vec3::new(-half.x, half.y, -half.z),
        Vec3::new(-half.x, -half.y, half.z),
        Vec3::new(half.x, -half.y, half.z),
        Vec3::new(half.x, half.y, half.z),
        Vec3::new(-half.x, half.y, half.z),
    ];
    let p = |idx: usize| -> Vec3 {
        let v = xform * Vec4::from((corners[idx], 1.0));
        v.truncate()
    };
    // +Z, -Z, +X, -X, +Y, -Y (outward winding)
    push_quad(tris, p(4), p(5), p(6), p(7), mat);
    push_quad(tris, p(1), p(0), p(3), p(2), mat);
    push_quad(tris, p(5), p(1), p(2), p(6), mat);
    push_quad(tris, p(0), p(4), p(7), p(3), mat);
    push_quad(tris, p(7), p(6), p(2), p(3), mat);
    push_quad(tris, p(0), p(1), p(5), p(4), mat);
}

fn push_geodesic_sphere(
    tris: &mut Vec<Triangle>,
    center: Vec3,
    radius: f32,
    rings: usize,
    sectors: usize,
    mat: u32,
) {
    let pi = core::f32::consts::PI;
    let tau = core::f32::consts::TAU;
    for r in 0..rings {
        let theta0 = pi * (r as f32) / (rings as f32);
        let theta1 = pi * ((r + 1) as f32) / (rings as f32);
        let (s0, c0) = (libm::sinf(theta0), libm::cosf(theta0));
        let (s1, c1) = (libm::sinf(theta1), libm::cosf(theta1));

        for s in 0..sectors {
            let phi0 = tau * (s as f32) / (sectors as f32);
            let phi1 = tau * ((s + 1) as f32) / (sectors as f32);
            let (sp0, cp0) = (libm::sinf(phi0), libm::cosf(phi0));
            let (sp1, cp1) = (libm::sinf(phi1), libm::cosf(phi1));

            let n00 = Vec3::new(s0 * cp0, c0, s0 * sp0);
            let n01 = Vec3::new(s0 * cp1, c0, s0 * sp1);
            let n10 = Vec3::new(s1 * cp0, c1, s1 * sp0);
            let n11 = Vec3::new(s1 * cp1, c1, s1 * sp1);

            let v00 = center + n00 * radius;
            let v01 = center + n01 * radius;
            let v10 = center + n10 * radius;
            let v11 = center + n11 * radius;

            if r > 0 {
                tris.push(Triangle::new(v00, v01, v10, n00, n01, n10, mat));
            }
            if r + 1 < rings {
                tris.push(Triangle::new(v01, v11, v10, n01, n11, n10, mat));
            }
        }
    }
}

impl Scene {
    pub fn build(frame: usize) -> Self {
        let t = frame as f32 * 0.22;

        let materials = vec![
            // 0: Warm gallery plaster floor/back wall
            Material {
                albedo: Vec3::new(0.76, 0.73, 0.68),
                metallic: 0.0,
                roughness: 0.68,
            },
            // 1: Crimson left wall
            Material {
                albedo: Vec3::new(0.72, 0.14, 0.12),
                metallic: 0.0,
                roughness: 0.55,
            },
            // 2: Emerald right wall
            Material {
                albedo: Vec3::new(0.14, 0.58, 0.24),
                metallic: 0.0,
                roughness: 0.55,
            },
            // 3: Brushed gold hero sculpture
            Material {
                albedo: Vec3::new(0.95, 0.76, 0.34),
                metallic: 0.92,
                roughness: 0.22,
            },
            // 4: Dark glossy basalt pedestal & columns
            Material {
                albedo: Vec3::new(0.18, 0.20, 0.24),
                metallic: 0.25,
                roughness: 0.26,
            },
            // 5: Ceramic cobalt ornament
            Material {
                albedo: Vec3::new(0.18, 0.42, 0.85),
                metallic: 0.12,
                roughness: 0.30,
            },
            // 6: Brushed silver torus/blocks
            Material {
                albedo: Vec3::new(0.86, 0.88, 0.91),
                metallic: 0.88,
                roughness: 0.18,
            },
        ];

        let mut triangles = Vec::with_capacity(512);

        // Architectural gallery room: x in [-4, 4], y in [0, 5], z in [-5, 5]
        // Floor (y=0, +Y normal)
        push_quad(
            &mut triangles,
            Vec3::new(-4.0, 0.0, 5.0),
            Vec3::new(4.0, 0.0, 5.0),
            Vec3::new(4.0, 0.0, -5.0),
            Vec3::new(-4.0, 0.0, -5.0),
            0,
        );
        // Ceiling (y=5, -Y normal)
        push_quad(
            &mut triangles,
            Vec3::new(-4.0, 5.0, -5.0),
            Vec3::new(4.0, 5.0, -5.0),
            Vec3::new(4.0, 5.0, 5.0),
            Vec3::new(-4.0, 5.0, 5.0),
            0,
        );
        // Back wall (z=-5, +Z normal)
        push_quad(
            &mut triangles,
            Vec3::new(-4.0, 0.0, -5.0),
            Vec3::new(4.0, 0.0, -5.0),
            Vec3::new(4.0, 5.0, -5.0),
            Vec3::new(-4.0, 5.0, -5.0),
            0,
        );
        // Left wall (x=-4, +X normal)
        push_quad(
            &mut triangles,
            Vec3::new(-4.0, 0.0, 5.0),
            Vec3::new(-4.0, 0.0, -5.0),
            Vec3::new(-4.0, 5.0, -5.0),
            Vec3::new(-4.0, 5.0, 5.0),
            1,
        );
        // Right wall (x=4, -X normal)
        push_quad(
            &mut triangles,
            Vec3::new(4.0, 0.0, -5.0),
            Vec3::new(4.0, 0.0, 5.0),
            Vec3::new(4.0, 5.0, 5.0),
            Vec3::new(4.0, 5.0, -5.0),
            2,
        );

        // Central dark basalt pedestal
        push_box(
            &mut triangles,
            Mat4::from_translation(Vec3::new(0.0, 0.45, -1.2)) * Mat4::from_rotation_y(0.32),
            Vec3::new(0.95, 0.45, 0.95),
            4,
        );

        // Hero gold geodesic sphere on pedestal (subtle vertical bob + spin)
        push_geodesic_sphere(
            &mut triangles,
            Vec3::new(0.0, 1.55 + 0.06 * libm::sinf(t), -1.2),
            0.64,
            8,
            12,
            3,
        );

        // Secondary cobalt sphere on left plinth
        push_box(
            &mut triangles,
            Mat4::from_translation(Vec3::new(-2.05, 0.60, -2.35)) * Mat4::from_rotation_y(-0.42),
            Vec3::new(0.55, 0.60, 0.55),
            4,
        );
        push_geodesic_sphere(
            &mut triangles,
            Vec3::new(-2.05, 1.65, -2.35),
            0.46,
            6,
            10,
            5,
        );

        // Tall rotated glossy silver monolith on right
        push_box(
            &mut triangles,
            Mat4::from_translation(Vec3::new(2.0, 1.35, -2.1))
                * Mat4::from_rotation_y(-0.55 + 0.08 * t),
            Vec3::new(0.55, 1.35, 0.55),
            6,
        );

        // Foreground occluder baffle pillars creating rich shadow penumbras for ReSTIR visibility reuse
        for k in 0..4 {
            let side = if k % 2 == 0 { -1.0 } else { 1.0 };
            let z = -3.6 + (k / 2) as f32 * 2.8;
            push_box(
                &mut triangles,
                Mat4::from_translation(Vec3::new(side * 3.15, 2.2, z))
                    * Mat4::from_rotation_y(side * 0.18),
                Vec3::new(0.28, 2.2, 0.28),
                4,
            );
        }

        // 64 dynamic area lights (many-light ReSTIR benchmark workload!):
        // 32 overhead ceiling light panels (8x4 grid) + 16 wall sconce strips + 16 orbiting lanterns
        let mut lights = Vec::with_capacity(64);
        for gx in 0..8 {
            for gz in 0..4 {
                let x = -3.15 + (gx as f32) * 0.90;
                let z = -3.8 + (gz as f32) * 2.1;
                let phase = (gx * 7 + gz * 13) as f32 * 0.35 + t;
                let pulse = 0.72 + 0.28 * libm::sinf(phase);
                let warm = ((gx + gz) % 3) as f32 * 0.5;
                let color = Vec3::new(1.0 + 0.25 * warm, 0.92, 0.78 + 0.35 * (1.0 - warm));
                let intensity = if (gx == 3 || gx == 4) && (gz == 1 || gz == 2) {
                    18.0
                } else {
                    4.5
                };
                lights.push(AreaLight::new(
                    Vec3::new(x, 4.92, z),
                    Vec3::new(0.32, 0.0, 0.0),
                    Vec3::new(0.0, 0.0, -0.32), // cross -> -Y downward normal
                    color * (intensity * pulse),
                ));
            }
        }

        // 16 wall accent strips along left/right walls
        for i in 0..16 {
            let is_left = i < 8;
            let idx = (i % 8) as f32;
            let z = -4.2 + idx * 1.1;
            let y = 1.4 + ((i % 3) as f32) * 0.95;
            let phase = idx * 0.65 + t * 1.3;
            let glow = 0.65 + 0.35 * libm::cosf(phase);
            if is_left {
                lights.push(AreaLight::new(
                    Vec3::new(-3.92, y, z),
                    Vec3::new(0.0, 0.0, -0.26),
                    Vec3::new(0.0, 0.30, 0.0), // cross -> +X normal
                    Vec3::new(1.25, 0.45, 0.22) * (6.5 * glow),
                ));
            } else {
                lights.push(AreaLight::new(
                    Vec3::new(3.92, y, z),
                    Vec3::new(0.0, 0.0, 0.26),
                    Vec3::new(0.0, 0.30, 0.0), // cross -> -X normal
                    Vec3::new(0.24, 0.85, 1.20) * (6.5 * glow),
                ));
            }
        }

        // 16 orbiting floating emissive lanterns around the central sculpture
        for i in 0..16 {
            let ang = (i as f32) * (core::f32::consts::TAU / 16.0) + t * 0.55;
            let rad = 1.65 + 0.45 * libm::sinf((i as f32) * 1.1);
            let pos = Vec3::new(
                rad * libm::cosf(ang),
                2.55 + 0.55 * libm::sinf(ang * 2.0),
                -1.2 + rad * libm::sinf(ang),
            );
            let tint = match i % 4 {
                0 => Vec3::new(1.3, 0.95, 0.55),
                1 => Vec3::new(0.55, 0.95, 1.35),
                2 => Vec3::new(1.25, 0.55, 0.85),
                _ => Vec3::new(0.85, 1.25, 0.70),
            };
            lights.push(AreaLight::new(
                pos,
                Vec3::new(0.16, 0.0, 0.0),
                Vec3::new(0.0, 0.0, -0.16),
                tint * 9.0,
            ));
        }

        let alias_table = AliasTable::build(&lights);
        Self {
            materials,
            triangles,
            lights,
            alias_table,
        }
    }
}
