use rand::Rng;
use rand_chacha::ChaCha8Rng;
use smallvec::SmallVec;

use crate::mem64::{self, DIM};
use crate::simd_dist::{dot_relaxed, sqdist_relaxed};

pub const K_LEAF: usize = 24;

pub struct AnnoyForest {
    pub roots: Vec<i64>,
    pub leaf_count: usize,
    pub split_count: usize,
}

impl AnnoyForest {
    pub fn build(
        vectors: &[[f32; DIM]],
        num_trees: usize,
        rng: &mut ChaCha8Rng,
    ) -> Self {
        let mut forest = Self {
            roots: Vec::with_capacity(num_trees),
            leaf_count: 0,
            split_count: 0,
        };
        let all_ids: Vec<u32> = (0..vectors.len() as u32).collect();
        for _t in 0..num_trees {
            let mut ids = all_ids.clone();
            let root = forest.build_node(vectors, &mut ids, rng);
            forest.roots.push(root);
        }
        forest
    }

    fn two_means_hyperplane(
        vectors: &[[f32; DIM]],
        ids: &[u32],
        rng: &mut ChaCha8Rng,
    ) -> ([f32; DIM], f32, bool) {
        let n = ids.len();
        let i0 = rng.gen_range(0..n);
        let mut i1 = rng.gen_range(0..n - 1);
        if i1 >= i0 {
            i1 += 1;
        }
        let mut p0 = vectors[ids[i0] as usize];
        let mut p1 = vectors[ids[i1] as usize];

        let mut c0_cnt = 1.0f32;
        let mut c1_cnt = 1.0f32;

        // Annoy-style balanced online 2-means refinement
        let iters = n.min(96);
        for _ in 0..iters {
            let pick = ids[rng.gen_range(0..n)];
            let v = &vectors[pick as usize];
            let d0 = sqdist_relaxed(v, &p0);
            let d1 = sqdist_relaxed(v, &p1);
            if d0 <= d1 {
                let next_cnt = c0_cnt + 1.0;
                let alpha = 1.0 / next_cnt;
                let keep = c0_cnt * alpha;
                for d in 0..DIM {
                    p0[d] = p0[d] * keep + v[d] * alpha;
                }
                c0_cnt = next_cnt;
            } else {
                let next_cnt = c1_cnt + 1.0;
                let alpha = 1.0 / next_cnt;
                let keep = c1_cnt * alpha;
                for d in 0..DIM {
                    p1[d] = p1[d] * keep + v[d] * alpha;
                }
                c1_cnt = next_cnt;
            }
        }

        let mut normal = [0.0f32; DIM];
        let mut norm_sq = 0.0f32;
        for d in 0..DIM {
            let diff = p1[d] - p0[d];
            normal[d] = diff;
            norm_sq += diff * diff;
        }
        if norm_sq < 1e-10 {
            return (normal, 0.0, false);
        }
        let inv = 1.0 / norm_sq.sqrt();
        let mut mid_dot = 0.0f32;
        for d in 0..DIM {
            normal[d] *= inv;
            mid_dot += normal[d] * 0.5 * (p0[d] + p1[d]);
        }
        (normal, -mid_dot, true)
    }

    fn build_node(
        &mut self,
        vectors: &[[f32; DIM]],
        ids: &mut [u32],
        rng: &mut ChaCha8Rng,
    ) -> i64 {
        let node_id = mem64::alloc_node();
        if ids.len() <= K_LEAF {
            mem64::set_leaf_node(node_id, ids);
            self.leaf_count += 1;
            return node_id;
        }

        let (normal, mut bias, ok) = Self::two_means_hyperplane(vectors, ids, rng);
        if !ok {
            // Degenerate identical points fallback -> leaf
            mem64::set_leaf_node(node_id, ids);
            self.leaf_count += 1;
            return node_id;
        }

        // Partition items in-place by hyperplane side
        let mut left_items: SmallVec<[u32; 32]> = SmallVec::with_capacity(ids.len() / 2 + 4);
        let mut right_items: SmallVec<[u32; 32]> = SmallVec::with_capacity(ids.len() / 2 + 4);

        for &id in ids.iter() {
            let margin = dot_relaxed(&normal, &vectors[id as usize]) + bias;
            if margin <= 0.0 {
                left_items.push(id);
            } else {
                right_items.push(id);
            }
        }

        // If heavily imbalanced (< 10% on one side), split at median projection
        let min_side = (ids.len() / 10).max(1);
        if left_items.len() < min_side || right_items.len() < min_side {
            let mut projs: Vec<(f32, u32)> = ids
                .iter()
                .map(|&id| (dot_relaxed(&normal, &vectors[id as usize]), id))
                .collect();
            let mid = projs.len() / 2;
            projs.select_nth_unstable_by(mid, |a, b| a.0.total_cmp(&b.0));
            bias = -projs[mid].0;
            left_items.clear();
            right_items.clear();
            for (i, &(_, id)) in projs.iter().enumerate() {
                if i < mid {
                    left_items.push(id);
                } else {
                    right_items.push(id);
                }
            }
        }

        let n_left = left_items.len();
        ids[..n_left].copy_from_slice(&left_items);
        ids[n_left..].copy_from_slice(&right_items);
        let (left_slice, right_slice) = ids.split_at_mut(n_left);

        let hp_slot = mem64::alloc_hp_slot(&normal);
        self.split_count += 1;

        let left_child = self.build_node(vectors, left_slice, rng);
        let right_child = self.build_node(vectors, right_slice, rng);
        mem64::set_split_node(node_id, left_child, right_child, hp_slot, bias);
        node_id
    }
}
