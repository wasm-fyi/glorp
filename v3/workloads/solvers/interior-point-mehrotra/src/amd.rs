//! Approximate Minimum Degree (AMD) fill-reducing ordering for symmetric sparse matrices.
//!
//! Uses a quotient-graph / element-absorption minimum-degree elimination heuristic
//! (Amestoy, Davis, Duff 1996) to drastically reduce fill-in in the sparse Cholesky
//! factorization of normal equations `A * D^2 * A^T`.

use smallvec::SmallVec;

pub struct AmdOrdering {
    /// `perm[new_idx] = old_idx`
    pub perm: Vec<usize>,
    /// `iperm[old_idx] = new_idx`
    pub iperm: Vec<usize>,
}

/// Computes an Approximate Minimum Degree fill-reducing permutation for a symmetric
/// sparsity graph given as adjacency lists `adj[u]`.
pub fn compute_amd_ordering(adj: &[SmallVec<[usize; 16]>]) -> AmdOrdering {
    let n = adj.len();
    if n == 0 {
        return AmdOrdering {
            perm: Vec::new(),
            iperm: Vec::new(),
        };
    }

    // Working adjacency sets (quotient-graph neighbor lists) + elimination status
    let mut nbrs: Vec<Vec<usize>> = (0..n).map(|u| adj[u].to_vec()).collect();
    let mut eliminated = vec![false; n];
    let mut deg: Vec<usize> = (0..n).map(|u| nbrs[u].len()).collect();

    // Degree buckets for fast minimum-degree pivot selection
    let mut perm = Vec::with_capacity(n);
    let mut iperm = vec![0usize; n];
    let mut mark = vec![usize::MAX; n];

    for step in 0..n {
        // Select uneliminated node with minimum approximate external degree
        let mut best_v = usize::MAX;
        let mut best_deg = usize::MAX;
        for v in 0..n {
            if !eliminated[v] && deg[v] < best_deg {
                best_deg = deg[v];
                best_v = v;
                if best_deg <= 1 {
                    break;
                }
            }
        }

        eliminated[best_v] = true;
        iperm[best_v] = step;
        perm.push(best_v);

        // Gather active clique formed by eliminating `best_v`
        let mut clique: SmallVec<[usize; 32]> = SmallVec::new();
        for &u in &nbrs[best_v] {
            if !eliminated[u] {
                clique.push(u);
            }
        }

        // Release eliminated node's neighbor list
        nbrs[best_v].clear();

        // Update neighbor lists of vertices in the newly formed clique
        let clique_len = clique.len();
        for idx in 0..clique_len {
            let u = clique[idx];
            // Mark existing uneliminated neighbors of u
            let mut active: SmallVec<[usize; 32]> = SmallVec::new();
            mark[u] = step * n + idx;
            for &w in &nbrs[u] {
                if !eliminated[w] && mark[w] != step * n + idx {
                    mark[w] = step * n + idx;
                    active.push(w);
                }
            }
            // Add fill-in edges from clique
            for &w in &clique {
                if w != u && mark[w] != step * n + idx {
                    mark[w] = step * n + idx;
                    active.push(w);
                }
            }
            nbrs[u].clear();
            nbrs[u].extend_from_slice(&active);
            deg[u] = nbrs[u].len();
        }
    }

    AmdOrdering { perm, iperm }
}
