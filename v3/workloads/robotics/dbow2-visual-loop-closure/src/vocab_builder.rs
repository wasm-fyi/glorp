use crate::orb_sim::{hamming256, OrbDesc};
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};

pub const BRANCH_K: usize = 10;
pub const TREE_DEPTH: usize = 3; // 1 + 10 + 100 + 1000 = 1111 nodes

pub struct VocabNode {
    pub id: usize,
    pub word_id: i32,
    pub idf: f64,
    pub centroid: OrbDesc,
    pub children: Vec<usize>,
}

fn majority_centroid(samples: &[&OrbDesc]) -> OrbDesc {
    if samples.is_empty() {
        return [0; 4];
    }
    let thresh = samples.len() / 2;
    let mut c = [0u64; 4];
    for w in 0..4 {
        let mut word = 0u64;
        for b in 0..64 {
            let mask = 1u64 << b;
            let mut ones = 0usize;
            for s in samples {
                if (s[w] & mask) != 0 {
                    ones += 1;
                }
            }
            if ones > thresh {
                word |= mask;
            }
        }
        c[w] = word;
    }
    c
}

fn kmedians_cluster(samples: &[&OrbDesc], k: usize, rng: &mut ChaCha8Rng) -> Vec<(OrbDesc, Vec<usize>)> {
    if samples.is_empty() {
        return Vec::new();
    }
    let actual_k = k.min(samples.len());
    let mut centers: Vec<OrbDesc> = Vec::with_capacity(actual_k);
    centers.push(*samples[(rng.next_u32() as usize) % samples.len()]);

    // Farthest-first Hamming initialization (k-means++ style)
    let mut min_dists = vec![u32::MAX; samples.len()];
    while centers.len() < actual_k {
        let last = centers.last().unwrap();
        let mut best_idx = 0;
        let mut best_d = 0;
        for (i, s) in samples.iter().enumerate() {
            let d = hamming256(s, last);
            if d < min_dists[i] {
                min_dists[i] = d;
            }
            if min_dists[i] > best_d {
                best_d = min_dists[i];
                best_idx = i;
            }
        }
        centers.push(*samples[best_idx]);
    }

    let mut assign = vec![0usize; samples.len()];
    for _iter in 0..5 {
        let mut buckets: Vec<Vec<&OrbDesc>> = vec![Vec::new(); actual_k];
        for (i, s) in samples.iter().enumerate() {
            let mut best_c = 0;
            let mut best_d = u32::MAX;
            for (c_idx, c) in centers.iter().enumerate() {
                let d = hamming256(s, c);
                if d < best_d {
                    best_d = d;
                    best_c = c_idx;
                }
            }
            assign[i] = best_c;
            buckets[best_c].push(*s);
        }
        for (c_idx, bucket) in buckets.iter().enumerate() {
            if !bucket.is_empty() {
                centers[c_idx] = majority_centroid(bucket);
            }
        }
    }

    let mut groups: Vec<Vec<usize>> = vec![Vec::new(); actual_k];
    for (i, &c_idx) in assign.iter().enumerate() {
        groups[c_idx].push(i);
    }
    centers.into_iter().zip(groups).collect()
}

pub fn build_vocab_tree(training: &[OrbDesc], seed: u64) -> Vec<VocabNode> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut nodes = Vec::with_capacity(1120);
    let all_refs: Vec<&OrbDesc> = training.iter().collect();
    let root_c = majority_centroid(&all_refs);
    nodes.push(VocabNode {
        id: 0,
        word_id: -1,
        idf: 1.0,
        centroid: root_c,
        children: Vec::new(),
    });

    struct BuildTask {
        node_id: usize,
        depth: usize,
        indices: Vec<usize>,
    }

    let mut stack = vec![BuildTask {
        node_id: 0,
        depth: 0,
        indices: (0..training.len()).collect(),
    }];

    let mut next_word_id = 0i32;

    while let Some(task) = stack.pop() {
        if task.depth >= TREE_DEPTH || task.indices.len() <= 2 {
            nodes[task.node_id].word_id = next_word_id;
            next_word_id += 1;
            continue;
        }
        let sub_samples: Vec<&OrbDesc> = task.indices.iter().map(|&idx| &training[idx]).collect();
        let clusters = kmedians_cluster(&sub_samples, BRANCH_K, &mut rng);

        for (c_desc, local_idxs) in clusters {
            let cid = nodes.len();
            let is_leaf = task.depth + 1 >= TREE_DEPTH || local_idxs.len() <= 1;
            let wid = if is_leaf {
                let w = next_word_id;
                next_word_id += 1;
                w
            } else {
                -1
            };
            nodes.push(VocabNode {
                id: cid,
                word_id: wid,
                idf: 1.0,
                centroid: c_desc,
                children: Vec::new(),
            });
            nodes[task.node_id].children.push(cid);

            if !is_leaf {
                let global_idxs: Vec<usize> = local_idxs.into_iter().map(|li| task.indices[li]).collect();
                stack.push(BuildTask {
                    node_id: cid,
                    depth: task.depth + 1,
                    indices: global_idxs,
                });
            }
        }
    }

    // Pad unused word_id up to NUM_WORDS if sparse leaves occurred
    let total_words = next_word_id.max(1) as usize;
    let _ = total_words;
    nodes
}
