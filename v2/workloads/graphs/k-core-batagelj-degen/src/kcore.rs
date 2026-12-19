use core::arch::wasm32::*;
use petgraph::graph::{NodeIndex, UnGraph};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

pub struct CoreResult {
    pub core: Vec<u32>,
    pub degeneracy: u32,
    pub simd_core_sum: u64,
}

fn add_edge_unique(adj: &mut [Vec<u32>], ug: &mut UnGraph<(), ()>, u: usize, v: usize) {
    if u != v && !adj[u].contains(&(v as u32)) {
        adj[u].push(v as u32);
        adj[v].push(u as u32);
        ug.add_edge(NodeIndex::new(u), NodeIndex::new(v), ());
    }
}

/// Preferential-attachment graph with a planted dense K_12 core.
pub fn gen_ba_with_planted_core(n: usize, clique_k: usize, seed: u64) -> Vec<Vec<u32>> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 5);
    for _ in 0..n {
        ug.add_node(());
    }
    let mut adj = vec![Vec::new(); n];
    let mut pool = Vec::with_capacity(n * 10);

    // Planted K_{clique_k} core on 0..clique_k
    for i in 0..clique_k {
        for j in (i + 1)..clique_k {
            add_edge_unique(&mut adj, &mut ug, i, j);
            pool.push(i);
            pool.push(j);
        }
    }

    for u in clique_k..n {
        let mut added = 0;
        let mut tries = 0;
        while added < 3 && tries < 24 {
            tries += 1;
            let v = pool[(rng.next_u32() as usize) % pool.len()];
            if v != u && !adj[u].contains(&(v as u32)) {
                add_edge_unique(&mut adj, &mut ug, u, v);
                pool.push(u);
                pool.push(v);
                added += 1;
            }
        }
    }

    let _ = ug.edge_count();
    for list in &mut adj {
        list.sort_unstable();
    }
    adj
}

/// Multi-shell nested onion graph with planted k-cores at shells 2, 5, 9, 13.
pub fn gen_onion_shells(seed: u64) -> Vec<Vec<u32>> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let shell_sizes = [160usize, 120, 80, 40];
    let shell_degs = [2usize, 5, 9, 14];
    let n: usize = shell_sizes.iter().sum();

    let mut ug = UnGraph::<(), ()>::with_capacity(n, n * 8);
    for _ in 0..n {
        ug.add_node(());
    }
    let mut adj = vec![Vec::new(); n];

    let mut offset = 0usize;
    for (&sz, &deg) in shell_sizes.iter().zip(shell_degs.iter()) {
        for i in 0..sz {
            let u = offset + i;
            for step in 1..=(deg / 2 + 1) {
                let v = offset + ((i + step) % sz);
                add_edge_unique(&mut adj, &mut ug, u, v);
            }
        }
        if offset > 0 {
            // Sparse links down to previous outer shell
            for i in 0..sz {
                let u = offset + i;
                let v = (rng.next_u32() as usize) % offset;
                add_edge_unique(&mut adj, &mut ug, u, v);
            }
        }
        offset += sz;
    }

    let _ = ug.edge_count();
    for list in &mut adj {
        list.sort_unstable();
    }
    adj
}

/// Batagelj-Zaversnik (2003) O(V + E) core decomposition using degree-bucket sorting
/// and in-place position-swap peeling.
pub fn batagelj_zaversnik_kcore(adj: &[Vec<u32>]) -> Option<CoreResult> {
    let n = adj.len();
    let mut deg: Vec<u32> = adj.iter().map(|a| a.len() as u32).collect();
    let max_deg = deg.iter().copied().max().unwrap_or(0) as usize;

    let mut bin = vec![0usize; max_deg + 1];
    for &d in &deg {
        bin[d as usize] += 1;
    }

    let mut start = 0usize;
    for b in &mut bin {
        let num = *b;
        *b = start;
        start += num;
    }

    let mut pos = vec![0usize; n];
    let mut vert = vec![0usize; n];
    for v in 0..n {
        let d = deg[v] as usize;
        pos[v] = bin[d];
        vert[pos[v]] = v;
        bin[d] += 1;
    }
    for d in (1..=max_deg).rev() {
        bin[d] = bin[d - 1];
    }
    bin[0] = 0;

    for i in 0..n {
        let v = vert[i];
        let dv = deg[v];
        for &u_u32 in &adj[v] {
            let u = u_u32 as usize;
            let du = deg[u];
            if du > dv {
                let pu = pos[u];
                let pw = bin[du as usize];
                let w = vert[pw];
                if u != w {
                    vert[pu] = w;
                    vert[pw] = u;
                    pos[u] = pw;
                    pos[w] = pu;
                }
                bin[du as usize] += 1;
                deg[u] -= 1;
            }
        }
    }

    // Verify k-core invariant: every vertex v has at least core[v] neighbors with core[u] >= core[v]
    for v in 0..n {
        let cv = deg[v];
        let support = adj[v].iter().filter(|&&u| deg[u as usize] >= cv).count() as u32;
        if support < cv {
            return None;
        }
    }

    let degeneracy = deg.iter().copied().max().unwrap_or(0);

    // SIMD128 4-lane sum of core numbers
    let mut padded: Vec<i32> = deg.iter().map(|&c| c as i32).collect();
    while padded.len() % 4 != 0 {
        padded.push(0);
    }
    let mut acc = i32x4_splat(0);
    let mut idx = 0;
    while idx < padded.len() {
        let v = unsafe { v128_load(padded.as_ptr().add(idx) as *const v128) };
        acc = i32x4_add(acc, v);
        idx += 4;
    }
    let simd_core_sum = (i32x4_extract_lane::<0>(acc)
        + i32x4_extract_lane::<1>(acc)
        + i32x4_extract_lane::<2>(acc)
        + i32x4_extract_lane::<3>(acc)) as u64;

    Some(CoreResult {
        core: deg,
        degeneracy,
        simd_core_sum,
    })
}
