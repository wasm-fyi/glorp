use alloc::vec;
use alloc::vec::Vec;
use glam::Vec3;

use crate::rng::{f32_acos, f32_atan2, f32_sin_cos, f32_sqrt, INV_PI, PI, TWO_PI};

/// Compact 32-byte Jensen Photon record with compressed spherical direction.
#[derive(Clone, Copy)]
#[repr(C)]
pub struct Photon {
    pub pos: [f32; 3],
    pub power: [f32; 3],
    pub theta: u8,
    pub phi: u8,
    pub axis: u8,
    pub _pad: u8,
}

impl Photon {
    #[inline]
    pub fn new(pos: Vec3, power: Vec3, incoming_dir: Vec3) -> Self {
        let theta_f = f32_acos(incoming_dir.z.clamp(-1.0, 1.0)) * (255.0 * INV_PI);
        let mut phi_f = f32_atan2(incoming_dir.y, incoming_dir.x);
        if phi_f < 0.0 {
            phi_f += TWO_PI;
        }
        let phi_q = (phi_f * (256.0 / TWO_PI)) as u32 & 255;
        Self {
            pos: [pos.x, pos.y, pos.z],
            power: [power.x, power.y, power.z],
            theta: (theta_f.clamp(0.0, 255.0)) as u8,
            phi: phi_q as u8,
            axis: 0,
            _pad: 0,
        }
    }
}

/// Precomputed spherical decoding LUTs (Jensen's 256-entry sin/cos tables).
pub struct DirLut {
    pub sin_theta: [f32; 256],
    pub cos_theta: [f32; 256],
    pub sin_phi: [f32; 256],
    pub cos_phi: [f32; 256],
}

impl DirLut {
    pub fn new() -> Self {
        let mut sin_theta = [0.0f32; 256];
        let mut cos_theta = [0.0f32; 256];
        let mut sin_phi = [0.0f32; 256];
        let mut cos_phi = [0.0f32; 256];
        for i in 0..256 {
            let th = (i as f32) * (PI / 255.0);
            let ph = (i as f32) * (TWO_PI / 256.0);
            let (st, ct) = f32_sin_cos(th);
            let (sp, cp) = f32_sin_cos(ph);
            sin_theta[i] = st;
            cos_theta[i] = ct;
            sin_phi[i] = sp;
            cos_phi[i] = cp;
        }
        Self {
            sin_theta,
            cos_theta,
            sin_phi,
            cos_phi,
        }
    }

    #[inline]
    pub fn decode(&self, theta: u8, phi: u8) -> Vec3 {
        let st = self.sin_theta[theta as usize];
        let ct = self.cos_theta[theta as usize];
        let sp = self.sin_phi[phi as usize];
        let cp = self.cos_phi[phi as usize];
        Vec3::new(st * cp, st * sp, ct)
    }
}

/// Left-balanced 3D KD-Tree in 1-indexed heap layout (Jensen 2001).
pub struct PhotonKdTree {
    /// 1-indexed balanced heap array: index 0 is unused sentinel, nodes live in 1..=count.
    pub nodes: Vec<Photon>,
    pub count: usize,
    pub bbox_min: [f32; 3],
    pub bbox_max: [f32; 3],
    pub half_stored: usize,
}

/// Compute the exact left-subtree size for a complete left-balanced binary tree of `n` nodes.
#[inline]
fn left_subtree_size(n: usize) -> usize {
    if n <= 1 {
        return 0;
    }
    let mut k = 1usize;
    while (k << 1) <= n {
        k <<= 1;
    }
    // k is highest power of 2 <= n. Last level has (n - k + 1) nodes.
    let half_last = k >> 1;
    let last_level = n - k + 1;
    if last_level >= half_last {
        k - 1
    } else {
        (half_last - 1) + last_level
    }
}

/// Deterministic in-place Hoare/Lomuto quickselect partitioning `arr[start..=end]`
/// so that `arr[median]` is the median along `axis`.
fn median_partition(arr: &mut [Photon], mut start: usize, mut end: usize, median: usize, axis: usize) {
    while end > start {
        let mid = start + ((end - start) >> 1);
        // Median-of-three pivot selection for O(N) expected and avoidance of degenerate splits
        let a_val = arr[start].pos[axis];
        let m_val = arr[mid].pos[axis];
        let e_val = arr[end].pos[axis];
        let pivot_idx = if (a_val <= m_val && m_val <= e_val) || (e_val <= m_val && m_val <= a_val) {
            mid
        } else if (m_val <= a_val && a_val <= e_val) || (e_val <= a_val && a_val <= m_val) {
            start
        } else {
            end
        };
        arr.swap(pivot_idx, end);
        let pivot = arr[end].pos[axis];

        let mut i = start;
        for j in start..end {
            if arr[j].pos[axis] < pivot {
                arr.swap(i, j);
                i += 1;
            }
        }
        arr.swap(i, end);

        if i == median {
            return;
        } else if i < median {
            start = i + 1;
        } else {
            if i == 0 {
                return;
            }
            end = i - 1;
        }
    }
}

impl PhotonKdTree {
    pub fn build(mut raw: Vec<Photon>) -> Self {
        let count = raw.len();
        if count == 0 {
            return Self {
                nodes: Vec::new(),
                count: 0,
                bbox_min: [0.0; 3],
                bbox_max: [0.0; 3],
                half_stored: 0,
            };
        }

        let mut bmin = [f32::MAX; 3];
        let mut bmax = [f32::MIN; 3];
        for p in &raw {
            for a in 0..3 {
                if p.pos[a] < bmin[a] {
                    bmin[a] = p.pos[a];
                }
                if p.pos[a] > bmax[a] {
                    bmax[a] = p.pos[a];
                }
            }
        }

        let sentinel = Photon {
            pos: [0.0; 3],
            power: [0.0; 3],
            theta: 0,
            phi: 0,
            axis: 0,
            _pad: 0,
        };
        let mut nodes = vec![sentinel; count + 1];

        // Iterative balancing work stack: (heap_index, start, end, bmin, bmax)
        let mut stack: Vec<(usize, usize, usize, [f32; 3], [f32; 3])> = Vec::with_capacity(64);
        stack.push((1, 0, count - 1, bmin, bmax));

        while let Some((idx, start, end, cur_min, cur_max)) = stack.pop() {
            if start == end {
                let mut p = raw[start];
                p.axis = 3; // leaf marker
                nodes[idx] = p;
                continue;
            }

            let dx = cur_max[0] - cur_min[0];
            let dy = cur_max[1] - cur_min[1];
            let dz = cur_max[2] - cur_min[2];
            let axis: usize = if dx >= dy && dx >= dz {
                0
            } else if dy >= dz {
                1
            } else {
                2
            };

            let n = end - start + 1;
            let left_n = left_subtree_size(n);
            let median = start + left_n;

            median_partition(&mut raw, start, end, median, axis);

            let mut med_photon = raw[median];
            med_photon.axis = axis as u8;
            let split_val = med_photon.pos[axis];
            nodes[idx] = med_photon;

            // Push right child
            if median < end {
                let mut r_min = cur_min;
                r_min[axis] = split_val;
                stack.push((idx * 2 + 1, median + 1, end, r_min, cur_max));
            }
            // Push left child
            if start < median {
                let mut l_max = cur_max;
                l_max[axis] = split_val;
                stack.push((idx * 2, start, median - 1, cur_min, l_max));
            }
        }

        Self {
            nodes,
            count,
            bbox_min: bmin,
            bbox_max: bmax,
            half_stored: count >> 1,
        }
    }

    /// Scale all stored photon powers by `scale` (e.g. `1.0 / emitted_count`).
    pub fn scale_powers(&mut self, scale: f32) {
        for p in self.nodes.iter_mut().skip(1) {
            p.power[0] *= scale;
            p.power[1] *= scale;
            p.power[2] *= scale;
        }
    }
}

/// Reusable scratch buffer for kNN max-heap priority queue search (avoids per-query allocations).
pub struct KnnQuery {
    pub dist2: [f32; 65],
    pub indices: [u32; 65],
    pub found: usize,
    pub max_k: usize,
    pub max_dist2: f32,
    pub got_heap: bool,
}

impl KnnQuery {
    pub fn new(max_k: usize) -> Self {
        Self {
            dist2: [0.0; 65],
            indices: [0; 65],
            found: 0,
            max_k: max_k.min(64),
            max_dist2: 0.0,
            got_heap: false,
        }
    }

    #[inline]
    pub fn reset(&mut self, max_k: usize, max_radius: f32) {
        self.found = 0;
        self.max_k = max_k.min(64);
        self.max_dist2 = max_radius * max_radius;
        self.got_heap = false;
    }

    /// Insert a candidate photon at distance squared `d2` into the bounded max-heap.
    #[inline]
    fn push_candidate(&mut self, node_idx: u32, d2: f32) {
        if self.found < self.max_k {
            self.found += 1;
            self.dist2[self.found] = d2;
            self.indices[self.found] = node_idx;
        } else {
            if !self.got_heap {
                // Build 1-indexed max-heap in-place
                let half = self.found >> 1;
                for k in (1..=half).rev() {
                    let mut parent = k;
                    let d_val = self.dist2[parent];
                    let i_val = self.indices[parent];
                    while parent <= half {
                        let mut child = parent << 1;
                        if child < self.found && self.dist2[child] < self.dist2[child + 1] {
                            child += 1;
                        }
                        if d_val >= self.dist2[child] {
                            break;
                        }
                        self.dist2[parent] = self.dist2[child];
                        self.indices[parent] = self.indices[child];
                        parent = child;
                    }
                    self.dist2[parent] = d_val;
                    self.indices[parent] = i_val;
                }
                self.got_heap = true;
            }

            // Replace max element (index 1) and sift down
            let mut parent = 1usize;
            let half = self.found >> 1;
            while parent <= half {
                let mut child = parent << 1;
                if child < self.found && self.dist2[child] < self.dist2[child + 1] {
                    child += 1;
                }
                if d2 >= self.dist2[child] {
                    break;
                }
                self.dist2[parent] = self.dist2[child];
                self.indices[parent] = self.indices[child];
                parent = child;
            }
            self.dist2[parent] = d2;
            self.indices[parent] = node_idx;
            self.max_dist2 = self.dist2[1];
        }
    }

    /// Locate up to `max_k` nearest photons within `max_radius` using branch-and-bound traversal.
    pub fn locate(&mut self, tree: &PhotonKdTree, query_pos: Vec3) {
        if tree.count == 0 {
            return;
        }
        let q = [query_pos.x, query_pos.y, query_pos.z];
        // Quick AABB distance rejection before traversing tree
        let mut box_d2 = 0.0f32;
        for a in 0..3 {
            if q[a] < tree.bbox_min[a] {
                let d = tree.bbox_min[a] - q[a];
                box_d2 += d * d;
            } else if q[a] > tree.bbox_max[a] {
                let d = q[a] - tree.bbox_max[a];
                box_d2 += d * d;
            }
        }
        if box_d2 >= self.max_dist2 {
            return;
        }
        let mut stack = [0u32; 64];
        let mut sp = 0usize;
        stack[sp] = 1;
        sp += 1;

        while sp > 0 {
            sp -= 1;
            let idx = stack[sp] as usize;
            let node = &tree.nodes[idx];

            // Branch-and-bound child push if internal node
            if idx <= tree.half_stored {
                let axis = node.axis as usize;
                let delta = q[axis] - node.pos[axis];
                let left = idx << 1;
                let right = left + 1;

                if delta > 0.0 {
                    // Near child is right, far child is left
                    if delta * delta < self.max_dist2 && left <= tree.count {
                        stack[sp] = left as u32;
                        sp += 1;
                    }
                    if right <= tree.count {
                        stack[sp] = right as u32;
                        sp += 1;
                    }
                } else {
                    // Near child is left, far child is right
                    if delta * delta < self.max_dist2 && right <= tree.count {
                        stack[sp] = right as u32;
                        sp += 1;
                    }
                    if left <= tree.count {
                        stack[sp] = left as u32;
                        sp += 1;
                    }
                }
            }

            let dx = node.pos[0] - q[0];
            let dy = node.pos[1] - q[1];
            let dz = node.pos[2] - q[2];
            let d2 = dx * dx + dy * dy + dz * dz;
            if d2 < self.max_dist2 {
                self.push_candidate(idx as u32, d2);
            }
        }
    }

    /// Compute Jensen's cone-filtered irradiance estimate using SIMD128 4-photon batches.
    pub fn cone_filtered_irradiance(
        &self,
        tree: &PhotonKdTree,
        lut: &DirLut,
        normal: Vec3,
        cone_k: f32,
    ) -> Vec3 {
        if self.found < 3 {
            return Vec3::ZERO;
        }

        // Actual max squared radius among located photons
        let mut max_d2 = 0.0f32;
        if self.got_heap {
            max_d2 = self.dist2[1];
        } else {
            for i in 1..=self.found {
                if self.dist2[i] > max_d2 {
                    max_d2 = self.dist2[i];
                }
            }
        }
        if max_d2 < 1e-8 {
            return Vec3::ZERO;
        }

        let max_r = crate::rng::f32_sqrt(max_d2);
        let inv_kr = 1.0 / (cone_k * max_r);

        let mut acc_r: f32;
        let mut acc_g: f32;
        let mut acc_b: f32;

        // Process 4 gathered photons per SIMD128 iteration
        #[cfg(target_arch = "wasm32")]
        unsafe {
            use core::arch::wasm32::{
                f32x4, f32x4_add, f32x4_extract_lane, f32x4_max, f32x4_mul, f32x4_splat,
                f32x4_sqrt, f32x4_sub, v128, v128_load,
            };
            let v_inv_kr = f32x4_splat(inv_kr);
            let v_one = f32x4_splat(1.0);
            let v_zero = f32x4_splat(0.0);
            let mut sum_r = f32x4_splat(0.0);
            let mut sum_g = f32x4_splat(0.0);
            let mut sum_b = f32x4_splat(0.0);

            let mut i = 1usize;
            while i + 3 <= self.found {
                let d2_v = f32x4(
                    self.dist2[i],
                    self.dist2[i + 1],
                    self.dist2[i + 2],
                    self.dist2[i + 3],
                );
                let dist_v = f32x4_sqrt(f32x4_max(d2_v, v_zero));
                let w_raw = f32x4_max(f32x4_sub(v_one, f32x4_mul(dist_v, v_inv_kr)), v_zero);

                let mut pr = [0.0f32; 4];
                let mut pg = [0.0f32; 4];
                let mut pb = [0.0f32; 4];
                let mut mask = [0.0f32; 4];

                for lane in 0..4 {
                    let p = &tree.nodes[self.indices[i + lane] as usize];
                    let dir = lut.decode(p.theta, p.phi);
                    // Incoming photon direction points toward hit; dot(normal, -dir) > 0
                    if normal.dot(-dir) > 0.02 {
                        pr[lane] = p.power[0];
                        pg[lane] = p.power[1];
                        pb[lane] = p.power[2];
                        mask[lane] = 1.0;
                    }
                }

                let w = f32x4_mul(w_raw, v128_load(mask.as_ptr() as *const v128));
                sum_r = f32x4_add(sum_r, f32x4_mul(w, v128_load(pr.as_ptr() as *const v128)));
                sum_g = f32x4_add(sum_g, f32x4_mul(w, v128_load(pg.as_ptr() as *const v128)));
                sum_b = f32x4_add(sum_b, f32x4_mul(w, v128_load(pb.as_ptr() as *const v128)));
                i += 4;
            }

            acc_r = f32x4_extract_lane::<0>(sum_r)
                + f32x4_extract_lane::<1>(sum_r)
                + f32x4_extract_lane::<2>(sum_r)
                + f32x4_extract_lane::<3>(sum_r);
            acc_g = f32x4_extract_lane::<0>(sum_g)
                + f32x4_extract_lane::<1>(sum_g)
                + f32x4_extract_lane::<2>(sum_g)
                + f32x4_extract_lane::<3>(sum_g);
            acc_b = f32x4_extract_lane::<0>(sum_b)
                + f32x4_extract_lane::<1>(sum_b)
                + f32x4_extract_lane::<2>(sum_b)
                + f32x4_extract_lane::<3>(sum_b);

            while i <= self.found {
                let p = &tree.nodes[self.indices[i] as usize];
                let dir = lut.decode(p.theta, p.phi);
                if normal.dot(-dir) > 0.02 {
                    let w = (1.0 - f32_sqrt(self.dist2[i].max(0.0)) * inv_kr).max(0.0);
                    acc_r += w * p.power[0];
                    acc_g += w * p.power[1];
                    acc_b += w * p.power[2];
                }
                i += 1;
            }
        }

        #[cfg(not(target_arch = "wasm32"))]
        {
            acc_r = 0.0;
            acc_g = 0.0;
            acc_b = 0.0;
            for i in 1..=self.found {
                let p = &tree.nodes[self.indices[i] as usize];
                let dir = lut.decode(p.theta, p.phi);
                if normal.dot(-dir) > 0.02 {
                    let w = (1.0 - f32_sqrt(self.dist2[i].max(0.0)) * inv_kr).max(0.0);
                    acc_r += w * p.power[0];
                    acc_g += w * p.power[1];
                    acc_b += w * p.power[2];
                }
            }
        }

        // Jensen's cone filter normalization constant: 1 / ((1 - 2/(3*k)) * pi * r^2)
        let norm = 1.0 / ((1.0 - 2.0 / (3.0 * cone_k)) * PI * max_d2);
        Vec3::new(acc_r * norm, acc_g * norm, acc_b * norm)
    }
}
