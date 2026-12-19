use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;

#[derive(Clone)]
pub struct Dag {
    pub n: usize,
    pub adj: Vec<Vec<usize>>,
}

pub struct ReductionResult {
    pub reduced_adj: Vec<Vec<usize>>,
    pub orig_edges: usize,
    pub reduced_edges: usize,
    pub closure_pairs: usize,
    pub closure_words: Vec<u64>,
    pub verified: bool,
}

impl Dag {
    pub fn new(n: usize) -> Self {
        Self {
            n,
            adj: vec![Vec::new(); n],
        }
    }

    pub fn add_edge(&mut self, u: usize, v: usize) {
        if u < self.n && v < self.n && u != v && !self.adj[u].contains(&v) {
            self.adj[u].push(v);
        }
    }
}

pub fn topological_sort(dag: &Dag) -> Option<Vec<usize>> {
    let n = dag.n;
    let mut in_deg = vec![0usize; n];
    for u in 0..n {
        for &v in &dag.adj[u] {
            in_deg[v] += 1;
        }
    }
    let mut queue = Vec::with_capacity(n);
    for (u, &d) in in_deg.iter().enumerate() {
        if d == 0 {
            queue.push(u);
        }
    }
    let mut head = 0usize;
    while head < queue.len() {
        let u = queue[head];
        head += 1;
        for &v in &dag.adj[u] {
            in_deg[v] -= 1;
            if in_deg[v] == 0 {
                queue.push(v);
            }
        }
    }
    if queue.len() == n {
        Some(queue)
    } else {
        None
    }
}

/// Computes u64 bitset strict transitive closure (`reach_ge1[u]` = vertices reachable in >= 1 step).
fn compute_strict_closure_words(dag: &Dag, topo: &[usize]) -> Vec<u64> {
    let n = dag.n;
    let words = (n + 63) / 64;
    let mut reach = vec![0u64; n * words];

    for &u in topo.iter().rev() {
        let u_off = u * words;
        for &v in &dag.adj[u] {
            reach[u_off + (v >> 6)] |= 1u64 << (v & 63);
            let v_off = v * words;
            for w in 0..words {
                reach[u_off + w] |= reach[v_off + w];
            }
        }
    }
    reach
}

/// Aho-Garey-Ullman (1972) DAG Transitive Reduction using u64 bitset reachability matrix
/// and reverse-topological edge filtering.
pub fn compute_transitive_reduction(dag: &Dag) -> Option<ReductionResult> {
    let n = dag.n;
    let topo = topological_sort(dag)?;
    let words = (n + 63) / 64;

    let mut reach_ge1 = vec![0u64; n * words];
    let mut reach_ge2 = vec![0u64; n * words];

    for &u in topo.iter().rev() {
        let u_off = u * words;
        for &v in &dag.adj[u] {
            let v_off = v * words;
            for w in 0..words {
                let r_v = reach_ge1[v_off + w];
                reach_ge2[u_off + w] |= r_v;
                reach_ge1[u_off + w] |= r_v;
            }
            reach_ge1[u_off + (v >> 6)] |= 1u64 << (v & 63);
        }
    }

    let mut reduced_adj = vec![Vec::<usize>::new(); n];
    let mut orig_edges = 0usize;
    let mut reduced_edges = 0usize;

    for u in 0..n {
        let u_off = u * words;
        for &v in &dag.adj[u] {
            orig_edges += 1;
            let in_ge2 = (reach_ge2[u_off + (v >> 6)] & (1u64 << (v & 63))) != 0;
            if !in_ge2 {
                reduced_adj[u].push(v);
                reduced_edges += 1;
            }
        }
        reduced_adj[u].sort_unstable();
    }

    let closure_pairs: usize = reach_ge1.iter().map(|w| w.count_ones() as usize).sum();

    // Verify 1: Transitive closure of reduced DAG == transitive closure of original DAG
    let reduced_dag = Dag {
        n,
        adj: reduced_adj.clone(),
    };
    let reduced_closure = compute_strict_closure_words(&reduced_dag, &topo);
    let mut verified = reduced_closure == reach_ge1;

    // Verify 2: Minimality via FixedBitSet — no edge (u -> v) in reduced_adj is implied by other out-neighbors
    let mut alt_reach = FixedBitSet::with_capacity(n);
    for u in 0..n {
        for &v in &reduced_adj[u] {
            alt_reach.clear();
            for &w in &reduced_adj[u] {
                if w == v {
                    continue;
                }
                alt_reach.insert(w);
                let w_off = w * words;
                for word_idx in 0..words {
                    let bits = reach_ge1[w_off + word_idx];
                    if bits != 0 {
                        let base = word_idx * 64;
                        let mut b = bits;
                        while b != 0 {
                            let tz = b.trailing_zeros() as usize;
                            alt_reach.insert(base + tz);
                            b &= b - 1;
                        }
                    }
                }
            }
            if alt_reach.contains(v) {
                verified = false;
            }
        }
    }

    Some(ReductionResult {
        reduced_adj,
        orig_edges,
        reduced_edges,
        closure_pairs,
        closure_words: reach_ge1,
        verified,
    })
}
