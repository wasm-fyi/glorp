// Graph representation built with petgraph::UnGraph and compiled into a compact
// CSR adjacency structure with edge IDs for O(1) edge-scanned tracking.

use fixedbitset::FixedBitSet;
use petgraph::graph::UnGraph;
use petgraph::visit::EdgeRef;

#[derive(Clone)]
pub struct CsrGraph {
    pub n: usize,
    pub m: usize,
    pub offsets: Vec<usize>,
    pub neighbors: Vec<usize>,
    pub edge_ids: Vec<usize>,
    pub degrees: Vec<i32>,
}

impl CsrGraph {
    /// Lower a `petgraph::UnGraph` into a deduplicated, self-loop-free CSR graph.
    pub fn from_petgraph(g: &UnGraph<u32, ()>) -> Self {
        let n = g.node_count();
        let mut raw_edges: Vec<(usize, usize)> = Vec::with_capacity(g.edge_count());
        for e in g.edge_references() {
            let u = e.source().index();
            let v = e.target().index();
            if u == v {
                continue;
            }
            let (a, b) = if u < v { (u, v) } else { (v, u) };
            raw_edges.push((a, b));
        }
        raw_edges.sort_unstable();
        raw_edges.dedup();

        let m = raw_edges.len();
        let mut degrees = vec![0i32; n];
        for &(u, v) in &raw_edges {
            degrees[u] += 1;
            degrees[v] += 1;
        }

        let mut offsets = vec![0usize; n + 1];
        for i in 0..n {
            offsets[i + 1] = offsets[i] + degrees[i] as usize;
        }

        let total_dir = offsets[n];
        let mut neighbors = vec![0usize; total_dir];
        let mut edge_ids = vec![0usize; total_dir];
        let mut cursor = offsets[..n].to_vec();

        for (eid, &(u, v)) in raw_edges.iter().enumerate() {
            let pu = cursor[u];
            neighbors[pu] = v;
            edge_ids[pu] = eid;
            cursor[u] = pu + 1;

            let pv = cursor[v];
            neighbors[pv] = u;
            edge_ids[pv] = eid;
            cursor[v] = pv + 1;
        }

        Self {
            n,
            m,
            offsets,
            neighbors,
            edge_ids,
            degrees,
        }
    }

    #[inline]
    pub fn adj(&self, u: usize) -> (&[usize], &[usize]) {
        let s = self.offsets[u];
        let e = self.offsets[u + 1];
        (&self.neighbors[s..e], &self.edge_ids[s..e])
    }

    /// Degree-ordered greedy maximal matching warm-start (Karp-Sipser style:
    /// prioritizes low-degree vertices first to leave few remaining phases).
    pub fn greedy_initial_matching(&self) -> Vec<i32> {
        let mut mate = vec![-1i32; self.n];
        let mut used = FixedBitSet::with_capacity(self.n);
        let mut order: Vec<usize> = (0..self.n).collect();
        order.sort_unstable_by_key(|&u| (self.degrees[u], u));

        for &u in &order {
            if used.contains(u) {
                continue;
            }
            let (nbs, _) = self.adj(u);
            let mut best: Option<usize> = None;
            let mut best_deg = i32::MAX;
            for &v in nbs {
                if !used.contains(v) && self.degrees[v] < best_deg {
                    best_deg = self.degrees[v];
                    best = Some(v);
                }
            }
            if let Some(v) = best {
                mate[u] = v as i32;
                mate[v] = u as i32;
                used.insert(u);
                used.insert(v);
            }
        }
        mate
    }
}
