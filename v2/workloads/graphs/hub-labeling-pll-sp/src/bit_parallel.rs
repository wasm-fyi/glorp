use crate::pll::{HubEntry, INF_DIST};
use smallvec::SmallVec;

/// Akiba-Iwata-Yoshida Bit-Parallel Pruned Landmark Labeling (undirected).
/// Packs 1 super-hub root + up to 64 of its neighbors into `(bp_dist, bp_s0, bp_s1)`
/// bit-parallel masks for O(1) 64-landmark distance resolution before running PLL.
pub struct BitParallelPll {
    pub n: usize,
    pub bp_dist: Vec<u8>,
    pub bp_s0: Vec<u64>,
    pub bp_s1: Vec<u64>,
    pub labels: Vec<SmallVec<[HubEntry; 16]>>,
}

impl BitParallelPll {
    pub fn build(adj: &[Vec<u32>]) -> Self {
        let n = adj.len();
        let mut order: Vec<(usize, u32)> = (0..n).map(|u| (adj[u].len(), u as u32)).collect();
        order.sort_unstable_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));

        let mut node_to_rank = vec![0u32; n];
        for (r, &(_, u)) in order.iter().enumerate() {
            node_to_rank[u as usize] = r as u32;
        }

        let mut bp_dist = vec![u8::MAX; n];
        let mut bp_s0 = vec![0u64; n];
        let mut bp_s1 = vec![0u64; n];
        let mut used = vec![false; n];
        let mut dist = vec![INF_DIST; n];
        let mut queue = Vec::with_capacity(n);

        if n > 0 {
            let root0 = order[0].1 as usize;
            used[root0] = true;
            dist[root0] = 0;
            queue.push(root0 as u32);
            for (idx, &nb) in adj[root0].iter().take(64).enumerate() {
                let v = nb as usize;
                used[v] = true;
                bp_s0[v] |= 1u64 << idx;
            }

            let mut qi = 0;
            while qi < queue.len() {
                let u = queue[qi] as usize;
                qi += 1;
                let du = dist[u];
                bp_dist[u] = du.min(250) as u8;
                for &v_u32 in &adj[u] {
                    let v = v_u32 as usize;
                    if dist[v] == INF_DIST {
                        dist[v] = du + 1;
                        queue.push(v as u32);
                    }
                }
            }

            // Propagate S0/S1 strictly layer by layer:
            // First horizontal S0 -> S1 within layer d, then S0/S1 downward to layer d+1.
            let mut layer_start = 0;
            while layer_start < queue.len() {
                let d = dist[queue[layer_start] as usize];
                let mut layer_end = layer_start;
                while layer_end < queue.len() && dist[queue[layer_end] as usize] == d {
                    layer_end += 1;
                }
                for &u_u32 in &queue[layer_start..layer_end] {
                    let u = u_u32 as usize;
                    for &v_u32 in &adj[u] {
                        let v = v_u32 as usize;
                        if dist[v] == d {
                            bp_s1[v] |= bp_s0[u];
                        }
                    }
                }
                for &u_u32 in &queue[layer_start..layer_end] {
                    let u = u_u32 as usize;
                    for &v_u32 in &adj[u] {
                        let v = v_u32 as usize;
                        if dist[v] == d + 1 {
                            bp_s0[v] |= bp_s0[u];
                            bp_s1[v] |= bp_s1[u];
                        }
                    }
                }
                layer_start = layer_end;
            }
            dist.fill(INF_DIST);
        }

        let mut labels: Vec<SmallVec<[HubEntry; 16]>> = vec![SmallVec::new(); n];
        let mut t_arr = vec![INF_DIST; n];
        let mut q2 = Vec::with_capacity(n);
        let mut vis2 = Vec::with_capacity(n);

        for r in 0..n {
            let root = order[r].1 as usize;
            if used[root] {
                continue;
            }
            for e in &labels[root] {
                t_arr[e.rank as usize] = e.dist;
            }

            q2.clear();
            vis2.clear();
            dist[root] = 0;
            q2.push(root as u32);
            vis2.push(root as u32);

            let mut idx = 0;
            while idx < q2.len() {
                let u = q2[idx] as usize;
                idx += 1;
                let du = dist[u];

                let mut d_est = Self::bp_query(&bp_dist, &bp_s0, &bp_s1, root, u);
                for e in &labels[u] {
                    let cand = t_arr[e.rank as usize].saturating_add(e.dist);
                    if cand < d_est {
                        d_est = cand;
                    }
                }
                if d_est <= du {
                    continue;
                }

                labels[u].push(HubEntry {
                    rank: r as u32,
                    dist: du,
                });

                for &v_u32 in &adj[u] {
                    let v = v_u32 as usize;
                    if !used[v] && node_to_rank[v] > r as u32 && dist[v] == INF_DIST {
                        dist[v] = du + 1;
                        q2.push(v as u32);
                        vis2.push(v as u32);
                    }
                }
            }

            for &v in &vis2 {
                dist[v as usize] = INF_DIST;
            }
            for e in &labels[root] {
                t_arr[e.rank as usize] = INF_DIST;
            }
        }

        Self {
            n,
            bp_dist,
            bp_s0,
            bp_s1,
            labels,
        }
    }

    #[inline]
    fn bp_query(bp_dist: &[u8], bp_s0: &[u64], bp_s1: &[u64], s: usize, t: usize) -> u16 {
        let ds = bp_dist[s];
        let dt = bp_dist[t];
        if ds == u8::MAX || dt == u8::MAX {
            return INF_DIST;
        }
        let d = ds as u16 + dt as u16;
        if (bp_s0[s] & bp_s0[t]) != 0 {
            return d.saturating_sub(2);
        }
        if ((bp_s0[s] & bp_s1[t]) | (bp_s1[s] & bp_s0[t])) != 0 {
            return d.saturating_sub(1);
        }
        d
    }

    #[inline]
    pub fn query(&self, s: usize, t: usize) -> Option<u32> {
        if s == t {
            return Some(0);
        }
        let mut best = Self::bp_query(&self.bp_dist, &self.bp_s0, &self.bp_s1, s, t) as u32;
        let a = &self.labels[s];
        let b = &self.labels[t];
        let mut i = 0;
        let mut j = 0;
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
}
