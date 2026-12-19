use core::arch::wasm32::*;
use glam::Vec3;
use smallvec::SmallVec;

#[derive(Clone, Copy)]
pub struct Material {
    pub albedo: Vec3,
    pub spec_prob: f32,
    pub is_detector: bool,
    pub bin_base: usize,
}

#[derive(Clone, Copy)]
pub struct Triangle {
    pub v0: Vec3,
    pub v1: Vec3,
    pub v2: Vec3,
    pub normal: Vec3,
    pub mat_id: u16,
}

#[derive(Clone, Copy)]
pub struct Aabb {
    pub min: Vec3,
    pub max: Vec3,
}

impl Aabb {
    pub fn empty() -> Self {
        Self {
            min: Vec3::splat(1e30),
            max: Vec3::splat(-1e30),
        }
    }

    pub fn grow_point(&mut self, p: Vec3) {
        self.min = self.min.min(p);
        self.max = self.max.max(p);
    }

    pub fn grow_aabb(&mut self, o: &Aabb) {
        self.min = self.min.min(o.min);
        self.max = self.max.max(o.max);
    }

    pub fn area(&self) -> f32 {
        let d = (self.max - self.min).max(Vec3::ZERO);
        2.0 * (d.x * d.y + d.y * d.z + d.z * d.x)
    }
}

#[derive(Clone, Copy)]
pub struct BvhNode {
    pub bounds: Aabb,
    pub left_or_first: u32,
    pub count: u32, // 0 => internal node; >0 => leaf primitive count
}

pub struct RayHit {
    pub t: f32,
    pub normal: Vec3,
    pub mat_id: u16,
}

pub struct SceneBvh {
    pub tris: Vec<Triangle>,
    pub mats: Vec<Material>,
    pub tri_indices: Vec<usize>,
    pub nodes: Vec<BvhNode>,
}

/// Wasm 3.0 relaxed-SIMD ray-AABB slab intersection returning entry t (or f32::MAX on miss).
#[inline]
pub fn intersect_aabb_relaxed(b: &Aabb, orig: Vec3, inv_dir: Vec3, t_max: f32) -> f32 {
    let bmin = f32x4(b.min.x, b.min.y, b.min.z, 0.0);
    let bmax = f32x4(b.max.x, b.max.y, b.max.z, 0.0);
    let ro = f32x4(orig.x, orig.y, orig.z, 0.0);
    let id = f32x4(inv_dir.x, inv_dir.y, inv_dir.z, 0.0);

    // t0 = (bmin - ro) * id = f32x4_relaxed_madd(bmin, id, -ro * id)
    let neg_ro_id = f32x4_mul(f32x4_neg(ro), id);
    let t0 = f32x4_relaxed_madd(bmin, id, neg_ro_id);
    let t1 = f32x4_relaxed_madd(bmax, id, neg_ro_id);

    let t_near_v = f32x4_relaxed_min(t0, t1);
    let t_far_v = f32x4_relaxed_max(t0, t1);

    let t_near = f32x4_extract_lane::<0>(t_near_v)
        .max(f32x4_extract_lane::<1>(t_near_v))
        .max(f32x4_extract_lane::<2>(t_near_v))
        .max(0.0);
    let t_far = f32x4_extract_lane::<0>(t_far_v)
        .min(f32x4_extract_lane::<1>(t_far_v))
        .min(f32x4_extract_lane::<2>(t_far_v))
        .min(t_max);

    if t_near <= t_far {
        t_near
    } else {
        f32::MAX
    }
}

fn add_box(tris: &mut Vec<Triangle>, center: Vec3, half: Vec3, mat_id: u16) {
    let p = [
        center + Vec3::new(-half.x, -half.y, -half.z),
        center + Vec3::new(half.x, -half.y, -half.z),
        center + Vec3::new(half.x, half.y, -half.z),
        center + Vec3::new(-half.x, half.y, -half.z),
        center + Vec3::new(-half.x, -half.y, half.z),
        center + Vec3::new(half.x, -half.y, half.z),
        center + Vec3::new(half.x, half.y, half.z),
        center + Vec3::new(-half.x, half.y, half.z),
    ];
    let quads = [
        [0, 1, 2, 3], // -Z
        [5, 4, 7, 6], // +Z
        [4, 0, 3, 7], // -X
        [1, 5, 6, 2], // +X
        [3, 2, 6, 7], // +Y
        [4, 5, 1, 0], // -Y
    ];
    for q in quads {
        push_tri(tris, p[q[0]], p[q[1]], p[q[2]], mat_id);
        push_tri(tris, p[q[0]], p[q[2]], p[q[3]], mat_id);
    }
}

fn push_tri(tris: &mut Vec<Triangle>, v0: Vec3, v1: Vec3, v2: Vec3, mat_id: u16) {
    let n = (v1 - v0).cross(v2 - v0).normalize_or_zero();
    tris.push(Triangle {
        v0,
        v1,
        v2,
        normal: n,
        mat_id,
    });
}

impl SceneBvh {
    /// Builds a participating-media reactor cavity with baffles, fuel/absorber rods, and detectors.
    pub fn build_reactor_scene() -> Self {
        let mats = vec![
            // 0: Enclosure diffuse reflector walls
            Material { albedo: Vec3::new(0.76, 0.78, 0.80), spec_prob: 0.15, is_detector: false, bin_base: 0 },
            // 1: Specular beryllium mirror baffles
            Material { albedo: Vec3::new(0.88, 0.91, 0.94), spec_prob: 0.75, is_detector: false, bin_base: 0 },
            // 2: Boron absorber control rods (low albedo)
            Material { albedo: Vec3::new(0.18, 0.22, 0.26), spec_prob: 0.05, is_detector: false, bin_base: 0 },
            // 3: Side detector strip (bins 0..31)
            Material { albedo: Vec3::new(0.35, 0.55, 0.75), spec_prob: 0.10, is_detector: true, bin_base: 0 },
            // 4: Back detector plate (bins 32..63)
            Material { albedo: Vec3::new(0.35, 0.75, 0.55), spec_prob: 0.10, is_detector: true, bin_base: 32 },
        ];

        let mut tris = Vec::with_capacity(200);
        // Outer chamber [-2, 2]^3 enclosure (inward normals)
        let c = Vec3::ZERO;
        let h = Vec3::splat(2.0);
        let p = [
            c + Vec3::new(-h.x, -h.y, -h.z),
            c + Vec3::new(h.x, -h.y, -h.z),
            c + Vec3::new(h.x, h.y, -h.z),
            c + Vec3::new(-h.x, h.y, -h.z),
            c + Vec3::new(-h.x, -h.y, h.z),
            c + Vec3::new(h.x, -h.y, h.z),
            c + Vec3::new(h.x, h.y, h.z),
            c + Vec3::new(-h.x, h.y, h.z),
        ];
        // Floor, ceiling, back/front walls
        let wall_quads = [
            ([0, 3, 2, 1], 0u16), // -Z
            ([4, 5, 6, 7], 4u16), // +Z back detector wall
            ([0, 4, 7, 3], 0u16), // -X
            ([1, 2, 6, 5], 3u16), // +X side detector wall
            ([3, 7, 6, 2], 0u16), // +Y
            ([0, 1, 5, 4], 0u16), // -Y
        ];
        for (q, m) in wall_quads {
            push_tri(&mut tris, p[q[0]], p[q[1]], p[q[2]], m);
            push_tri(&mut tris, p[q[0]], p[q[2]], p[q[3]], m);
        }

        // 5 internal specular baffle plates
        add_box(&mut tris, Vec3::new(-0.9, 0.3, -0.4), Vec3::new(0.06, 0.9, 0.75), 1);
        add_box(&mut tris, Vec3::new(0.75, -0.35, 0.35), Vec3::new(0.06, 0.85, 0.7), 1);
        add_box(&mut tris, Vec3::new(0.0, 0.85, 0.1), Vec3::new(0.85, 0.06, 0.65), 1);

        // 4 boron control/absorber rods arranged asymmetrically
        add_box(&mut tris, Vec3::new(-0.35, -0.4, 0.75), Vec3::new(0.14, 1.1, 0.14), 2);
        add_box(&mut tris, Vec3::new(0.30, 0.1, -0.75), Vec3::new(0.14, 0.95, 0.14), 2);
        add_box(&mut tris, Vec3::new(-0.15, -0.95, -0.15), Vec3::new(0.7, 0.12, 0.14), 2);
        add_box(&mut tris, Vec3::new(0.95, 0.55, -0.65), Vec3::new(0.16, 0.75, 0.16), 2);

        let n = tris.len();
        let tri_indices: Vec<usize> = (0..n).collect();
        let mut nodes = Vec::with_capacity(n * 2);
        nodes.push(BvhNode {
            bounds: Aabb::empty(),
            left_or_first: 0,
            count: 0,
        });

        let mut bvh = Self {
            tris,
            mats,
            tri_indices,
            nodes,
        };
        bvh.build_node(0, 0, n);
        bvh
    }

    fn tri_bounds(&self, idx: usize) -> Aabb {
        let t = &self.tris[idx];
        let mut b = Aabb::empty();
        b.grow_point(t.v0);
        b.grow_point(t.v1);
        b.grow_point(t.v2);
        b
    }

    fn build_node(&mut self, node_idx: usize, start: usize, count: usize) {
        let mut bounds = Aabb::empty();
        let mut cent_bounds = Aabb::empty();
        for i in start..(start + count) {
            let t = &self.tris[self.tri_indices[i]];
            let tb = self.tri_bounds(self.tri_indices[i]);
            bounds.grow_aabb(&tb);
            let c = (t.v0 + t.v1 + t.v2) * (1.0 / 3.0);
            cent_bounds.grow_point(c);
        }

        if count <= 3 {
            self.nodes[node_idx] = BvhNode {
                bounds,
                left_or_first: start as u32,
                count: count as u32,
            };
            return;
        }

        // SAH binned split across 3 axes (8 bins)
        const BINS: usize = 8;
        let mut best_cost = f32::MAX;
        let mut best_axis = 0usize;
        let mut best_split = 0.0f32;

        let ext = cent_bounds.max - cent_bounds.min;
        for axis in 0..3 {
            let len = ext[axis];
            if len < 1e-5 {
                continue;
            }
            let mut bin_bounds = [Aabb::empty(); BINS];
            let mut bin_count = [0usize; BINS];
            let scale = BINS as f32 / len;

            for i in start..(start + count) {
                let ti = self.tri_indices[i];
                let t = &self.tris[ti];
                let c = (t.v0[axis] + t.v1[axis] + t.v2[axis]) * (1.0 / 3.0);
                let b = (((c - cent_bounds.min[axis]) * scale) as usize).min(BINS - 1);
                bin_count[b] += 1;
                let tb = self.tri_bounds(ti);
                bin_bounds[b].grow_aabb(&tb);
            }

            let mut left_area = [0.0f32; BINS - 1];
            let mut left_cnt = [0usize; BINS - 1];
            let mut cur_b = Aabb::empty();
            let mut cur_c = 0usize;
            for b in 0..(BINS - 1) {
                cur_b.grow_aabb(&bin_bounds[b]);
                cur_c += bin_count[b];
                left_area[b] = cur_b.area();
                left_cnt[b] = cur_c;
            }

            let mut right_b = Aabb::empty();
            let mut right_c = 0usize;
            for b in (1..BINS).rev() {
                right_b.grow_aabb(&bin_bounds[b]);
                right_c += bin_count[b];
                let lc = left_cnt[b - 1];
                if lc > 0 && right_c > 0 {
                    let cost = left_area[b - 1] * (lc as f32) + right_b.area() * (right_c as f32);
                    if cost < best_cost {
                        best_cost = cost;
                        best_axis = axis;
                        best_split = cent_bounds.min[axis] + (b as f32) * (len / BINS as f32);
                    }
                }
            }
        }

        let leaf_cost = bounds.area() * (count as f32);
        if best_cost >= leaf_cost || best_cost == f32::MAX {
            self.nodes[node_idx] = BvhNode {
                bounds,
                left_or_first: start as u32,
                count: count as u32,
            };
            return;
        }

        let mut mid = start;
        for i in start..(start + count) {
            let t = &self.tris[self.tri_indices[i]];
            let c = (t.v0[best_axis] + t.v1[best_axis] + t.v2[best_axis]) * (1.0 / 3.0);
            if c < best_split {
                self.tri_indices.swap(i, mid);
                mid += 1;
            }
        }
        if mid == start || mid == start + count {
            mid = start + count / 2;
        }

        let left_idx = self.nodes.len();
        self.nodes.push(BvhNode {
            bounds: Aabb::empty(),
            left_or_first: 0,
            count: 0,
        });
        let right_idx = self.nodes.len();
        self.nodes.push(BvhNode {
            bounds: Aabb::empty(),
            left_or_first: 0,
            count: 0,
        });

        self.nodes[node_idx] = BvhNode {
            bounds,
            left_or_first: left_idx as u32,
            count: 0,
        };

        self.build_node(left_idx, start, mid - start);
        self.build_node(right_idx, mid, start + count - mid);
    }

    pub fn intersect_ray(&self, orig: Vec3, dir: Vec3, max_t: f32, visits: &mut u64) -> Option<RayHit> {
        let inv_dir = Vec3::new(
            1.0 / if dir.x.abs() > 1e-8 { dir.x } else { 1e-8 },
            1.0 / if dir.y.abs() > 1e-8 { dir.y } else { 1e-8 },
            1.0 / if dir.z.abs() > 1e-8 { dir.z } else { 1e-8 },
        );

        let mut best_t = max_t;
        let mut best_hit: Option<RayHit> = None;
        let mut stack: SmallVec<[usize; 32]> = SmallVec::new();
        if intersect_aabb_relaxed(&self.nodes[0].bounds, orig, inv_dir, best_t) < f32::MAX {
            stack.push(0);
        }

        while let Some(ni) = stack.pop() {
            *visits += 1;
            let node = &self.nodes[ni];
            if node.count > 0 {
                let first = node.left_or_first as usize;
                for i in first..(first + node.count as usize) {
                    let t = &self.tris[self.tri_indices[i]];
                    let e1 = t.v1 - t.v0;
                    let e2 = t.v2 - t.v0;
                    let pvec = dir.cross(e2);
                    let det = e1.dot(pvec);
                    if det.abs() < 1e-7 {
                        continue;
                    }
                    let inv_det = 1.0 / det;
                    let tvec = orig - t.v0;
                    let u = tvec.dot(pvec) * inv_det;
                    if u < 0.0 || u > 1.0 {
                        continue;
                    }
                    let qvec = tvec.cross(e1);
                    let v = dir.dot(qvec) * inv_det;
                    if v < 0.0 || u + v > 1.0 {
                        continue;
                    }
                    let dist = e2.dot(qvec) * inv_det;
                    if dist > 1e-4 && dist < best_t {
                        best_t = dist;
                        let n = if det < 0.0 { -t.normal } else { t.normal };
                        best_hit = Some(RayHit {
                            t: dist,
                            normal: n,
                            mat_id: t.mat_id,
                        });
                    }
                }
            } else {
                let l = node.left_or_first as usize;
                let r = l + 1;
                let tl = intersect_aabb_relaxed(&self.nodes[l].bounds, orig, inv_dir, best_t);
                let tr = intersect_aabb_relaxed(&self.nodes[r].bounds, orig, inv_dir, best_t);
                if tl < f32::MAX && tr < f32::MAX {
                    if tl < tr {
                        stack.push(r);
                        stack.push(l);
                    } else {
                        stack.push(l);
                        stack.push(r);
                    }
                } else if tl < f32::MAX {
                    stack.push(l);
                } else if tr < f32::MAX {
                    stack.push(r);
                }
            }
        }
        best_hit
    }
}
