use crate::scene::Triangle;
use glam::Vec3;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::{
    f32x4, f32x4_extract_lane, f32x4_gt, f32x4_le, f32x4_mul, f32x4_relaxed_madd,
    f32x4_relaxed_max, f32x4_relaxed_min, f32x4_relaxed_nmadd, f32x4_splat, f32x4_sub,
    i32x4_bitmask, v128, v128_and,
};

#[derive(Clone, Copy, Debug)]
pub struct Ray {
    pub origin: Vec3,
    pub dir: Vec3,
    pub inv_dir: Vec3,
    pub t_min: f32,
    pub t_max: f32,
}

impl Ray {
    #[inline]
    pub fn new(origin: Vec3, dir: Vec3, t_min: f32, t_max: f32) -> Self {
        let safe = |v: f32| -> f32 {
            if v.abs() < 1e-8 {
                if v < 0.0 { -1e8 } else { 1e8 }
            } else {
                1.0 / v
            }
        };
        Self {
            origin,
            dir,
            inv_dir: Vec3::new(safe(dir.x), safe(dir.y), safe(dir.z)),
            t_min,
            t_max,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Hit {
    pub t: f32,
    pub u: f32,
    pub v: f32,
    pub tri_idx: u32,
}

/// 4-wide SOA triangle packet for relaxed-SIMD Möller–Trumbore intersection.
#[derive(Clone, Copy, Debug)]
pub struct TriPacket4 {
    pub v0x: [f32; 4],
    pub v0y: [f32; 4],
    pub v0z: [f32; 4],
    pub e1x: [f32; 4],
    pub e1y: [f32; 4],
    pub e1z: [f32; 4],
    pub e2x: [f32; 4],
    pub e2y: [f32; 4],
    pub e2z: [f32; 4],
    pub tri_indices: [u32; 4],
    pub count: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct Aabb {
    pub bmin: Vec3,
    pub bmax: Vec3,
}

impl Aabb {
    pub fn empty() -> Self {
        Self {
            bmin: Vec3::splat(1e30),
            bmax: Vec3::splat(-1e30),
        }
    }

    #[inline]
    pub fn grow(&mut self, p: Vec3) {
        self.bmin = self.bmin.min(p);
        self.bmax = self.bmax.max(p);
    }

    #[inline]
    pub fn grow_aabb(&mut self, o: &Aabb) {
        self.bmin = self.bmin.min(o.bmin);
        self.bmax = self.bmax.max(o.bmax);
    }

    #[inline]
    pub fn area(&self) -> f32 {
        let e = (self.bmax - self.bmin).max(Vec3::ZERO);
        2.0 * (e.x * e.y + e.y * e.z + e.z * e.x)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct BvhNode {
    pub bmin: Vec3,
    pub bmax: Vec3,
    pub left_or_packet: u32,
    pub packet_count: u32, // >0 => leaf referencing packet_count TriPacket4s starting at left_or_packet
}

pub struct Bvh {
    pub nodes: Vec<BvhNode>,
    pub packets: Vec<TriPacket4>,
}

impl Bvh {
    pub fn build(tris: &[Triangle]) -> Self {
        let mut indices: Vec<u32> = (0..tris.len() as u32).collect();
        let mut nodes = Vec::with_capacity(tris.len());
        let mut packets = Vec::with_capacity((tris.len() + 3) / 4);
        Self::build_node(&mut nodes, &mut packets, tris, &mut indices);
        Self { nodes, packets }
    }

    fn build_node(
        nodes: &mut Vec<BvhNode>,
        packets: &mut Vec<TriPacket4>,
        tris: &[Triangle],
        slice: &mut [u32],
    ) -> u32 {
        let node_idx = nodes.len() as u32;
        let mut bounds = Aabb::empty();
        let mut cbounds = Aabb::empty();
        for &ti in slice.iter() {
            let tri = &tris[ti as usize];
            bounds.bmin = bounds.bmin.min(tri.bmin);
            bounds.bmax = bounds.bmax.max(tri.bmax);
            cbounds.grow(tri.centroid);
        }

        nodes.push(BvhNode {
            bmin: bounds.bmin,
            bmax: bounds.bmax,
            left_or_packet: 0,
            packet_count: 0,
        });

        if slice.len() <= 8 {
            let first_pkt = packets.len() as u32;
            let mut pkt_count = 0u32;
            for chunk in slice.chunks(4) {
                let mut pkt = TriPacket4 {
                    v0x: [0.0; 4],
                    v0y: [0.0; 4],
                    v0z: [0.0; 4],
                    e1x: [0.0; 4],
                    e1y: [0.0; 4],
                    e1z: [0.0; 4],
                    e2x: [0.0; 4],
                    e2y: [0.0; 4],
                    e2z: [0.0; 4],
                    tri_indices: [0; 4],
                    count: chunk.len() as u32,
                };
                for (lane, &ti) in chunk.iter().enumerate() {
                    let t = &tris[ti as usize];
                    pkt.v0x[lane] = t.v0.x;
                    pkt.v0y[lane] = t.v0.y;
                    pkt.v0z[lane] = t.v0.z;
                    pkt.e1x[lane] = t.e1.x;
                    pkt.e1y[lane] = t.e1.y;
                    pkt.e1z[lane] = t.e1.z;
                    pkt.e2x[lane] = t.e2.x;
                    pkt.e2y[lane] = t.e2.y;
                    pkt.e2z[lane] = t.e2.z;
                    pkt.tri_indices[lane] = ti;
                }
                packets.push(pkt);
                pkt_count += 1;
            }
            nodes[node_idx as usize].left_or_packet = first_pkt;
            nodes[node_idx as usize].packet_count = pkt_count;
            return node_idx;
        }

        // SAH binned split across 3 axes (8 bins)
        const BINS: usize = 8;
        let extent = cbounds.bmax - cbounds.bmin;
        let mut best_cost = 1e30f32;
        let mut best_axis = 0usize;
        let mut best_split_pos = 0.0f32;

        for axis in 0..3 {
            let ext = extent[axis];
            if ext < 1e-6 {
                continue;
            }
            let scale = (BINS as f32) / ext;
            let mut bin_bounds = [Aabb::empty(); BINS];
            let mut bin_counts = [0u32; BINS];

            for &ti in slice.iter() {
                let c = tris[ti as usize].centroid[axis];
                let b = (((c - cbounds.bmin[axis]) * scale) as usize).min(BINS - 1);
                bin_counts[b] += 1;
                bin_bounds[b].bmin = bin_bounds[b].bmin.min(tris[ti as usize].bmin);
                bin_bounds[b].bmax = bin_bounds[b].bmax.max(tris[ti as usize].bmax);
            }

            let mut left_area = [0.0f32; BINS - 1];
            let mut left_cnt = [0u32; BINS - 1];
            let mut cur_box = Aabb::empty();
            let mut cur_sum = 0u32;
            for i in 0..(BINS - 1) {
                cur_sum += bin_counts[i];
                cur_box.grow_aabb(&bin_bounds[i]);
                left_cnt[i] = cur_sum;
                left_area[i] = cur_box.area();
            }

            let mut cur_box_r = Aabb::empty();
            let mut cur_sum_r = 0u32;
            for i in (0..(BINS - 1)).rev() {
                cur_sum_r += bin_counts[i + 1];
                cur_box_r.grow_aabb(&bin_bounds[i + 1]);
                let cost = (left_cnt[i] as f32) * left_area[i]
                    + (cur_sum_r as f32) * cur_box_r.area();
                if cost > 0.0 && cost < best_cost {
                    best_cost = cost;
                    best_axis = axis;
                    best_split_pos = cbounds.bmin[axis] + ext * ((i + 1) as f32) / (BINS as f32);
                }
            }
        }

        // Partition in place
        let mut mid = 0usize;
        for i in 0..slice.len() {
            if tris[slice[i] as usize].centroid[best_axis] < best_split_pos {
                slice.swap(i, mid);
                mid += 1;
            }
        }
        if mid == 0 || mid == slice.len() {
            mid = slice.len() / 2;
        }

        let (left_slice, right_slice) = slice.split_at_mut(mid);
        let left_idx = Self::build_node(nodes, packets, tris, left_slice);
        let _right_idx = Self::build_node(nodes, packets, tris, right_slice);
        // Right child is always left_idx + subtree_size; store left_idx in left_or_packet?
        // Actually store right_idx in left_or_packet since left_idx == node_idx + 1 always!
        debug_assert_eq!(left_idx, node_idx + 1);
        nodes[node_idx as usize].left_or_packet = _right_idx;
        node_idx
    }

    /// Relaxed-SIMD ray vs AABB slab intersection using f32x4_relaxed_madd / min / max.
    #[inline]
    fn intersect_aabb(bmin: Vec3, bmax: Vec3, ray: &Ray, best_t: f32) -> f32 {
        #[cfg(target_arch = "wasm32")]
        {
            let neg_org_inv = f32x4(
                -ray.origin.x * ray.inv_dir.x,
                -ray.origin.y * ray.inv_dir.y,
                -ray.origin.z * ray.inv_dir.z,
                0.0,
            );
            let inv_d = f32x4(ray.inv_dir.x, ray.inv_dir.y, ray.inv_dir.z, 1.0);
            let vmin = f32x4(bmin.x, bmin.y, bmin.z, 0.0);
            let vmax = f32x4(bmax.x, bmax.y, bmax.z, 0.0);

            // t0 = bmin * inv_dir - origin * inv_dir (FMA via Wasm 3.0 relaxed_madd)
            let t0 = f32x4_relaxed_madd(vmin, inv_d, neg_org_inv);
            let t1 = f32x4_relaxed_madd(vmax, inv_d, neg_org_inv);

            let tmin_v = f32x4_relaxed_min(t0, t1);
            let tmax_v = f32x4_relaxed_max(t0, t1);

            let tmin = f32x4_extract_lane::<0>(tmin_v)
                .max(f32x4_extract_lane::<1>(tmin_v))
                .max(f32x4_extract_lane::<2>(tmin_v))
                .max(ray.t_min);
            let tmax = f32x4_extract_lane::<0>(tmax_v)
                .min(f32x4_extract_lane::<1>(tmax_v))
                .min(f32x4_extract_lane::<2>(tmax_v))
                .min(best_t);

            if tmax >= tmin { tmin } else { 1e30 }
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let t0 = (bmin - ray.origin) * ray.inv_dir;
            let t1 = (bmax - ray.origin) * ray.inv_dir;
            let tmin = t0.min(t1).max_element().max(ray.t_min);
            let tmax = t0.max(t1).min_element().min(best_t);
            if tmax >= tmin { tmin } else { 1e30 }
        }
    }

    /// 4-wide relaxed-SIMD Möller–Trumbore triangle packet intersection.
    #[inline]
    fn intersect_packet4(pkt: &TriPacket4, ray: &Ray, best_hit: &mut Option<Hit>, best_t: &mut f32) -> bool {
        #[cfg(target_arch = "wasm32")]
        {
            let load4 = |a: &[f32; 4]| -> v128 { f32x4(a[0], a[1], a[2], a[3]) };
            let ox = f32x4_splat(ray.origin.x);
            let oy = f32x4_splat(ray.origin.y);
            let oz = f32x4_splat(ray.origin.z);
            let dx = f32x4_splat(ray.dir.x);
            let dy = f32x4_splat(ray.dir.y);
            let dz = f32x4_splat(ray.dir.z);

            let e1x = load4(&pkt.e1x);
            let e1y = load4(&pkt.e1y);
            let e1z = load4(&pkt.e1z);
            let e2x = load4(&pkt.e2x);
            let e2y = load4(&pkt.e2y);
            let e2z = load4(&pkt.e2z);

            // h = d x e2 using relaxed FMA/FNMA
            let hx = f32x4_relaxed_nmadd(dz, e2y, f32x4_mul(dy, e2z));
            let hy = f32x4_relaxed_nmadd(dx, e2z, f32x4_mul(dz, e2x));
            let hz = f32x4_relaxed_nmadd(dy, e2x, f32x4_mul(dx, e2y));

            // det = dot(e1, h)
            let det = f32x4_relaxed_madd(e1z, hz, f32x4_relaxed_madd(e1y, hy, f32x4_mul(e1x, hx)));

            let svec_x = f32x4_sub(ox, load4(&pkt.v0x));
            let svec_y = f32x4_sub(oy, load4(&pkt.v0y));
            let svec_z = f32x4_sub(oz, load4(&pkt.v0z));

            // u_num = dot(svec, h)
            let u_num = f32x4_relaxed_madd(
                svec_z,
                hz,
                f32x4_relaxed_madd(svec_y, hy, f32x4_mul(svec_x, hx)),
            );

            // q = svec x e1
            let qx = f32x4_relaxed_nmadd(svec_z, e1y, f32x4_mul(svec_y, e1z));
            let qy = f32x4_relaxed_nmadd(svec_x, e1z, f32x4_mul(svec_z, e1x));
            let qz = f32x4_relaxed_nmadd(svec_y, e1x, f32x4_mul(svec_x, e1y));

            // v_num = dot(d, q)
            let v_num = f32x4_relaxed_madd(dz, qz, f32x4_relaxed_madd(dy, qy, f32x4_mul(dx, qx)));
            // t_num = dot(e2, q)
            let t_num = f32x4_relaxed_madd(e2z, qz, f32x4_relaxed_madd(e2y, qy, f32x4_mul(e2x, qx)));

            // Quick broad mask for positive-det or negative-det hits (avoiding divide for non-hits)
            let eps = f32x4_splat(1e-7);
            let neg_eps = f32x4_splat(-1e-7);
            let pos_mask = f32x4_gt(det, eps);
            let neg_mask = f32x4_le(det, neg_eps);
            let valid_mask = i32x4_bitmask(v128_and(
                f32x4_gt(f32x4_relaxed_max(det, f32x4_sub(f32x4_splat(0.0), det)), eps),
                f32x4_gt(f32x4_splat(1.0), f32x4_splat(0.0)),
            ));
            let _ = (pos_mask, neg_mask);
            if valid_mask == 0 {
                return false;
            }

            let det_arr = [
                f32x4_extract_lane::<0>(det),
                f32x4_extract_lane::<1>(det),
                f32x4_extract_lane::<2>(det),
                f32x4_extract_lane::<3>(det),
            ];
            let u_arr = [
                f32x4_extract_lane::<0>(u_num),
                f32x4_extract_lane::<1>(u_num),
                f32x4_extract_lane::<2>(u_num),
                f32x4_extract_lane::<3>(u_num),
            ];
            let v_arr = [
                f32x4_extract_lane::<0>(v_num),
                f32x4_extract_lane::<1>(v_num),
                f32x4_extract_lane::<2>(v_num),
                f32x4_extract_lane::<3>(v_num),
            ];
            let t_arr = [
                f32x4_extract_lane::<0>(t_num),
                f32x4_extract_lane::<1>(t_num),
                f32x4_extract_lane::<2>(t_num),
                f32x4_extract_lane::<3>(t_num),
            ];

            let mut any = false;
            for i in 0..(pkt.count as usize) {
                let d = det_arr[i];
                if d.abs() < 1e-7 {
                    continue;
                }
                let inv_d = 1.0 / d;
                let u = u_arr[i] * inv_d;
                if u < 0.0 || u > 1.0 {
                    continue;
                }
                let v = v_arr[i] * inv_d;
                if v < 0.0 || (u + v) > 1.0 {
                    continue;
                }
                let t = t_arr[i] * inv_d;
                if t > ray.t_min && t < *best_t {
                    *best_t = t;
                    *best_hit = Some(Hit {
                        t,
                        u,
                        v,
                        tri_idx: pkt.tri_indices[i],
                    });
                    any = true;
                }
            }
            any
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut any = false;
            for i in 0..(pkt.count as usize) {
                let v0 = Vec3::new(pkt.v0x[i], pkt.v0y[i], pkt.v0z[i]);
                let e1 = Vec3::new(pkt.e1x[i], pkt.e1y[i], pkt.e1z[i]);
                let e2 = Vec3::new(pkt.e2x[i], pkt.e2y[i], pkt.e2z[i]);
                let h = ray.dir.cross(e2);
                let det = e1.dot(h);
                if det.abs() < 1e-7 {
                    continue;
                }
                let inv_d = 1.0 / det;
                let s = ray.origin - v0;
                let u = s.dot(h) * inv_d;
                if u < 0.0 || u > 1.0 {
                    continue;
                }
                let q = s.cross(e1);
                let v = ray.dir.dot(q) * inv_d;
                if v < 0.0 || u + v > 1.0 {
                    continue;
                }
                let t = e2.dot(q) * inv_d;
                if t > ray.t_min && t < *best_t {
                    *best_t = t;
                    *best_hit = Some(Hit {
                        t,
                        u,
                        v,
                        tri_idx: pkt.tri_indices[i],
                    });
                    any = true;
                }
            }
            any
        }
    }

    pub fn trace_closest(&self, ray: &Ray) -> Option<Hit> {
        let mut stack = [0u32; 64];
        let mut sp = 0usize;
        let mut cur = 0u32;
        let mut best_t = ray.t_max;
        let mut best_hit: Option<Hit> = None;

        if Self::intersect_aabb(self.nodes[0].bmin, self.nodes[0].bmax, ray, best_t) >= 1e29 {
            return None;
        }

        loop {
            let node = &self.nodes[cur as usize];
            if node.packet_count > 0 {
                let start = node.left_or_packet as usize;
                let end = start + node.packet_count as usize;
                for p in start..end {
                    Self::intersect_packet4(&self.packets[p], ray, &mut best_hit, &mut best_t);
                }
                if sp == 0 {
                    break;
                }
                sp -= 1;
                cur = stack[sp];
            } else {
                let left = cur + 1;
                let right = node.left_or_packet;
                let dl = Self::intersect_aabb(self.nodes[left as usize].bmin, self.nodes[left as usize].bmax, ray, best_t);
                let dr = Self::intersect_aabb(self.nodes[right as usize].bmin, self.nodes[right as usize].bmax, ray, best_t);
                let (near, d_near, far, d_far) = if dl <= dr {
                    (left, dl, right, dr)
                } else {
                    (right, dr, left, dl)
                };
                if d_near >= 1e29 {
                    if sp == 0 {
                        break;
                    }
                    sp -= 1;
                    cur = stack[sp];
                } else {
                    cur = near;
                    if d_far < 1e29 && sp < 64 {
                        stack[sp] = far;
                        sp += 1;
                    }
                }
            }
        }
        best_hit
    }

    /// Any-hit shadow ray visibility test (returns true if unoccluded).
    pub fn visible(&self, origin: Vec3, target: Vec3, normal: Vec3) -> bool {
        let to = target - origin;
        let dist = to.length();
        if dist < 1e-4 {
            return true;
        }
        let dir = to / dist;
        let ray = Ray::new(origin + normal * 2e-3, dir, 1e-4, dist - 4e-3);

        let mut stack = [0u32; 64];
        let mut sp = 0usize;
        let mut cur = 0u32;
        let mut best_t = ray.t_max;
        let mut hit = None;

        if Self::intersect_aabb(self.nodes[0].bmin, self.nodes[0].bmax, &ray, best_t) >= 1e29 {
            return true;
        }

        loop {
            let node = &self.nodes[cur as usize];
            if node.packet_count > 0 {
                let start = node.left_or_packet as usize;
                let end = start + node.packet_count as usize;
                for p in start..end {
                    if Self::intersect_packet4(&self.packets[p], &ray, &mut hit, &mut best_t) {
                        return false;
                    }
                }
                if sp == 0 {
                    break;
                }
                sp -= 1;
                cur = stack[sp];
            } else {
                let left = cur + 1;
                let right = node.left_or_packet;
                let dl = Self::intersect_aabb(self.nodes[left as usize].bmin, self.nodes[left as usize].bmax, &ray, best_t);
                let dr = Self::intersect_aabb(self.nodes[right as usize].bmin, self.nodes[right as usize].bmax, &ray, best_t);
                if dl < 1e29 {
                    if dr < 1e29 && sp < 64 {
                        stack[sp] = right;
                        sp += 1;
                    }
                    cur = left;
                } else if dr < 1e29 {
                    cur = right;
                } else {
                    if sp == 0 {
                        break;
                    }
                    sp -= 1;
                    cur = stack[sp];
                }
            }
        }
        true
    }
}
