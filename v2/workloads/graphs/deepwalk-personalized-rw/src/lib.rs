use core::arch::wasm32::*;
use petgraph::graph::{DiGraph, NodeIndex};
use petgraph::visit::EdgeRef;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;

struct VoseAlias {
    targets: Vec<usize>,
    edge_ids: Vec<usize>,
    prob: Vec<f32>,
    alias: Vec<usize>,
}

impl VoseAlias {
    fn from_weighted_edges(edges: &[(usize, usize, f32)]) -> Self {
        let n = edges.len();
        if n == 0 {
            return Self {
                targets: Vec::new(),
                edge_ids: Vec::new(),
                prob: Vec::new(),
                alias: Vec::new(),
            };
        }
        let mut sum = 0.0f64;
        for &(_, _, w) in edges {
            sum += w as f64;
        }
        let inv_sum = if sum > 0.0 { 1.0 / sum } else { 1.0 };

        let mut scaled = Vec::with_capacity(n);
        let mut small = Vec::with_capacity(n);
        let mut large = Vec::with_capacity(n);
        let mut targets = Vec::with_capacity(n);
        let mut edge_ids = Vec::with_capacity(n);

        for (i, &(tgt, eid, w)) in edges.iter().enumerate() {
            targets.push(tgt);
            edge_ids.push(eid);
            let s = (w as f64 * inv_sum) * (n as f64);
            scaled.push(s);
            if s < 1.0 {
                small.push(i);
            } else {
                large.push(i);
            }
        }

        let mut prob = vec![1.0f32; n];
        let mut alias = vec![0usize; n];

        while let (Some(l), Some(g)) = (small.pop(), large.pop()) {
            prob[l] = scaled[l] as f32;
            alias[l] = g;
            scaled[g] = (scaled[g] + scaled[l]) - 1.0;
            if scaled[g] < 1.0 {
                small.push(g);
            } else {
                large.push(g);
            }
        }
        for g in large {
            prob[g] = 1.0;
            alias[g] = g;
        }
        for l in small {
            prob[l] = 1.0;
            alias[l] = l;
        }

        Self {
            targets,
            edge_ids,
            prob,
            alias,
        }
    }

    #[inline]
    fn sample(&self, rng: &mut ChaCha8Rng) -> (usize, usize) {
        let k = self.targets.len();
        let u_bits = rng.next_u64();
        let col = ((u_bits as u32) as usize) % k;
        let coin = ((u_bits >> 32) as u32) as f32 * (1.0f32 / 4294967296.0f32);
        let idx = if coin < self.prob[col] {
            col
        } else {
            self.alias[col]
        };
        (self.targets[idx], self.edge_ids[idx])
    }

    fn verify_distribution(&self, edges: &[(usize, usize, f32)], num_nodes: usize) -> bool {
        let k = self.targets.len();
        if k == 0 {
            return true;
        }
        let mut exact = vec![0.0f64; num_nodes];
        let mut eff = vec![0.0f64; num_nodes];
        let mut total = 0.0f64;
        for &(tgt, _, w) in edges {
            exact[tgt] += w as f64;
            total += w as f64;
        }
        let inv_k = 1.0 / (k as f64);
        for i in 0..k {
            let p = self.prob[i] as f64;
            eff[self.targets[i]] += p * inv_k;
            eff[self.targets[self.alias[i]]] += (1.0 - p) * inv_k;
        }
        let mut l1 = 0.0f64;
        for v in 0..num_nodes {
            l1 += ((exact[v] / total) - eff[v]).abs();
        }
        l1 < 1e-5
    }
}

fn build_weighted_digraph(num_nodes: usize, seed: u64) -> DiGraph<u32, f32> {
    let mut g = DiGraph::<u32, f32>::with_capacity(num_nodes, num_nodes * 8);
    let nodes: Vec<NodeIndex> = (0..num_nodes).map(|i| g.add_node(i as u32)).collect();
    let mut rng = ChaCha8Rng::seed_from_u64(seed);

    let clusters = 4usize;
    let csize = num_nodes / clusters;
    for u in 0..num_nodes {
        // Ensure strong connectivity via backbone directed cycle
        let nxt = (u + 1) % num_nodes;
        let w_cycle = 1.2 + ((rng.next_u32() % 40) as f32) * 0.1;
        g.add_edge(nodes[u], nodes[nxt], w_cycle);

        let cu = u / csize;
        // 5 intra-cluster weighted edges
        for _ in 0..5 {
            let offset = (rng.next_u32() as usize) % csize;
            let v = (cu * csize + offset).min(num_nodes - 1);
            if v != u {
                let w = 0.5 + ((rng.next_u32() % 100) as f32) * 0.08;
                g.add_edge(nodes[u], nodes[v], w);
            }
        }
        // 2 inter-cluster bridge edges
        for _ in 0..2 {
            let v = (rng.next_u32() as usize) % num_nodes;
            if v != u {
                let w = 0.15 + ((rng.next_u32() % 25) as f32) * 0.05;
                g.add_edge(nodes[u], nodes[v], w);
            }
        }
    }
    g
}

#[inline]
fn simd_l1_distance(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len();
    let mut acc = f32x4_splat(0.0);
    let mut i = 0;
    unsafe {
        while i + 4 <= n {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            let diff = f32x4_abs(f32x4_sub(va, vb));
            acc = f32x4_add(acc, diff);
            i += 4;
        }
    }
    let mut sum = f32x4_extract_lane::<0>(acc)
        + f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc);
    while i < n {
        sum += (a[i] - b[i]).abs();
        i += 1;
    }
    sum
}

fn exact_ppr_power_iter(
    num_nodes: usize,
    out_edges: &[Vec<(usize, usize, f32)>],
    seed_node: usize,
    alpha: f32,
) -> Vec<f32> {
    let mut pi = vec![0.0f32; num_nodes];
    pi[seed_node] = 1.0;
    let mut next_pi = vec![0.0f32; num_nodes];

    let row_sums: Vec<f32> = out_edges
        .iter()
        .map(|es| es.iter().map(|&(_, _, w)| w).sum::<f32>())
        .collect();

    for _ in 0..80 {
        next_pi.fill(0.0);
        next_pi[seed_node] += alpha;
        let stay = 1.0 - alpha;
        for u in 0..num_nodes {
            let p_u = pi[u];
            if p_u == 0.0 || row_sums[u] == 0.0 {
                continue;
            }
            let factor = (stay * p_u) / row_sums[u];
            for &(v, _, w) in &out_edges[u] {
                next_pi[v] += factor * w;
            }
        }
        let diff = simd_l1_distance(&pi, &next_pi);
        pi.copy_from_slice(&next_pi);
        if diff < 1e-6 {
            break;
        }
    }
    pi
}

fn run_graph_suite(num_nodes: usize, seed: u64, payload: &mut Vec<u8>) -> bool {
    let g = build_weighted_digraph(num_nodes, seed);
    let num_edges = g.edge_count();

    let mut out_edges: Vec<Vec<(usize, usize, f32)>> = vec![Vec::new(); num_nodes];
    for e in g.edge_references() {
        let u = e.source().index();
        let v = e.target().index();
        let eid = e.id().index();
        out_edges[u].push((v, eid, *e.weight()));
    }

    let mut tables = Vec::with_capacity(num_nodes);
    for u in 0..num_nodes {
        let t = VoseAlias::from_weighted_edges(&out_edges[u]);
        if !t.verify_distribution(&out_edges[u], num_nodes) {
            return false;
        }
        tables.push(t);
    }

    let mut rng = ChaCha8Rng::seed_from_u64(seed ^ 0xA5A5_5A5A_1234_5678);
    let mut edge_hist = vec![0u32; num_edges];
    let mut node_visits = vec![0u32; num_nodes];

    // 1. DeepWalk corpus generation: 8 epochs x num_nodes x 24 steps
    let walk_len = 24usize;
    let epochs = 8usize;
    for _ in 0..epochs {
        for start in 0..num_nodes {
            let mut cur = start;
            node_visits[cur] += 1;
            for step in 0..walk_len {
                let (nxt, eid) = tables[cur].sample(&mut rng);
                edge_hist[eid] += 1;
                node_visits[nxt] += 1;
                cur = nxt;
                if (step & 3) == 3 {
                    payload.push((cur & 0xFF) as u8);
                }
            }
        }
    }

    // 2. Personalized Random Walk with Restart (PPR) vs exact power iteration
    let ppr_seed = 0usize;
    let alpha = 0.20f32;
    let ppr_steps = 24000usize;
    let mut ppr_counts = vec![0u32; num_nodes];
    let mut cur = ppr_seed;
    for _ in 0..ppr_steps {
        ppr_counts[cur] += 1;
        let coin = (rng.next_u32() as f32) * (1.0f32 / 4294967296.0f32);
        if coin < alpha {
            cur = ppr_seed;
        } else {
            let (nxt, eid) = tables[cur].sample(&mut rng);
            edge_hist[eid] += 1;
            cur = nxt;
        }
    }

    let emp_ppr: Vec<f32> = ppr_counts
        .iter()
        .map(|&c| (c as f32) / (ppr_steps as f32))
        .collect();
    let exact_ppr = exact_ppr_power_iter(num_nodes, &out_edges, ppr_seed, alpha);
    let l1_err = simd_l1_distance(&emp_ppr, &exact_ppr);
    if l1_err > 0.12 {
        return false;
    }

    // Serialize histograms & quantized PPR vector into payload
    for &c in &edge_hist {
        payload.extend_from_slice(&c.to_le_bytes());
    }
    for &v in &node_visits {
        payload.extend_from_slice(&v.to_le_bytes());
    }
    for &p in &exact_ppr {
        let q = (p * 100000.0f32).clamp(0.0, 100000.0) as i32;
        payload.extend_from_slice(&q.to_le_bytes());
    }
    let l1_q = (l1_err * 100000.0f32).clamp(0.0, 100000.0) as i32;
    payload.extend_from_slice(&l1_q.to_le_bytes());
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut payload = Vec::with_capacity(32768);
    if !run_graph_suite(64, 0x1122_3344_5566_7788, &mut payload) {
        return 0xDEAD_0001;
    }
    if !run_graph_suite(128, 0xCAFE_BABE_DEAD_BEEF, &mut payload) {
        return 0xDEAD_0002;
    }
    xxh3_64(&payload)
}
