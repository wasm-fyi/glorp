use glam::DVec3;
use smallvec::SmallVec;
use std::collections::HashMap;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum VertexRole {
    Free,
    Clamped,
    Handle(u8),
}

pub struct TriMesh {
    pub name: &'static str,
    pub positions: Vec<DVec3>,
    pub triangles: Vec<[usize; 3]>,
    pub roles: Vec<VertexRole>,
    pub neighbors: Vec<SmallVec<[usize; 8]>>,
}

impl TriMesh {
    pub fn vertex_count(&self) -> usize {
        self.positions.len()
    }

    pub fn surface_area(&self) -> f64 {
        let mut area = 0.0;
        for &[a, b, c] in &self.triangles {
            let e1 = self.positions[b] - self.positions[a];
            let e2 = self.positions[c] - self.positions[a];
            area += 0.5 * e1.cross(e2).length();
        }
        area
    }

    pub fn signed_volume(&self) -> f64 {
        let mut vol6 = 0.0;
        for &[a, b, c] in &self.triangles {
            vol6 += self.positions[a].dot(self.positions[b].cross(self.positions[c]));
        }
        vol6 / 6.0
    }

    pub fn build_neighbors(&mut self) {
        let n = self.positions.len();
        self.neighbors = vec![SmallVec::new(); n];
        for &[a, b, c] in &self.triangles {
            for &(u, v) in &[(a, b), (b, c), (c, a)] {
                if !self.neighbors[u].contains(&v) {
                    self.neighbors[u].push(v);
                }
                if !self.neighbors[v].contains(&u) {
                    self.neighbors[v].push(u);
                }
            }
        }
    }
}

/// Closed-cap cylindrical cantilever beam (16 radial x 24 axial rings + 2 pole caps = 386 verts, 768 tris)
pub fn build_cantilever_beam() -> TriMesh {
    let radial = 16usize;
    let rings = 24usize;
    let length = 6.0;
    let radius = 0.85;

    let mut positions = Vec::with_capacity(radial * rings + 2);
    let mut roles = Vec::with_capacity(radial * rings + 2);

    for r in 0..rings {
        let t = r as f64 / (rings - 1) as f64;
        let z = t * length;
        // Gentle organic waist bulge
        let rad = radius * (1.0 + 0.14 * (t * std::f64::consts::PI).sin());
        let role = if r <= 1 {
            VertexRole::Clamped
        } else if r >= rings - 2 {
            VertexRole::Handle(0)
        } else if r == rings / 2 {
            VertexRole::Handle(1)
        } else {
            VertexRole::Free
        };
        for s in 0..radial {
            let theta = 2.0 * std::f64::consts::PI * (s as f64) / (radial as f64);
            positions.push(DVec3::new(rad * theta.cos(), rad * theta.sin(), z));
            roles.push(role);
        }
    }

    let bottom_cap = positions.len();
    positions.push(DVec3::new(0.0, 0.0, -0.25));
    roles.push(VertexRole::Clamped);

    let top_cap = positions.len();
    positions.push(DVec3::new(0.0, 0.0, length + 0.25));
    roles.push(VertexRole::Handle(0));

    let mut triangles = Vec::with_capacity(radial * (rings - 1) * 2 + radial * 2);
    for r in 0..(rings - 1) {
        for s in 0..radial {
            let s1 = (s + 1) % radial;
            let a = r * radial + s;
            let b = r * radial + s1;
            let c = (r + 1) * radial + s;
            let d = (r + 1) * radial + s1;
            triangles.push([a, b, d]);
            triangles.push([a, d, c]);
        }
    }

    for s in 0..radial {
        let s1 = (s + 1) % radial;
        triangles.push([bottom_cap, s1, s]);
        let top_ring = (rings - 1) * radial;
        triangles.push([top_cap, top_ring + s, top_ring + s1]);
    }

    let mut mesh = TriMesh {
        name: "cantilever-beam",
        positions,
        triangles,
        roles,
        neighbors: Vec::new(),
    };
    mesh.build_neighbors();
    mesh
}

/// Level-3 subdivided icosphere (642 vertices, 1280 triangles) with equatorial clamp & polar cage handles
pub fn build_icosphere_shell() -> TriMesh {
    let phi = (1.0 + 5.0_f64.sqrt()) * 0.5;
    let raw = [
        (-1.0, phi, 0.0),
        (1.0, phi, 0.0),
        (-1.0, -phi, 0.0),
        (1.0, -phi, 0.0),
        (0.0, -1.0, phi),
        (0.0, 1.0, phi),
        (0.0, -1.0, -phi),
        (0.0, 1.0, -phi),
        (phi, 0.0, -1.0),
        (phi, 0.0, 1.0),
        (-phi, 0.0, -1.0),
        (-phi, 0.0, 1.0),
    ];
    let mut positions: Vec<DVec3> = raw
        .iter()
        .map(|&(x, y, z)| DVec3::new(x, y, z).normalize())
        .collect();
    let mut triangles: Vec<[usize; 3]> = vec![
        [0, 11, 5],
        [0, 5, 1],
        [0, 1, 7],
        [0, 7, 10],
        [0, 10, 11],
        [1, 5, 9],
        [5, 11, 4],
        [11, 10, 2],
        [10, 7, 6],
        [7, 1, 8],
        [3, 9, 4],
        [3, 4, 2],
        [3, 2, 6],
        [3, 6, 8],
        [3, 8, 9],
        [4, 9, 5],
        [2, 4, 11],
        [6, 2, 10],
        [8, 6, 7],
        [9, 8, 1],
    ];

    for _ in 0..3 {
        let mut mid_cache: HashMap<(usize, usize), usize> = HashMap::new();
        let mut next_tris = Vec::with_capacity(triangles.len() * 4);
        for &[a, b, c] in &triangles {
            let ab = midpoint_idx(a, b, &mut positions, &mut mid_cache);
            let bc = midpoint_idx(b, c, &mut positions, &mut mid_cache);
            let ca = midpoint_idx(c, a, &mut positions, &mut mid_cache);
            next_tris.push([a, ab, ca]);
            next_tris.push([b, bc, ab]);
            next_tris.push([c, ca, bc]);
            next_tris.push([ab, bc, ca]);
        }
        triangles = next_tris;
    }

    // Add gentle deterministic harmonic surface ripples
    let mut roles = Vec::with_capacity(positions.len());
    for p in &mut positions {
        let r = 1.5 + 0.08 * (3.0 * p.x).sin() * (3.0 * p.y).cos();
        *p *= r;
        let yn = p.y / r;
        if yn < -0.58 {
            roles.push(VertexRole::Clamped);
        } else if yn > 0.72 {
            roles.push(VertexRole::Handle(0));
        } else if p.x / r > 0.86 && yn.abs() < 0.35 {
            roles.push(VertexRole::Handle(1));
        } else {
            roles.push(VertexRole::Free);
        }
    }

    let mut mesh = TriMesh {
        name: "icosphere-shell",
        positions,
        triangles,
        roles,
        neighbors: Vec::new(),
    };
    mesh.build_neighbors();
    mesh
}

fn midpoint_idx(
    a: usize,
    b: usize,
    positions: &mut Vec<DVec3>,
    cache: &mut HashMap<(usize, usize), usize>,
) -> usize {
    let key = if a < b { (a, b) } else { (b, a) };
    if let Some(&idx) = cache.get(&key) {
        return idx;
    }
    let m = (positions[a] + positions[b]).normalize();
    let idx = positions.len();
    positions.push(m);
    cache.insert(key, idx);
    idx
}

/// Genus-1 torus tube (28 major x 16 minor = 448 vertices, 896 triangles)
pub fn build_torus_ring() -> TriMesh {
    let major = 28usize;
    let minor = 16usize;
    let big_r = 2.2;
    let small_r = 0.68;

    let mut positions = Vec::with_capacity(major * minor);
    let mut roles = Vec::with_capacity(major * minor);

    for i in 0..major {
        let u = 2.0 * std::f64::consts::PI * (i as f64) / (major as f64);
        let role = if i <= 1 || i == major - 1 {
            VertexRole::Clamped
        } else if i >= major / 2 - 1 && i <= major / 2 + 1 {
            VertexRole::Handle(0)
        } else if i == major / 4 || i == (3 * major) / 4 {
            VertexRole::Handle(1)
        } else {
            VertexRole::Free
        };
        for j in 0..minor {
            let v = 2.0 * std::f64::consts::PI * (j as f64) / (minor as f64);
            let ring_r = big_r + small_r * v.cos();
            positions.push(DVec3::new(ring_r * u.cos(), ring_r * u.sin(), small_r * v.sin()));
            roles.push(role);
        }
    }

    let mut triangles = Vec::with_capacity(major * minor * 2);
    for i in 0..major {
        let i1 = (i + 1) % major;
        for j in 0..minor {
            let j1 = (j + 1) % minor;
            let a = i * minor + j;
            let b = i1 * minor + j;
            let c = i1 * minor + j1;
            let d = i * minor + j1;
            triangles.push([a, b, c]);
            triangles.push([a, c, d]);
        }
    }

    let mut mesh = TriMesh {
        name: "torus-ring",
        positions,
        triangles,
        roles,
        neighbors: Vec::new(),
    };
    mesh.build_neighbors();
    mesh
}
