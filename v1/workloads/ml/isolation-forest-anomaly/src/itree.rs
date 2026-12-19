use alloc::vec::Vec;
use libm::log;
use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;

/// Euler-Mascheroni constant gamma.
const EULER_GAMMA: f64 = 0.5772156649015328606;

/// Average path length of unsuccessful search in a BST of `n` elements:
/// c(n) = 2 * H(n - 1) - 2*(n - 1)/n, with H(i) ~= ln(i) + gamma.
#[inline]
pub fn avg_bst_path_length(n: usize) -> f64 {
    if n <= 1 {
        0.0
    } else if n == 2 {
        1.0
    } else {
        let nf = n as f64;
        2.0 * (log(nf - 1.0) + EULER_GAMMA) - (2.0 * (nf - 1.0) / nf)
    }
}

#[derive(Clone, Copy)]
pub enum ITreeNode {
    Internal {
        split_attr: u16,
        split_val: f64,
        left: u32,
        right: u32,
    },
    Leaf {
        size: u32,
    },
}

pub struct ITree {
    nodes: Vec<ITreeNode>,
}

impl ITree {
    /// Builds an isolation tree on a slice of sample indices in `scratch`.
    pub fn build(
        data: &[f64],
        dims: usize,
        scratch: &mut [usize],
        max_depth: usize,
        rng: &mut ChaCha8Rng,
    ) -> Self {
        let cap = scratch.len().saturating_mul(2).max(4);
        let mut nodes = Vec::with_capacity(cap);
        build_recursive(data, dims, scratch, 0, max_depth, rng, &mut nodes);
        Self { nodes }
    }

    /// Computes path length h(x) for a single sample vector.
    pub fn path_length(&self, sample: &[f64]) -> f64 {
        let mut idx = 0usize;
        let mut depth = 0usize;
        loop {
            match self.nodes[idx] {
                ITreeNode::Leaf { size } => {
                    return (depth as f64) + avg_bst_path_length(size as usize);
                }
                ITreeNode::Internal {
                    split_attr,
                    split_val,
                    left,
                    right,
                } => {
                    depth += 1;
                    if sample[split_attr as usize] < split_val {
                        idx = left as usize;
                    } else {
                        idx = right as usize;
                    }
                }
            }
        }
    }

    pub fn node_count(&self) -> usize {
        self.nodes.len()
    }
}

#[inline]
fn next_u64_f64(rng: &mut ChaCha8Rng) -> f64 {
    // 53-bit uniform in [0, 1)
    let bits = rng.next_u64() >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

fn build_recursive(
    data: &[f64],
    dims: usize,
    indices: &mut [usize],
    depth: usize,
    max_depth: usize,
    rng: &mut ChaCha8Rng,
    nodes: &mut Vec<ITreeNode>,
) -> u32 {
    let n = indices.len();
    if depth >= max_depth || n <= 1 {
        let id = nodes.len() as u32;
        nodes.push(ITreeNode::Leaf { size: n as u32 });
        return id;
    }

    // Try up to `dims` random attributes to find one with non-zero span
    let start_attr = (rng.next_u32() as usize) % dims;
    let mut chosen_attr = start_attr;
    let mut min_v = 0.0;
    let mut max_v = 0.0;
    let mut found_split = false;

    for offset in 0..dims {
        let attr = (start_attr + offset) % dims;
        let mut lo = f64::INFINITY;
        let mut hi = f64::NEG_INFINITY;
        for &row in indices.iter() {
            let v = data[row * dims + attr];
            if v < lo {
                lo = v;
            }
            if v > hi {
                hi = v;
            }
        }
        if hi - lo > 1e-12 {
            chosen_attr = attr;
            min_v = lo;
            max_v = hi;
            found_split = true;
            break;
        }
    }

    if !found_split {
        let id = nodes.len() as u32;
        nodes.push(ITreeNode::Leaf { size: n as u32 });
        return id;
    }

    let split_val = min_v + next_u64_f64(rng) * (max_v - min_v);

    // In-place Hoare-style partition around split_val
    let mut left_end = 0usize;
    let mut i = 0usize;
    while i < n {
        let row = indices[i];
        if data[row * dims + chosen_attr] < split_val {
            indices.swap(i, left_end);
            left_end += 1;
        }
        i += 1;
    }

    // Guard against numerical boundary where split_val == min_v or all go right
    if left_end == 0 || left_end == n {
        let id = nodes.len() as u32;
        nodes.push(ITreeNode::Leaf { size: n as u32 });
        return id;
    }

    let node_id = nodes.len() as u32;
    nodes.push(ITreeNode::Leaf { size: 0 }); // placeholder

    let (left_slice, right_slice) = indices.split_at_mut(left_end);
    let left_id = build_recursive(data, dims, left_slice, depth + 1, max_depth, rng, nodes);
    let right_id = build_recursive(data, dims, right_slice, depth + 1, max_depth, rng, nodes);

    nodes[node_id as usize] = ITreeNode::Internal {
        split_attr: chosen_attr as u16,
        split_val,
        left: left_id,
        right: right_id,
    };
    node_id
}
