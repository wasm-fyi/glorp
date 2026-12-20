use alloc::vec::Vec;
use libm::{ceil, log2, pow};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

use crate::itree::{avg_bst_path_length, ITree};

pub struct IsolationForest {
    trees: Vec<ITree>,
    subsample_size: usize,
    dims: usize,
}

impl IsolationForest {
    pub fn fit(
        data: &[f64],
        num_samples: usize,
        dims: usize,
        num_trees: usize,
        subsample_size: usize,
        seed: u64,
    ) -> Self {
        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let psi = subsample_size.min(num_samples).max(2);
        let max_depth = (ceil(log2(psi as f64)) as usize).max(1);

        let mut perm: Vec<usize> = (0..num_samples).collect();
        let mut scratch: Vec<usize> = Vec::with_capacity(psi);
        let mut trees = Vec::with_capacity(num_trees);

        for _ in 0..num_trees {
            // Partial Fisher-Yates shuffle to draw `psi` unique samples without replacement
            for i in 0..psi {
                let j = i + ((rng.next_u32() as usize) % (num_samples - i));
                perm.swap(i, j);
            }
            scratch.clear();
            scratch.extend_from_slice(&perm[..psi]);
            trees.push(ITree::build(data, dims, &mut scratch, max_depth, &mut rng));
        }

        Self {
            trees,
            subsample_size: psi,
            dims,
        }
    }

    /// Computes anomaly score s(x, psi) = 2^(-E[h(x)] / c(psi)) in (0, 1).
    pub fn anomaly_score(&self, sample: &[f64]) -> f64 {
        let mut total_path = 0.0;
        for tree in &self.trees {
            total_path += tree.path_length(sample);
        }
        let mean_path = total_path / (self.trees.len() as f64);
        let c_psi = avg_bst_path_length(self.subsample_size);
        if c_psi <= 0.0 {
            return 0.5;
        }
        pow(2.0, -mean_path / c_psi)
    }

    pub fn score_batch(&self, data: &[f64], num_samples: usize) -> Vec<f64> {
        let mut scores = Vec::with_capacity(num_samples);
        for i in 0..num_samples {
            let start = i * self.dims;
            scores.push(self.anomaly_score(&data[start..start + self.dims]));
        }
        scores
    }

    pub fn total_nodes(&self) -> usize {
        let mut total = 0;
        for t in &self.trees {
            total += t.node_count();
        }
        total
    }
}
