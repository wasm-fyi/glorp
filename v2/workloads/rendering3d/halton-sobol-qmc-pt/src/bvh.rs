//! Binary SAH BVH over scene triangles + fast sphere & triangle intersection.

use alloc::vec::Vec;
use glam::Vec3;
use crate::scene::{Scene, Triangle};

#[derive(Clone, Copy)]
pub struct Aabb {
    pub min: Vec3,
    pub max: Vec3,
}

impl Aabb {
    pub fn empty() -> Self {
        Self { min: Vec3::splat(1e30), max: Vec3::splat(-1e30) }
    }

    #[inline]
    pub fn expand_point(&mut self, p: Vec3) {
        self.min = self.min.min(p);
        self.max = self.max.max(p);
    }

    #[inline]
    pub fn expand_aabb(&mut self, o: Aabb) {
        self.min = self.min.min(o.min);
        self.max = self.max.max(o.max);
    }

    #[inline]
    pub fn surface_area(&self) -> f32 {
        let d = (self.max - self.min).max(Vec3::ZERO);
        2.0 * (d.x * d.y + d.y * d.z + d.z * d.x)
    }

    #[inline]
    pub fn intersect(&self, ro: Vec3, inv_d: Vec3, tmin: f32, tmax: f32) -> bool {
        let t0 = (self.min - ro) * inv_d;
        let t1 = (self.max - ro) * inv_d;
        let lo = t0.min(t1).max_element().max(tmin);
        let hi = t0.max(t1).min_element().min(tmax);
        lo <= hi
    }
}

#[derive(Clone, Copy)]
pub struct BvhNode {
    pub bounds: Aabb,
    pub left: u32,
    pub right: u32,
    pub first: u32,
    pub count: u32,
}

pub struct Bvh {
    pub nodes: Vec<BvhNode>,
    pub tri_indices: Vec<u32>,
}

#[derive(Clone, Copy)]
pub struct Hit {
    pub t: f32,
    pub pos: Vec3,
    pub normal: Vec3,
    pub geom_normal: Vec3,
    pub mat_id: u32,
    pub hit: bool,
}

#[inline]
fn safe_inv_dir(d: Vec3) -> Vec3 {
    let inv = |c: f32| -> f32 {
        if c >= 0.0 { if c < 1e-8 { 1e8 } else { 1.0 / c } }
        else { if c > -1e-8 { -1e8 } else { 1.0 / c } }
    };
    Vec3::new(inv(d.x), inv(d.y), inv(d.z))
}

#[inline]
fn hit_tri(tri: &Triangle, ro: Vec3, rd: Vec3, tmin: f32, tmax: f32) -> Option<f32> {
    let pvec = rd.cross(tri.e2);
    let det = tri.e1.dot(pvec);
    if det.abs() < 1e-8 {
        return None;
    }
    let inv_det = 1.0 / det;
    let tvec = ro - tri.v0;
    let u = tvec.dot(pvec) * inv_det;
    if u < 0.0 || u > 1.0 {
        return None;
    }
    let qvec = tvec.cross(tri.e1);
    let v = rd.dot(qvec) * inv_det;
    if v < 0.0 || u + v > 1.0 {
        return None;
    }
    let t = tri.e2.dot(qvec) * inv_det;
    if t >= tmin && t < tmax { Some(t) } else { None }
}

impl Bvh {
    pub fn build(scene: &Scene) -> Self {
        let n = scene.tris.len();
        let mut tri_indices: Vec<u32> = (0..n as u32).collect();
        let mut prim_bounds = Vec::with_capacity(n);
        let mut prim_cen = Vec::with_capacity(n);
        for t in &scene.tris {
            let mut b = Aabb::empty();
            b.expand_point(t.v0);
            b.expand_point(t.v0 + t.e1);
            b.expand_point(t.v0 + t.e2);
            prim_bounds.push(b);
            prim_cen.push((t.v0 + (t.v0 + t.e1) + (t.v0 + t.e2)) * (1.0 / 3.0));
        }

        let mut nodes = Vec::with_capacity(2 * n + 2);
        Self::build_rec(&mut nodes, &mut tri_indices, &prim_bounds, &prim_cen, 0, n as u32, 0);
        Self { nodes, tri_indices }
    }

    fn build_rec(
        nodes: &mut Vec<BvhNode>,
        tri_indices: &mut [u32],
        prim_bounds: &[Aabb],
        prim_cen: &[Vec3],
        first: u32,
        count: u32,
        depth: u32,
    ) -> u32 {
        let idx = nodes.len() as u32;
        let mut bounds = Aabb::empty();
        let mut cbounds = Aabb::empty();
        for i in 0..count {
            let p = tri_indices[(first + i) as usize] as usize;
            bounds.expand_aabb(prim_bounds[p]);
            cbounds.expand_point(prim_cen[p]);
        }
        nodes.push(BvhNode { bounds, left: 0, right: 0, first, count: 0 });

        if count <= 2 || depth >= 32 {
            nodes[idx as usize].count = count;
            return idx;
        }

        let extent = cbounds.max - cbounds.min;
        let axis = if extent.x >= extent.y && extent.x >= extent.z { 0 }
                   else if extent.y >= extent.z { 1 } else { 2 };
        let span = extent[axis];
        if span < 1e-6 {
            nodes[idx as usize].count = count;
            return idx;
        }

        const BINS: usize = 8;
        let mut bin_bounds = [Aabb::empty(); BINS];
        let mut bin_cnt = [0u32; BINS];
        let cmin = cbounds.min[axis];
        let scale = (BINS as f32) / span;

        for i in 0..count {
            let p = tri_indices[(first + i) as usize] as usize;
            let b = (((prim_cen[p][axis] - cmin) * scale) as isize).clamp(0, (BINS - 1) as isize) as usize;
            bin_cnt[b] += 1;
            bin_bounds[b].expand_aabb(prim_bounds[p]);
        }

        let parent_area = bounds.surface_area().max(1e-8);
        let mut left_area = [0.0f32; BINS - 1];
        let mut left_cnt = [0u32; BINS - 1];
        let mut acc_l = Aabb::empty();
        let mut cnt_l = 0u32;
        for b in 0..(BINS - 1) {
            acc_l.expand_aabb(bin_bounds[b]);
            cnt_l += bin_cnt[b];
            left_area[b] = acc_l.surface_area();
            left_cnt[b] = cnt_l;
        }

        let mut best_cost = f32::MAX;
        let mut best_split = BINS / 2;
        let mut acc_r = Aabb::empty();
        let mut cnt_r = 0u32;
        for b in (1..BINS).rev() {
            acc_r.expand_aabb(bin_bounds[b]);
            cnt_r += bin_cnt[b];
            let lc = left_cnt[b - 1];
            if lc == 0 || cnt_r == 0 { continue; }
            let cost = 1.0 + (left_area[b - 1] * (lc as f32) + acc_r.surface_area() * (cnt_r as f32)) / parent_area;
            if cost < best_cost {
                best_cost = cost;
                best_split = b;
            }
        }

        let mut i = first;
        let mut j = first + count;
        while i < j {
            let p = tri_indices[i as usize] as usize;
            let b = (((prim_cen[p][axis] - cmin) * scale) as isize).clamp(0, (BINS - 1) as isize) as usize;
            if b < best_split {
                i += 1;
            } else {
                j -= 1;
                tri_indices.swap(i as usize, j as usize);
            }
        }
        let mut left_count = i - first;
        if left_count == 0 || left_count == count {
            left_count = count / 2;
        }

        let l_idx = Self::build_rec(nodes, tri_indices, prim_bounds, prim_cen, first, left_count, depth + 1);
        let r_idx = Self::build_rec(nodes, tri_indices, prim_bounds, prim_cen, first + left_count, count - left_count, depth + 1);
        nodes[idx as usize].left = l_idx;
        nodes[idx as usize].right = r_idx;
        idx
    }

    pub fn intersect(&self, scene: &Scene, ro: Vec3, rd: Vec3, tmin: f32, tmax: f32) -> Hit {
        let mut best = Hit {
            t: tmax,
            pos: Vec3::ZERO,
            normal: Vec3::Y,
            geom_normal: Vec3::Y,
            mat_id: 0,
            hit: false,
        };
        let inv_d = safe_inv_dir(rd);
        let mut stack = [0u32; 64];
        let mut sp = 1usize;
        stack[0] = 0;

        while sp > 0 {
            sp -= 1;
            let n = &self.nodes[stack[sp] as usize];
            if !n.bounds.intersect(ro, inv_d, tmin, best.t) {
                continue;
            }
            if n.count > 0 {
                for i in 0..n.count {
                    let tid = self.tri_indices[(n.first + i) as usize] as usize;
                    let tri = &scene.tris[tid];
                    if let Some(t) = hit_tri(tri, ro, rd, tmin, best.t) {
                        best.t = t;
                        best.pos = ro + rd * t;
                        best.geom_normal = tri.normal;
                        best.normal = if tri.normal.dot(rd) < 0.0 { tri.normal } else { -tri.normal };
                        best.mat_id = tri.mat_id;
                        best.hit = true;
                    }
                }
            } else {
                stack[sp] = n.right;
                stack[sp + 1] = n.left;
                sp += 2;
            }
        }

        for s in &scene.spheres {
            let oc = ro - s.center;
            let b = oc.dot(rd);
            let c = oc.dot(oc) - s.radius * s.radius;
            let disc = b * b - c;
            if disc <= 0.0 { continue; }
            let sq = libm::sqrtf(disc);
            let mut t = -b - sq;
            if t < tmin || t >= best.t {
                t = -b + sq;
            }
            if t >= tmin && t < best.t {
                best.t = t;
                best.pos = ro + rd * t;
                let gn = (best.pos - s.center) / s.radius;
                best.geom_normal = gn;
                best.normal = if gn.dot(rd) < 0.0 { gn } else { -gn };
                best.mat_id = s.mat_id;
                best.hit = true;
            }
        }

        best
    }

    pub fn occluded(&self, scene: &Scene, ro: Vec3, rd: Vec3, tmin: f32, tmax: f32) -> bool {
        let inv_d = safe_inv_dir(rd);
        let mut stack = [0u32; 64];
        let mut sp = 1usize;
        stack[0] = 0;

        while sp > 0 {
            sp -= 1;
            let n = &self.nodes[stack[sp] as usize];
            if !n.bounds.intersect(ro, inv_d, tmin, tmax) {
                continue;
            }
            if n.count > 0 {
                for i in 0..n.count {
                    let tid = self.tri_indices[(n.first + i) as usize] as usize;
                    if hit_tri(&scene.tris[tid], ro, rd, tmin, tmax).is_some() {
                        return true;
                    }
                }
            } else {
                stack[sp] = n.right;
                stack[sp + 1] = n.left;
                sp += 2;
            }
        }

        for s in &scene.spheres {
            let oc = ro - s.center;
            let b = oc.dot(rd);
            let c = oc.dot(oc) - s.radius * s.radius;
            let disc = b * b - c;
            if disc <= 0.0 { continue; }
            let sq = libm::sqrtf(disc);
            let t0 = -b - sq;
            if t0 >= tmin && t0 < tmax { return true; }
            let t1 = -b + sq;
            if t1 >= tmin && t1 < tmax { return true; }
        }

        false
    }
}
