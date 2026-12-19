use core::arch::wasm32::*;
use nalgebra::DMatrix;
use smallvec::SmallVec;
use std::collections::VecDeque;

const INF_DIST: i32 = i32::MAX / 2;

pub struct BipartiteGraph {
    pub n: usize,
    /// For each left node `u`, sorted list of `(right_node v, weight)`.
    pub adj: Vec<SmallVec<[(u16, f64); 16]>>,
}

impl BipartiteGraph {
    /// Builds the bipartite support graph of matrix `mat` including entries `> threshold`.
    /// Each row's neighbor list is sorted descending by entry weight (tie-broken by column index)
    /// so Hopcroft-Karp naturally favors higher-weight assignments.
    pub fn from_matrix(mat: &DMatrix<f64>, threshold: f64) -> Self {
        let n = mat.nrows();
        let mut adj = vec![SmallVec::<[(u16, f64); 16]>::new(); n];
        for j in 0..n {
            let col = mat.column(j);
            for i in 0..n {
                let w = col[i];
                if w > threshold {
                    adj[i].push((j as u16, w));
                }
            }
        }
        for row in &mut adj {
            row.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        }
        Self { n, adj }
    }
}

pub struct MatchingWorkspace {
    pair_u: Vec<i32>,
    pair_v: Vec<i32>,
    dist: Vec<i32>,
    queue: VecDeque<usize>,
    dist_nil: i32,
}

impl MatchingWorkspace {
    pub fn new(n: usize) -> Self {
        Self {
            pair_u: vec![-1; n],
            pair_v: vec![-1; n],
            dist: vec![INF_DIST; n],
            queue: VecDeque::with_capacity(n),
            dist_nil: INF_DIST,
        }
    }

    fn reset(&mut self, n: usize) {
        self.pair_u.resize(n, -1);
        self.pair_v.resize(n, -1);
        self.dist.resize(n, INF_DIST);
        self.pair_u.fill(-1);
        self.pair_v.fill(-1);
        self.dist.fill(INF_DIST);
        self.queue.clear();
        self.dist_nil = INF_DIST;
    }

    fn bfs(&mut self, graph: &BipartiteGraph) -> bool {
        self.queue.clear();
        self.dist_nil = INF_DIST;

        for u in 0..graph.n {
            if self.pair_u[u] < 0 {
                self.dist[u] = 0;
                self.queue.push_back(u);
            } else {
                self.dist[u] = INF_DIST;
            }
        }

        while let Some(u) = self.queue.pop_front() {
            let du = self.dist[u];
            if du >= self.dist_nil {
                continue;
            }
            for &(v_u16, _) in &graph.adj[u] {
                let v = v_u16 as usize;
                let pv = self.pair_v[v];
                if pv < 0 {
                    if self.dist_nil == INF_DIST {
                        self.dist_nil = du + 1;
                    }
                } else {
                    let pvu = pv as usize;
                    if self.dist[pvu] == INF_DIST {
                        self.dist[pvu] = du + 1;
                        self.queue.push_back(pvu);
                    }
                }
            }
        }

        self.dist_nil != INF_DIST
    }

    fn dfs(&mut self, graph: &BipartiteGraph, u: usize) -> bool {
        let du = self.dist[u];
        if du >= self.dist_nil {
            return false;
        }
        for idx in 0..graph.adj[u].len() {
            let v = graph.adj[u][idx].0 as usize;
            let pv = self.pair_v[v];
            if pv < 0 {
                if du + 1 == self.dist_nil {
                    self.pair_v[v] = u as i32;
                    self.pair_u[u] = v as i32;
                    return true;
                }
            } else {
                let pvu = pv as usize;
                if self.dist[pvu] == du + 1 && self.dfs(graph, pvu) {
                    self.pair_v[v] = u as i32;
                    self.pair_u[u] = v as i32;
                    return true;
                }
            }
        }
        self.dist[u] = INF_DIST;
        false
    }

    /// Runs full Hopcroft-Karp (layered BFS + vertex-disjoint DFS augmenting paths)
    /// and returns `(matched_count, perm)` if a matching is found.
    pub fn hopcroft_karp(&mut self, graph: &BipartiteGraph) -> (usize, SmallVec<[u16; 32]>) {
        let n = graph.n;
        self.reset(n);

        let mut matched = 0usize;
        while self.bfs(graph) {
            for u in 0..n {
                if self.pair_u[u] < 0 && self.dfs(graph, u) {
                    matched += 1;
                }
            }
        }

        let mut perm = SmallVec::<[u16; 32]>::with_capacity(n);
        for u in 0..n {
            let v = self.pair_u[u];
            perm.push(if v >= 0 { v as u16 } else { u16::MAX });
        }
        (matched, perm)
    }
}

/// Computes the global maximum entry and per-row maxima of `mat` using `f64x2_relaxed_max`.
#[inline]
fn matrix_row_max_bounds(mat: &DMatrix<f64>) -> (f64, Vec<f64>) {
    let n = mat.nrows();
    let mut row_max = vec![0.0f64; n];
    let mut v_global = f64x2_splat(0.0);

    for j in 0..n {
        let col_view = mat.column(j);
        let col = col_view.as_slice();
        let mut i = 0;
        while i + 2 <= n {
            let v = unsafe { v128_load(col.as_ptr().add(i) as *const v128) };
            let cur = f64x2(row_max[i], row_max[i + 1]);
            let best = f64x2_relaxed_max(cur, v);
            row_max[i] = f64x2_extract_lane::<0>(best);
            row_max[i + 1] = f64x2_extract_lane::<1>(best);
            v_global = f64x2_relaxed_max(v_global, best);
            i += 2;
        }
        while i < n {
            let val = col[i];
            if val > row_max[i] {
                row_max[i] = val;
            }
            i += 1;
        }
    }

    let mut global_max = f64x2_extract_lane::<0>(v_global).max(f64x2_extract_lane::<1>(v_global));
    for &rm in &row_max {
        if rm > global_max {
            global_max = rm;
        }
    }
    (global_max, row_max)
}

/// Improves a perfect matching `perm` by searching for alternating cycles in `mat`
/// that eliminate the minimum-weight bottleneck edge in favor of strictly heavier edges.
pub fn improve_matching_via_cycles(
    mat: &DMatrix<f64>,
    perm: &mut [u16],
    max_rounds: usize,
) -> usize {
    let n = mat.nrows();
    let mut inv_perm = vec![0usize; n];
    for (r, &c) in perm.iter().enumerate() {
        inv_perm[c as usize] = r;
    }

    let mut improvements = 0usize;
    let mut parent_row = vec![-1i32; n];
    let mut parent_col = vec![u16::MAX; n];
    let mut visited = vec![false; n];
    let mut queue = VecDeque::with_capacity(n);

    for _ in 0..max_rounds {
        let mut r_min = 0usize;
        let mut theta = f64::INFINITY;
        for r in 0..n {
            let w = mat[(r, perm[r] as usize)];
            if w < theta {
                theta = w;
                r_min = r;
            }
        }
        let c_min = perm[r_min] as usize;
        let cutoff = theta + 1e-13;

        parent_row.fill(-1);
        parent_col.fill(u16::MAX);
        visited.fill(false);
        queue.clear();

        visited[r_min] = true;
        queue.push_back(r_min);

        let mut hit_row: Option<usize> = None;
        while let Some(u) = queue.pop_front() {
            let cur_col = perm[u] as usize;
            for v in 0..n {
                if v == cur_col || mat[(u, v)] <= cutoff {
                    continue;
                }
                if v == c_min {
                    hit_row = Some(u);
                    break;
                }
                let next_u = inv_perm[v];
                if !visited[next_u] {
                    visited[next_u] = true;
                    parent_row[next_u] = u as i32;
                    parent_col[next_u] = v as u16;
                    queue.push_back(next_u);
                }
            }
            if hit_row.is_some() {
                break;
            }
        }

        if let Some(u_end) = hit_row {
            let mut cur = u_end;
            let mut next_col = c_min;
            loop {
                perm[cur] = next_col as u16;
                inv_perm[next_col] = cur;
                if cur == r_min {
                    break;
                }
                next_col = parent_col[cur] as usize;
                cur = parent_row[cur] as usize;
            }
            improvements += 1;
        } else {
            break;
        }
    }

    improvements
}

pub struct MatchSearchOutcome {
    pub perm: Option<SmallVec<[u16; 32]>>,
    pub hk_calls: usize,
    pub cycle_improvements: usize,
}

/// Birkhoff+ bottleneck-guided perfect matching search:
/// Probes descending support thresholds via Hopcroft-Karp to find a high-weight
/// perfect matching, then refines its bottleneck via alternating-cycle augmentation.
pub fn find_best_birkhoff_matching(
    mat: &DMatrix<f64>,
    ws: &mut MatchingWorkspace,
    eps_support: f64,
) -> MatchSearchOutcome {
    let n = mat.nrows();
    let (global_max, row_max) = matrix_row_max_bounds(mat);
    if global_max <= eps_support {
        return MatchSearchOutcome {
            perm: None,
            hk_calls: 0,
            cycle_improvements: 0,
        };
    }

    let mut min_row_max = f64::INFINITY;
    for &rm in &row_max {
        if rm < min_row_max {
            min_row_max = rm;
        }
    }
    let upper = min_row_max.max(eps_support);

    let thresholds = [
        (upper * 0.70).max(eps_support),
        (upper * 0.38).max(eps_support),
        (upper * 0.12).max(eps_support),
        eps_support,
    ];

    let mut hk_calls = 0usize;
    let mut found: Option<SmallVec<[u16; 32]>> = None;
    let mut prev_tau = f64::INFINITY;

    for &tau in &thresholds {
        if tau >= prev_tau && found.is_none() && tau > eps_support {
            continue;
        }
        prev_tau = tau;
        let graph = BipartiteGraph::from_matrix(mat, tau);
        hk_calls += 1;
        let (matched, perm) = ws.hopcroft_karp(&graph);
        if matched == n {
            found = Some(perm);
            break;
        }
        if tau <= eps_support {
            break;
        }
    }

    let cycle_improvements = if let Some(ref mut perm) = found {
        improve_matching_via_cycles(mat, perm, 6)
    } else {
        0
    };

    MatchSearchOutcome {
        perm: found,
        hk_calls,
        cycle_improvements,
    }
}
