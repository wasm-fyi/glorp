// Micali-Vazirani Phase-Synchronized General Graph Maximum Matching Solver.
//
// Discovers maximal sets of vertex-disjoint shortest augmenting paths per
// alternating BFS phase using:
//   - Even / odd level BFS DAG (predecessors + topological erase counts)
//   - Tenacity-bucketed bridge processor (unmatched even-even & matched odd-odd)
//   - Synchronized Red/Blue DDFS with blossom petal contraction
//   - Recursive alternating path opening through nested blossoms

use crate::ddfs::{DdfsOutcome, DdfsState, DownStep, Side, NONE};
use crate::graph::CsrGraph;
use crate::simd_ops::{compute_min_levels, fill_i32_simd};
use smallvec::SmallVec;

pub const INF: i32 = 1_000_000_000;

#[derive(Clone, Copy, Default)]
pub struct MvStats {
    pub phases: usize,
    pub paths_augmented: usize,
    pub blossoms_formed: usize,
    pub bridges_processed: usize,
    pub vertices_erased: usize,
    pub matching_size: usize,
}

#[derive(Clone, Copy)]
struct PetalInfo {
    bud: usize,
    bridge_u: usize,
    bridge_v: usize,
    bridge_is_matched: bool,
    side: Side,
}

impl Default for PetalInfo {
    fn default() -> Self {
        Self {
            bud: NONE,
            bridge_u: NONE,
            bridge_v: NONE,
            bridge_is_matched: false,
            side: Side::Unvisited,
        }
    }
}

pub struct MvSolver<'a> {
    g: &'a CsrGraph,
    pub mate: Vec<i32>,
    even_level: Vec<i32>,
    odd_level: Vec<i32>,
    min_level: Vec<i32>,
    /// Predecessors for each base vertex `b`: `(exit_v_in_b, pred_u)`.
    preds: Vec<SmallVec<[(usize, usize); 8]>>,
    /// Outgoing successors in the BFS DAG (for topological erase cascade).
    succs: Vec<SmallVec<[usize; 8]>>,
    pred_count: Vec<i32>,
    erased: Vec<bool>,
    /// Blossom DSU parent (`-1` means root/base of its blossom).
    bud_dsu: Vec<i32>,
    /// Petal metadata for each vertex absorbed into a blossom.
    petal: Vec<PetalInfo>,
    /// Per-edge phase stamp so no edge is processed twice in a phase.
    edge_phase: Vec<u32>,
    /// Buckets of vertices by BFS level `k`.
    level_verts: Vec<Vec<usize>>,
    /// Buckets of tenacity bridges `(u, v, is_matched)` indexed by `k = (tenacity - 1) / 2`.
    bridges: Vec<Vec<(usize, usize, bool)>>,
    ddfs: DdfsState,
    phase_id: u32,
    pub stats: MvStats,
}

impl<'a> MvSolver<'a> {
    pub fn new(g: &'a CsrGraph) -> Self {
        let n = g.n;
        let mate = g.greedy_initial_matching();
        let initial_matched = mate.iter().filter(|&&m| m != -1).count() / 2;
        let max_lvls = n + 4;
        Self {
            g,
            mate,
            even_level: vec![INF; n],
            odd_level: vec![INF; n],
            min_level: vec![INF; n],
            preds: vec![SmallVec::new(); n],
            succs: vec![SmallVec::new(); n],
            pred_count: vec![0; n],
            erased: vec![false; n],
            bud_dsu: vec![-1; n],
            petal: vec![PetalInfo::default(); n],
            edge_phase: vec![0; g.m],
            level_verts: vec![Vec::new(); max_lvls],
            bridges: vec![Vec::new(); max_lvls],
            ddfs: DdfsState::new(n),
            phase_id: 0,
            stats: MvStats {
                matching_size: initial_matched,
                ..MvStats::default()
            },
        }
    }

    #[inline]
    fn find_base_raw(bud_dsu: &mut [i32], mut v: usize) -> usize {
        let mut root = v;
        while bud_dsu[root] != -1 {
            root = bud_dsu[root] as usize;
        }
        while bud_dsu[v] != -1 {
            let nxt = bud_dsu[v] as usize;
            bud_dsu[v] = root as i32;
            v = nxt;
        }
        root
    }

    #[inline]
    fn find_base(&mut self, v: usize) -> usize {
        Self::find_base_raw(&mut self.bud_dsu, v)
    }

    /// Run all Micali-Vazirani BFS phases until a maximum cardinality matching is found.
    pub fn solve(&mut self) -> MvStats {
        loop {
            let augmented = self.run_phase();
            if augmented == 0 {
                break;
            }
            self.stats.phases += 1;
            self.stats.paths_augmented += augmented;
            self.stats.matching_size += augmented;
        }
        self.stats
    }

    fn run_phase(&mut self) -> usize {
        let n = self.g.n;
        self.phase_id = self.phase_id.wrapping_add(1);
        if self.phase_id == 0 {
            self.edge_phase.fill(0);
            self.phase_id = 1;
        }

        fill_i32_simd(&mut self.even_level, INF);
        fill_i32_simd(&mut self.odd_level, INF);
        fill_i32_simd(&mut self.bud_dsu, -1);
        self.erased.fill(false);
        self.pred_count.fill(0);
        for v in 0..n {
            self.preds[v].clear();
            self.succs[v].clear();
            self.petal[v] = PetalInfo::default();
        }
        for lv in &mut self.level_verts {
            lv.clear();
        }
        for br in &mut self.bridges {
            br.clear();
        }
        self.ddfs.reset_phase();

        // Initialize level 0 with all free (unmatched) vertices
        let mut free_count = 0usize;
        for v in 0..n {
            if self.mate[v] == -1 {
                self.even_level[v] = 0;
                self.level_verts[0].push(v);
                free_count += 1;
            }
        }
        if free_count < 2 {
            return 0;
        }
        compute_min_levels(&self.even_level, &self.odd_level, &mut self.min_level);

        let mut phase_augmented = 0usize;
        let max_i = n;

        for i in 0..max_i {
            // Stop early if an augmenting path was found at a strictly shorter length
            // (all shortest augmenting paths in this phase have length 2*i + 1!).
            if phase_augmented > 0 {
                break;
            }

            // 1. MIN step: expand BFS from all non-erased vertices at level `i`
            let mut idx = 0usize;
            while idx < self.level_verts[i].len() {
                let v = self.level_verts[i][idx];
                idx += 1;
                if self.erased[v] {
                    continue;
                }
                if i % 2 == 0 {
                    if self.even_level[v] == i as i32 {
                        self.scan_even_vertex(v, i);
                    }
                } else if self.odd_level[v] == i as i32 {
                    self.scan_odd_vertex(v, i);
                }
            }

            // 2. MAX step: process all tenacity bridges at tenacity = 2*i + 1
            let mut b_idx = 0usize;
            while b_idx < self.bridges[i].len() {
                let (bu, bv, is_matched) = self.bridges[i][b_idx];
                b_idx += 1;
                if self.erased[bu] || self.erased[bv] {
                    continue;
                }
                let r_start = self.find_base(bu);
                let b_start = self.find_base(bv);
                if r_start == b_start || self.erased[r_start] || self.erased[b_start] {
                    continue;
                }

                self.stats.bridges_processed += 1;

                let outcome = {
                    let bud_dsu = &mut self.bud_dsu;
                    self.ddfs.run(
                        r_start,
                        b_start,
                        &self.min_level,
                        &self.preds,
                        &self.erased,
                        |x| Self::find_base_raw(bud_dsu, x),
                    )
                };

                match outcome {
                    DdfsOutcome::AugmentingPath { r_free, b_free } => {
                        if self.augment_from_bridge(bu, bv, is_matched, r_free, b_free) {
                            phase_augmented += 1;
                        }
                    }
                    DdfsOutcome::Bottleneck {
                        bud,
                        red_nodes,
                        blue_nodes,
                    } => {
                        self.form_blossom_petal(
                            i,
                            bud,
                            bu,
                            bv,
                            is_matched,
                            &red_nodes,
                            &blue_nodes,
                        );
                    }
                    DdfsOutcome::NoAction => {}
                }
            }
        }

        phase_augmented
    }

    fn scan_even_vertex(&mut self, v: usize, i: usize) {
        let mate_v = self.mate[v];
        let start = self.g.offsets[v];
        let end = self.g.offsets[v + 1];
        let lv = i as i32;

        for k in start..end {
            let u = self.g.neighbors[k];
            if u as i32 == mate_v || self.erased[u] {
                continue;
            }
            let eid = self.g.edge_ids[k];
            if self.edge_phase[eid] == self.phase_id {
                continue;
            }

            let min_u = self.min_level[u];
            if min_u >= lv + 1 {
                // Prop edge from even v -> odd u
                self.edge_phase[eid] = self.phase_id;
                if self.odd_level[u] == INF {
                    self.odd_level[u] = lv + 1;
                    self.min_level[u] = self.even_level[u].min(lv + 1);
                    if i + 1 < self.level_verts.len() {
                        self.level_verts[i + 1].push(u);
                    }
                }
                if self.odd_level[u] == lv + 1 {
                    self.preds[u].push((u, v));
                    self.succs[v].push(u);
                    self.pred_count[u] += 1;
                }
            } else if self.even_level[u] < INF {
                // Even-even unmatched bridge!
                self.edge_phase[eid] = self.phase_id;
                let tenacity = lv + self.even_level[u] + 1;
                let bk = ((tenacity - 1) / 2) as usize;
                if bk < self.bridges.len() {
                    self.bridges[bk].push((v, u, false));
                }
            }
        }
    }

    fn scan_odd_vertex(&mut self, v: usize, i: usize) {
        let m = self.mate[v];
        if m < 0 {
            return;
        }
        let u = m as usize;
        if self.erased[u] {
            return;
        }
        // Find edge ID of matched edge (v, u)
        let start = self.g.offsets[v];
        let end = self.g.offsets[v + 1];
        let mut eid = NONE;
        for k in start..end {
            if self.g.neighbors[k] == u {
                eid = self.g.edge_ids[k];
                break;
            }
        }
        if eid == NONE || self.edge_phase[eid] == self.phase_id {
            return;
        }

        let lv = i as i32;
        let min_u = self.min_level[u];
        if min_u >= lv + 1 {
            // Prop edge from odd v -> even u (via matched edge)
            self.edge_phase[eid] = self.phase_id;
            if self.even_level[u] == INF {
                self.even_level[u] = lv + 1;
                self.min_level[u] = (lv + 1).min(self.odd_level[u]);
                if i + 1 < self.level_verts.len() {
                    self.level_verts[i + 1].push(u);
                }
            }
            if self.even_level[u] == lv + 1 {
                self.preds[u].push((u, v));
                self.succs[v].push(u);
                self.pred_count[u] += 1;
            }
        } else if self.odd_level[u] < INF {
            // Odd-odd matched bridge!
            self.edge_phase[eid] = self.phase_id;
            let tenacity = lv + self.odd_level[u] + 1;
            let bk = ((tenacity - 1) / 2) as usize;
            if bk < self.bridges.len() {
                self.bridges[bk].push((v, u, true));
            }
        }
    }

    /// Contract all vertices visited by DDFS strictly above `bud` into a new petal,
    /// assign their `max_level = 2*i + 1 - min_level`, enqueue them at their new
    /// parity level, and discover any newly-activated tenacity bridges!
    fn form_blossom_petal(
        &mut self,
        i: usize,
        bud: usize,
        bu: usize,
        bv: usize,
        is_matched: bool,
        red_nodes: &[usize],
        blue_nodes: &[usize],
    ) {
        let bud_lvl = self.min_level[bud];
        let tenacity = (2 * i + 1) as i32;
        let mut absorbed: Vec<(usize, Side)> = Vec::new();

        for &x in red_nodes {
            if x != bud && self.min_level[x] > bud_lvl && self.bud_dsu[x] == -1 && !self.erased[x] {
                self.bud_dsu[x] = bud as i32;
                absorbed.push((x, Side::Red));
            }
        }
        for &x in blue_nodes {
            if x != bud && self.min_level[x] > bud_lvl && self.bud_dsu[x] == -1 && !self.erased[x] {
                self.bud_dsu[x] = bud as i32;
                absorbed.push((x, Side::Blue));
            }
        }

        if absorbed.is_empty() {
            return;
        }
        self.stats.blossoms_formed += 1;

        for (x, side) in absorbed {
            self.petal[x] = PetalInfo {
                bud,
                bridge_u: bu,
                bridge_v: bv,
                bridge_is_matched: is_matched,
                side,
            };

            // Assign missing parity level (max_level = tenacity - min_level)
            let ml = self.min_level[x];
            let max_l = tenacity - ml;
            if ml % 2 == 1 {
                // Odd vertex gains an even_level!
                if self.even_level[x] == INF {
                    self.even_level[x] = max_l;
                    let lv_idx = max_l as usize;
                    if lv_idx < self.level_verts.len() {
                        self.level_verts[lv_idx].push(x);
                    }
                    // Immediately register any unscanned unmatched bridges incident to x
                    self.activate_even_bridges(x, max_l);
                }
            } else {
                // Even vertex gains an odd_level!
                if self.odd_level[x] == INF {
                    self.odd_level[x] = max_l;
                    let lv_idx = max_l as usize;
                    if lv_idx < self.level_verts.len() {
                        self.level_verts[lv_idx].push(x);
                    }
                    // Immediately check its matched edge for an odd-odd bridge
                    self.activate_odd_bridge(x, max_l);
                }
            }
        }
    }

    fn activate_even_bridges(&mut self, x: usize, even_x: i32) {
        let mate_x = self.mate[x];
        let start = self.g.offsets[x];
        let end = self.g.offsets[x + 1];
        for k in start..end {
            let y = self.g.neighbors[k];
            if y as i32 == mate_x || self.erased[y] {
                continue;
            }
            let eid = self.g.edge_ids[k];
            if self.edge_phase[eid] == self.phase_id {
                continue;
            }
            if self.even_level[y] < INF {
                self.edge_phase[eid] = self.phase_id;
                let t = even_x + self.even_level[y] + 1;
                let bk = ((t - 1) / 2) as usize;
                if bk < self.bridges.len() {
                    self.bridges[bk].push((x, y, false));
                }
            }
        }
    }

    fn activate_odd_bridge(&mut self, x: usize, odd_x: i32) {
        let m = self.mate[x];
        if m < 0 {
            return;
        }
        let y = m as usize;
        if self.erased[y] {
            return;
        }
        let start = self.g.offsets[x];
        let end = self.g.offsets[x + 1];
        for k in start..end {
            if self.g.neighbors[k] == y {
                let eid = self.g.edge_ids[k];
                if self.edge_phase[eid] != self.phase_id && self.odd_level[y] < INF {
                    self.edge_phase[eid] = self.phase_id;
                    let t = odd_x + self.odd_level[y] + 1;
                    let bk = ((t - 1) / 2) as usize;
                    if bk < self.bridges.len() {
                        self.bridges[bk].push((x, y, true));
                    }
                }
                break;
            }
        }
    }

    /// Reconstruct an alternating path from `v` down to `target` (which must be an
    /// ancestor/base with `min_level(target) <= min_level(v)`).
    /// `want_even` is true when the edge LEAVING `v` must be MATCHED (so path length
    /// to an even base `target` is even).
    fn find_path(
        &self,
        v: usize,
        target: usize,
        want_even: bool,
        out: &mut Vec<usize>,
        depth: usize,
    ) -> bool {
        if depth > self.g.n + 8 {
            return false;
        }
        if v == target {
            out.push(v);
            return true;
        }

        let v_min_even = (self.min_level[v] % 2) == 0;
        if want_even == v_min_even {
            // Direct downward (min-level) path
            out.push(v);
            if v_min_even {
                // Must leave on matched edge
                let m = self.mate[v];
                if m < 0 {
                    return false;
                }
                let nxt = m as usize;
                return self.find_path(nxt, target, false, out, depth + 1);
            } else {
                // Must leave on an unmatched predecessor edge with even_level[p] < odd_level[v]
                // First check if a DDFS step was recorded for `v`
                for &(exit_v, p) in &self.preds[v] {
                    if exit_v == v
                        && !self.erased[p]
                        && self.even_level[p] == self.odd_level[v] - 1
                    {
                        let snap = out.len();
                        if self.find_path(p, target, true, out, depth + 1) {
                            return true;
                        }
                        out.truncate(snap);
                    }
                }
                return false;
            }
        } else {
            // Max-level (bridge) path through `v`'s petal!
            let pinfo = self.petal[v];
            if pinfo.bud == NONE {
                return false;
            }
            let (my_end, other_end) = if pinfo.side == Side::Red {
                (pinfo.bridge_u, pinfo.bridge_v)
            } else {
                (pinfo.bridge_v, pinfo.bridge_u)
            };

            // 1. Build path from `my_end` down to `v`, then reverse it to get `v -> ... -> my_end`
            let mut up_rev: Vec<usize> = Vec::new();
            let my_start_even = !pinfo.bridge_is_matched;
            if !self.find_path_to_ancestor(my_end, v, my_start_even, &mut up_rev, depth + 1) {
                return false;
            }
            up_rev.reverse();
            out.extend_from_slice(&up_rev);

            // 2. Cross bridge `(my_end, other_end)` and descend `other_end -> bud`
            let after_bridge_even = !pinfo.bridge_is_matched;
            let mut down_bud: Vec<usize> = Vec::new();
            if !self.find_path(other_end, pinfo.bud, after_bridge_even, &mut down_bud, depth + 1) {
                return false;
            }
            out.extend_from_slice(&down_bud);

            // 3. Continue from `bud` down to `target`
            if pinfo.bud != target {
                out.pop(); // avoid duplicating `bud`
                return self.find_path(pinfo.bud, target, true, out, depth + 1);
            }
            true
        }
    }

    /// Helper for opening a petal upward: finds a downward alternating path from `start`
    /// to `stop` (where `stop` is below `start` in the same petal's DDFS side).
    fn find_path_to_ancestor(
        &self,
        start: usize,
        stop: usize,
        want_even: bool,
        out: &mut Vec<usize>,
        depth: usize,
    ) -> bool {
        if depth > self.g.n + 8 {
            return false;
        }
        if start == stop {
            out.push(start);
            return true;
        }
        let s_min_even = (self.min_level[start] % 2) == 0;
        if want_even == s_min_even {
            out.push(start);
            if s_min_even {
                let m = self.mate[start];
                if m < 0 {
                    return false;
                }
                return self.find_path_to_ancestor(m as usize, stop, false, out, depth + 1);
            } else {
                for &(exit_v, p) in &self.preds[start] {
                    if exit_v == start
                        && !self.erased[p]
                        && self.even_level[p] == self.odd_level[start] - 1
                    {
                        let snap = out.len();
                        if self.find_path_to_ancestor(p, stop, true, out, depth + 1) {
                            return true;
                        }
                        out.truncate(snap);
                    }
                }
                return false;
            }
        } else {
            let pinfo = self.petal[start];
            if pinfo.bud == NONE || self.min_level[pinfo.bud] < self.min_level[stop] {
                return false;
            }
            // Cross `start`'s inner sub-blossom down to `pinfo.bud`, then continue to `stop`
            if !self.find_path(start, pinfo.bud, want_even, out, depth + 1) {
                return false;
            }
            if pinfo.bud == stop {
                return true;
            }
            out.pop();
            self.find_path_to_ancestor(pinfo.bud, stop, true, out, depth + 1)
        }
    }

    /// Trace path from `u` down to `free_end` via the current DDFS tree (`tree_parent`),
    /// expanding any contracted sub-blossoms encountered along the way.
    fn trace_ddfs_to_free(
        &self,
        start_v: usize,
        free_end: usize,
        start_want_even: bool,
        out: &mut Vec<usize>,
    ) -> bool {
        // Collect chain of bases from `free_end` UP to `start_base` via `ddfs.tree_parent`
        let mut chain: Vec<(usize, DownStep)> = Vec::new();
        let mut cur = free_end;
        let mut guard = 0usize;
        while self.ddfs.tree_parent[cur].parent_base != NONE {
            let step = self.ddfs.tree_parent[cur];
            chain.push((cur, step));
            cur = step.parent_base;
            guard += 1;
            if guard > self.g.n {
                return false;
            }
        }
        chain.reverse();

        let mut cur_v = start_v;
        let mut cur_even = start_want_even;

        for &(_next_base, step) in &chain {
            // Walk inside current sub-blossom from `cur_v` to `step.from_v` (wait: `step.from_v`
            // is the base of the sub-blossom or a vertex inside it; in MV `preds[cur]` stores
            // `(cur, p)` directly on `cur`, so `step.from_v == cur_base`!).
            if cur_v != step.from_v {
                let mut sub: Vec<usize> = Vec::new();
                if !self.find_path(cur_v, step.from_v, cur_even, &mut sub, 0) {
                    return false;
                }
                out.extend_from_slice(&sub);
                // After reaching base `step.from_v`, leaving via `step.to_pred`
            } else {
                out.push(cur_v);
            }
            // Step across the predecessor edge `(step.from_v, step.to_pred)`
            let edge_is_matched = self.mate[step.from_v] == step.to_pred as i32;
            cur_v = step.to_pred;
            cur_even = !edge_is_matched;
        }

        // Finally expand from `cur_v` down to `free_end`
        let mut tail: Vec<usize> = Vec::new();
        if !self.find_path(cur_v, free_end, cur_even, &mut tail, 0) {
            return false;
        }
        out.extend_from_slice(&tail);
        true
    }

    fn augment_from_bridge(
        &mut self,
        bu: usize,
        bv: usize,
        is_matched: bool,
        r_free: usize,
        b_free: usize,
    ) -> bool {
        let mut left_path: Vec<usize> = Vec::new();
        let mut right_path: Vec<usize> = Vec::new();
        let start_even = !is_matched;

        if !self.trace_ddfs_to_free(bu, r_free, start_even, &mut left_path) {
            return false;
        }
        if !self.trace_ddfs_to_free(bv, b_free, start_even, &mut right_path) {
            return false;
        }

        // Full path: r_free -> ... -> bu -- bv -> ... -> b_free
        left_path.reverse();
        left_path.extend_from_slice(&right_path);

        // Verify strict vertex-disjointness & alternating parity before committing
        if left_path.len() < 2 || left_path.len() % 2 != 0 {
            return false;
        }
        if self.mate[left_path[0]] != -1 || self.mate[*left_path.last().unwrap()] != -1 {
            return false;
        }
        // Check all vertices are distinct and non-erased, and edges alternate properly
        for (idx, &v) in left_path.iter().enumerate() {
            if self.erased[v] {
                return false;
            }
            for &prev in &left_path[..idx] {
                if prev == v {
                    return false;
                }
            }
            if idx + 1 < left_path.len() {
                let nxt = left_path[idx + 1];
                let should_be_matched = idx % 2 == 1;
                let actually_matched = self.mate[v] == nxt as i32;
                if should_be_matched != actually_matched {
                    return false;
                }
            }
        }

        // Augment matching along the verified alternating path!
        let mut k = 0usize;
        while k + 1 < left_path.len() {
            let a = left_path[k];
            let b = left_path[k + 1];
            self.mate[a] = b as i32;
            self.mate[b] = a as i32;
            k += 2;
        }

        // Topological erase: remove all vertices on the path + cascade pruning
        self.erase_and_prune(&left_path);
        true
    }

    fn erase_and_prune(&mut self, path: &[usize]) {
        let mut queue: Vec<usize> = Vec::with_capacity(path.len() * 2);
        for &v in path {
            if !self.erased[v] {
                self.erased[v] = true;
                self.stats.vertices_erased += 1;
                queue.push(v);
            }
        }

        let mut head = 0usize;
        while head < queue.len() {
            let v = queue[head];
            head += 1;
            let succ_len = self.succs[v].len();
            for s_idx in 0..succ_len {
                let w = self.succs[v][s_idx];
                if !self.erased[w] {
                    self.pred_count[w] -= 1;
                    if self.pred_count[w] <= 0 {
                        self.erased[w] = true;
                        self.stats.vertices_erased += 1;
                        queue.push(w);
                    }
                }
            }
        }
    }
}
