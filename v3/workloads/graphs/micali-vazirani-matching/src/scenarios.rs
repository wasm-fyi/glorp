// Procedural General Graph Corpus built with `petgraph::UnGraph`
// Specifically designed to stress-test Micali-Vazirani phase synchronization,
// nested odd-cycle blossoms, odd-odd matched bridges, and DDFS backtracking.

use crate::graph::CsrGraph;
use petgraph::graph::UnGraph;

struct SplitMix64(u64);

impl SplitMix64 {
    fn new(seed: u64) -> Self {
        Self(seed)
    }
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }
    fn next_usize(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

fn make_graph(n: usize) -> UnGraph<u32, ()> {
    let mut g = UnGraph::with_capacity(n, n * 4);
    for i in 0..n {
        g.add_node(i as u32);
    }
    g
}

fn add_e(g: &mut UnGraph<u32, ()>, u: usize, v: usize) {
    if u != v {
        g.add_edge(
            petgraph::graph::NodeIndex::new(u),
            petgraph::graph::NodeIndex::new(v),
            (),
        );
    }
}

/// 1. Nested Odd-Cycle Blossom Tower: concentric 5-cycles, 7-cycles, and 9-cycles
///    interlinked with odd bridges and pendant paths (forces multi-level petals!).
pub fn build_nested_blossom_tower() -> CsrGraph {
    let rings = 24;
    let per_ring = 9;
    let n = rings * per_ring + 24;
    let mut g = make_graph(n);

    for r in 0..rings {
        let base = r * per_ring;
        // 9-cycle + internal 5-cycle chords creating nested odd blossoms
        for i in 0..per_ring {
            add_e(&mut g, base + i, base + (i + 1) % per_ring);
        }
        add_e(&mut g, base, base + 4);
        add_e(&mut g, base + 2, base + 7);
        add_e(&mut g, base + 5, base + 8);

        if r + 1 < rings {
            let nxt = (r + 1) * per_ring;
            add_e(&mut g, base + 1, nxt);
            add_e(&mut g, base + 4, nxt + 3);
            add_e(&mut g, base + 7, nxt + 6);
        }
        // Attach pendant vertex to create free vertices feeding into the blossoms
        let pend = rings * per_ring + r;
        add_e(&mut g, pend, base + (r % per_ring));
        if r % 3 == 0 {
            add_e(&mut g, pend, base + ((r + 4) % per_ring));
        }
    }

    CsrGraph::from_petgraph(&g)
}

/// 2. Generalized Petersen & Flower Snark Composite (classic cubic non-bipartite graphs)
pub fn build_generalized_petersen_cluster() -> CsrGraph {
    let mut rng = SplitMix64::new(0x504554455253454e);
    let blocks = 8;
    let m = 21; // odd ring -> rich odd cycles
    let block_n = 2 * m;
    let n = blocks * block_n;
    let mut g = make_graph(n);

    let steps = [2usize, 3, 4, 5, 6, 7, 8, 9];
    for b in 0..blocks {
        let off = b * block_n;
        let k = steps[b];
        for i in 0..m {
            // Outer ring
            add_e(&mut g, off + i, off + (i + 1) % m);
            // Spokes
            add_e(&mut g, off + i, off + m + i);
            // Inner star
            add_e(&mut g, off + m + i, off + m + (i + k) % m);
        }
        // Link consecutive Petersen blocks with odd-distance cross-bridges
        if b + 1 < blocks {
            let nxt = (b + 1) * block_n;
            for _ in 0..5 {
                let u = off + rng.next_usize(block_n);
                let v = nxt + rng.next_usize(block_n);
                add_e(&mut g, u, v);
            }
        }
    }

    CsrGraph::from_petgraph(&g)
}

/// 3. Sparse Non-Bipartite Erdos-Renyi Random Graphs (low avg degree ~4.2 where
///    long alternating paths and multi-phase blossoms dominate runtime)
pub fn build_sparse_erdos_renyi(n: usize, edges: usize, seed: u64) -> CsrGraph {
    let mut rng = SplitMix64::new(seed);
    let mut g = make_graph(n);

    // Seed with several triangles and pentagons to ensure strong non-bipartiteness
    let mut v = 0usize;
    while v + 5 <= n {
        add_e(&mut g, v, v + 1);
        add_e(&mut g, v + 1, v + 2);
        add_e(&mut g, v + 2, v);
        add_e(&mut g, v + 2, v + 3);
        add_e(&mut g, v + 3, v + 4);
        add_e(&mut g, v + 4, v + 1);
        v += 5;
    }

    for _ in 0..edges {
        let a = rng.next_usize(n);
        let b = rng.next_usize(n);
        add_e(&mut g, a, b);
    }

    CsrGraph::from_petgraph(&g)
}

/// 4. Triangular-Lattice Defect Mesh (24 x 24 = 576 vertices with random vacancies
///    and long-range shortcut chords creating dense overlapping odd triangles)
pub fn build_triangular_defect_mesh() -> CsrGraph {
    let side = 24;
    let n = side * side;
    let mut rng = SplitMix64::new(0x7472696d65736821);
    let mut g = make_graph(n);

    for y in 0..side {
        for x in 0..side {
            let u = y * side + x;
            // Drop ~12% of edges deterministically to form irregular defects
            if x + 1 < side && (rng.next_u64() % 100) >= 12 {
                add_e(&mut g, u, u + 1);
            }
            if y + 1 < side && (rng.next_u64() % 100) >= 12 {
                add_e(&mut g, u, u + side);
            }
            // Diagonal edge creates triangles (non-bipartite!)
            if x + 1 < side && y + 1 < side && (rng.next_u64() % 100) >= 35 {
                add_e(&mut g, u, u + side + 1);
            }
        }
    }

    // Add 180 long-range chords across the lattice
    for _ in 0..180 {
        let a = rng.next_usize(n);
        let b = rng.next_usize(n);
        add_e(&mut g, a, b);
    }

    CsrGraph::from_petgraph(&g)
}

/// 5. Large Scale-Free / Barabasi-Albert General Graph (N = 768)
pub fn build_scale_free_general(n: usize, seed: u64) -> CsrGraph {
    let mut rng = SplitMix64::new(seed);
    let mut g = make_graph(n);
    let mut endpoints: Vec<usize> = Vec::with_capacity(n * 8);

    // Initial 5-clique core
    for i in 0..5 {
        for j in (i + 1)..5 {
            add_e(&mut g, i, j);
            endpoints.push(i);
            endpoints.push(j);
        }
    }

    for v in 5..n {
        let m_links = if v % 4 == 0 { 2 } else { 3 };
        for _ in 0..m_links {
            let target = endpoints[rng.next_usize(endpoints.len())];
            if target != v {
                add_e(&mut g, v, target);
                endpoints.push(v);
                endpoints.push(target);
            }
        }
    }

    CsrGraph::from_petgraph(&g)
}
