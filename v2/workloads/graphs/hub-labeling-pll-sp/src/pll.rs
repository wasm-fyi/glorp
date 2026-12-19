use crate::graph_gen::CsrDiGraph;
use core::arch::wasm32::*;
use smallvec::SmallVec;

pub const INF_DIST: u16 = u16::MAX / 4;

#[derive(Clone, Copy)]
pub struct HubEntry {
    pub rank: u32,
    pub dist: u16,
}

pub struct DirectedPllIndex {
    pub n: usize,
    /// L_out[u] = sorted list of (hub_rank, dist(u -> hub))
    pub l_out: Vec<SmallVec<[HubEntry; 16]>>,
    /// L_in[v] = sorted list of (hub_rank, dist(hub -> v))
    pub l_in: Vec<SmallVec<[HubEntry; 16]>>,
    pub pruned_fwd: u64,
    pub pruned_bwd: u64,
}

impl DirectedPllIndex {
    pub fn build(g: &CsrDiGraph) -> Self {
        let n = g.n;
        // Order vertices by (out_deg + 1) * (in_deg + 1) descending
        let mut order: Vec<(u64, u32)> = (0..n)
            .map(|u| {
                let od = (g.fwd_off[u + 1] - g.fwd_off[u]) as u64 + 1;
                let id = (g.bwd_off[u + 1] - g.bwd_off[u]) as u64 + 1;
                (od * id, u as u32)
            })
            .collect();
        order.sort_unstable_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));

        let mut rank_to_node = vec![0u32; n];
        let mut node_to_rank = vec![0u32; n];
        for (r, &(_, u)) in order.iter().enumerate() {
            rank_to_node[r] = u;
            node_to_rank[u as usize] = r as u32;
        }

        let mut l_out: Vec<SmallVec<[HubEntry; 16]>> = vec![SmallVec::new(); n];
        let mut l_in: Vec<SmallVec<[HubEntry; 16]>> = vec![SmallVec::new(); n];

        let mut t_fwd = vec![INF_DIST; n];
        let mut t_bwd = vec![INF_DIST; n];
        let mut dist_arr = vec![INF_DIST; n];
        let mut visited = Vec::with_capacity(n);
        let mut queue = Vec::with_capacity(n);

        let mut pruned_fwd: u64 = 0;
        let mut pruned_bwd: u64 = 0;

        for r in 0..n {
            let root = rank_to_node[r] as usize;

            // --- Forward pruned BFS from `root` (builds L_in[w] for hub `r`) ---
            for e in &l_out[root] {
                t_fwd[e.rank as usize] = e.dist;
            }
            visited.clear();
            queue.clear();

            dist_arr[root] = 0;
            visited.push(root as u32);
            queue.push(root as u32);

            let mut q_idx = 0;
            while q_idx < queue.len() {
                let u = queue[q_idx] as usize;
                q_idx += 1;
                let du = dist_arr[u];

                // Check if existing labels already cover dist(root -> u) <= du
                let mut covered = false;
                for e in &l_in[u] {
                    if t_fwd[e.rank as usize].saturating_add(e.dist) <= du {
                        covered = true;
                        break;
                    }
                }
                if covered {
                    pruned_fwd += 1;
                    continue;
                }

                l_in[u].push(HubEntry {
                    rank: r as u32,
                    dist: du,
                });

                let s = g.fwd_off[u] as usize;
                let e = g.fwd_off[u + 1] as usize;
                for &v_u32 in &g.fwd_adj[s..e] {
                    let v = v_u32 as usize;
                    if node_to_rank[v] > r as u32 && dist_arr[v] == INF_DIST {
                        dist_arr[v] = du + 1;
                        visited.push(v as u32);
                        queue.push(v as u32);
                    }
                }
            }
            for &v in &visited {
                dist_arr[v as usize] = INF_DIST;
            }
            for e in &l_out[root] {
                t_fwd[e.rank as usize] = INF_DIST;
            }

            // --- Backward pruned BFS from `root` (builds L_out[u] for hub `r`) ---
            for e in &l_in[root] {
                t_bwd[e.rank as usize] = e.dist;
            }
            visited.clear();
            queue.clear();

            dist_arr[root] = 0;
            visited.push(root as u32);
            queue.push(root as u32);

            let mut q_idx = 0;
            while q_idx < queue.len() {
                let u = queue[q_idx] as usize;
                q_idx += 1;
                let du = dist_arr[u];

                let mut covered = false;
                for e in &l_out[u] {
                    if e.dist.saturating_add(t_bwd[e.rank as usize]) <= du {
                        covered = true;
                        break;
                    }
                }
                if covered {
                    pruned_bwd += 1;
                    continue;
                }

                l_out[u].push(HubEntry {
                    rank: r as u32,
                    dist: du,
                });

                let s = g.bwd_off[u] as usize;
                let e = g.bwd_off[u + 1] as usize;
                for &p_u32 in &g.bwd_adj[s..e] {
                    let p = p_u32 as usize;
                    if node_to_rank[p] > r as u32 && dist_arr[p] == INF_DIST {
                        dist_arr[p] = du + 1;
                        visited.push(p as u32);
                        queue.push(p as u32);
                    }
                }
            }
            for &v in &visited {
                dist_arr[v as usize] = INF_DIST;
            }
            for e in &l_in[root] {
                t_bwd[e.rank as usize] = INF_DIST;
            }
        }

        Self {
            n,
            l_out,
            l_in,
            pruned_fwd,
            pruned_bwd,
        }
    }

    #[inline]
    pub fn query(&self, s: usize, t: usize) -> Option<u32> {
        if s == t {
            return Some(0);
        }
        let a = &self.l_out[s];
        let b = &self.l_in[t];
        let mut i = 0;
        let mut j = 0;
        let mut best = u32::MAX;

        while i < a.len() && j < b.len() {
            let ra = a[i].rank;
            let rb = b[j].rank;
            if ra == rb {
                let d = a[i].dist as u32 + b[j].dist as u32;
                if d < best {
                    best = d;
                }
                i += 1;
                j += 1;
            } else if ra < rb {
                i += 1;
            } else {
                j += 1;
            }
        }

        if best < INF_DIST as u32 {
            Some(best)
        } else {
            None
        }
    }

    /// SIMD128-accelerated summary checksum over packed hub label lengths & distances.
    pub fn simd_label_stats(&self) -> (u64, u32, u32) {
        let mut out_lens: Vec<i32> = self.l_out.iter().map(|v| v.len() as i32).collect();
        let mut in_lens: Vec<i32> = self.l_in.iter().map(|v| v.len() as i32).collect();
        while out_lens.len() % 4 != 0 {
            out_lens.push(0);
            in_lens.push(0);
        }

        let mut sum_vec = i32x4_splat(0);
        let mut max_vec = i32x4_splat(0);
        let mut i = 0;
        while i < out_lens.len() {
            let vo = unsafe { v128_load(out_lens.as_ptr().add(i) as *const v128) };
            let vi = unsafe { v128_load(in_lens.as_ptr().add(i) as *const v128) };
            let tot = i32x4_add(vo, vi);
            sum_vec = i32x4_add(sum_vec, tot);
            max_vec = i32x4_max(max_vec, tot);
            i += 4;
        }

        let total_entries = (i32x4_extract_lane::<0>(sum_vec)
            + i32x4_extract_lane::<1>(sum_vec)
            + i32x4_extract_lane::<2>(sum_vec)
            + i32x4_extract_lane::<3>(sum_vec)) as u64;

        let max_combined = i32x4_extract_lane::<0>(max_vec)
            .max(i32x4_extract_lane::<1>(max_vec))
            .max(i32x4_extract_lane::<2>(max_vec))
            .max(i32x4_extract_lane::<3>(max_vec)) as u32;

        let avg_x100 = ((total_entries * 100) / self.n.max(1) as u64) as u32;
        (total_entries, avg_x100, max_combined)
    }
}
