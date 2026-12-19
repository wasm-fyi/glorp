/// Exact Consecutive-Ones Property (C1P) tester via Booth-Lueker PQ-Tree reduction,
/// plus 1D interval realization reconstruction & edge-for-edge verification.

#[derive(Clone, Copy, PartialEq, Eq)]
enum NodeKind {
    Leaf(usize),
    P,
    Q,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mark {
    Empty,
    Full,
    Partial,
}

struct PqNode {
    kind: NodeKind,
    children: Vec<usize>,
    pertinent_count: usize,
    mark: Mark,
}

struct PqTree {
    nodes: Vec<PqNode>,
    root: usize,
    num_leaves: usize,
}

impl PqTree {
    fn new(k: usize) -> Self {
        let mut nodes = Vec::with_capacity(k * 3);
        let mut root_children = Vec::with_capacity(k);
        for i in 0..k {
            let id = nodes.len();
            nodes.push(PqNode {
                kind: NodeKind::Leaf(i),
                children: Vec::new(),
                pertinent_count: 0,
                mark: Mark::Empty,
            });
            root_children.push(id);
        }
        let root = nodes.len();
        nodes.push(PqNode {
            kind: NodeKind::P,
            children: root_children,
            pertinent_count: 0,
            mark: Mark::Empty,
        });
        Self {
            nodes,
            root,
            num_leaves: k,
        }
    }

    fn alloc_node(&mut self, kind: NodeKind, children: Vec<usize>, mark: Mark) -> usize {
        let id = self.nodes.len();
        self.nodes.push(PqNode {
            kind,
            children,
            pertinent_count: 0,
            mark,
        });
        id
    }

    /// Reduce tree for pertinent leaf subset `in_s[0..k]`. Returns false if C1P fails.
    fn reduce(&mut self, in_s: &[bool], s_size: usize) -> bool {
        if s_size <= 1 || s_size >= self.num_leaves {
            return true;
        }
        // Bottom-up pass: compute pertinent_count for all nodes, find LCA (lowest node with count == s_size)
        let lca = match self.compute_counts(self.root, in_s, s_size) {
            Some(node) => node,
            None => return false,
        };
        // Transform pertinent subtree rooted at `lca`
        self.reduce_root(lca, s_size)
    }

    fn compute_counts(&mut self, u: usize, in_s: &[bool], s_size: usize) -> Option<usize> {
        match self.nodes[u].kind {
            NodeKind::Leaf(leaf) => {
                if in_s[leaf] {
                    self.nodes[u].pertinent_count = 1;
                    self.nodes[u].mark = Mark::Full;
                    if s_size == 1 { Some(u) } else { None }
                } else {
                    self.nodes[u].pertinent_count = 0;
                    self.nodes[u].mark = Mark::Empty;
                    None
                }
            }
            NodeKind::P | NodeKind::Q => {
                let children = self.nodes[u].children.clone();
                let mut sum = 0usize;
                let mut lca_found = None;
                let mut all_full = true;
                for &c in &children {
                    if let Some(found) = self.compute_counts(c, in_s, s_size) {
                        lca_found = Some(found);
                    }
                    sum += self.nodes[c].pertinent_count;
                    if self.nodes[c].mark != Mark::Full {
                        all_full = false;
                    }
                }
                self.nodes[u].pertinent_count = sum;
                self.nodes[u].mark = if sum == 0 {
                    Mark::Empty
                } else if all_full {
                    Mark::Full
                } else {
                    Mark::Partial
                };
                if lca_found.is_some() {
                    lca_found
                } else if sum == s_size {
                    Some(u)
                } else {
                    None
                }
            }
        }
    }

    /// Recursively orient a partial node `u` so all its Full leaves are grouped at ONE end:
    /// `want_full_on_right == true`  => `[Empty..., Full...]`
    /// `want_full_on_right == false` => `[Full..., Empty...]`
    /// Returns flattened replacement children sequence (or None on failure).
    fn orient_end(&mut self, u: usize, want_full_on_right: bool) -> Option<Vec<usize>> {
        match self.nodes[u].mark {
            Mark::Empty | Mark::Full => Some(vec![u]),
            Mark::Partial => match self.nodes[u].kind {
                NodeKind::Leaf(_) => None,
                NodeKind::P => {
                    let mut empty_c = Vec::new();
                    let mut full_c = Vec::new();
                    let mut partial_c = Vec::new();
                    for &c in &self.nodes[u].children {
                        match self.nodes[c].mark {
                            Mark::Empty => empty_c.push(c),
                            Mark::Full => full_c.push(c),
                            Mark::Partial => partial_c.push(c),
                        }
                    }
                    if partial_c.len() > 1 {
                        return None;
                    }
                    let empty_node = self.collapse_p(empty_c, Mark::Empty);
                    let full_node = self.collapse_p(full_c, Mark::Full);
                    let mut mid = if let Some(&pc) = partial_c.first() {
                        self.orient_end(pc, want_full_on_right)?
                    } else {
                        Vec::new()
                    };

                    let mut seq = Vec::new();
                    if want_full_on_right {
                        if let Some(en) = empty_node {
                            seq.push(en);
                        }
                        seq.append(&mut mid);
                        if let Some(fn_) = full_node {
                            seq.push(fn_);
                        }
                    } else {
                        if let Some(fn_) = full_node {
                            seq.push(fn_);
                        }
                        seq.append(&mut mid);
                        if let Some(en) = empty_node {
                            seq.push(en);
                        }
                    }
                    Some(seq)
                }
                NodeKind::Q => {
                    let mut ch = self.nodes[u].children.clone();
                    // Determine if Full elements are on the right or left (or reverse to match)
                    if !self.check_q_end_order(&ch, want_full_on_right) {
                        ch.reverse();
                        if !self.check_q_end_order(&ch, want_full_on_right) {
                            return None;
                        }
                    }
                    let mut out = Vec::with_capacity(ch.len());
                    for c in ch {
                        if self.nodes[c].mark == Mark::Partial {
                            let mut sub = self.orient_end(c, want_full_on_right)?;
                            out.append(&mut sub);
                        } else {
                            out.push(c);
                        }
                    }
                    Some(out)
                }
            },
        }
    }

    fn check_q_end_order(&self, ch: &[usize], want_full_on_right: bool) -> bool {
        // Expect contiguous Empty* -> (at most one Partial)? -> Full* (if want_full_on_right)
        // or Full* -> (at most one Partial)? -> Empty* (if !want_full_on_right)
        let mut phase = 0u8; // 0 = first solid, 1 = middle partial/second solid, 2 = second solid
        for &c in ch {
            let m = self.nodes[c].mark;
            if want_full_on_right {
                match (phase, m) {
                    (0, Mark::Empty) => {}
                    (0, Mark::Partial) => phase = 1,
                    (0 | 1, Mark::Full) => phase = 2,
                    (2, Mark::Full) => {}
                    _ => return false,
                }
            } else {
                match (phase, m) {
                    (0, Mark::Full) => {}
                    (0, Mark::Partial) => phase = 1,
                    (0 | 1, Mark::Empty) => phase = 2,
                    (2, Mark::Empty) => {}
                    _ => return false,
                }
            }
        }
        true
    }

    fn collapse_p(&mut self, list: Vec<usize>, mark: Mark) -> Option<usize> {
        match list.len() {
            0 => None,
            1 => Some(list[0]),
            _ => Some(self.alloc_node(NodeKind::P, list, mark)),
        }
    }

    fn reduce_root(&mut self, lca: usize, _s_size: usize) -> bool {
        if self.nodes[lca].mark == Mark::Full {
            return true;
        }
        match self.nodes[lca].kind {
            NodeKind::Leaf(_) => true,
            NodeKind::P => {
                let mut empty_c = Vec::new();
                let mut full_c = Vec::new();
                let mut partial_c = Vec::new();
                for &c in &self.nodes[lca].children {
                    match self.nodes[c].mark {
                        Mark::Empty => empty_c.push(c),
                        Mark::Full => full_c.push(c),
                        Mark::Partial => partial_c.push(c),
                    }
                }
                if partial_c.len() > 2 {
                    return false;
                }
                if partial_c.is_empty() {
                    // P2 template: group all Full children into one P-node child of `lca`
                    if full_c.len() > 1 {
                        let f_node = self.alloc_node(NodeKind::P, full_c, Mark::Full);
                        empty_c.push(f_node);
                        self.nodes[lca].children = empty_c;
                    }
                    return true;
                }

                // P4 / P6 template: 1 or 2 partial children + optional full_c -> form Q-node!
                let mut q_children = Vec::new();
                if let Some(mut left_seq) = self.orient_end(partial_c[0], true) {
                    q_children.append(&mut left_seq);
                } else {
                    return false;
                }
                if let Some(fn_) = self.collapse_p(full_c, Mark::Full) {
                    q_children.push(fn_);
                }
                if partial_c.len() == 2 {
                    if let Some(mut right_seq) = self.orient_end(partial_c[1], false) {
                        q_children.append(&mut right_seq);
                    } else {
                        return false;
                    }
                }

                let q_node = self.alloc_node(NodeKind::Q, q_children, Mark::Partial);
                if empty_c.is_empty() {
                    self.nodes[lca].kind = NodeKind::Q;
                    self.nodes[lca].children = self.nodes[q_node].children.clone();
                } else {
                    empty_c.push(q_node);
                    self.nodes[lca].children = empty_c;
                }
                true
            }
            NodeKind::Q => {
                // Q2 / Q3 template: pertinent children must form a single contiguous run
                // with at most 2 Partial nodes at the ends of the run!
                let ch = self.nodes[lca].children.clone();
                let mut first_pert = None;
                let mut last_pert = 0;
                for (idx, &c) in ch.iter().enumerate() {
                    if self.nodes[c].mark != Mark::Empty {
                        if first_pert.is_none() {
                            first_pert = Some(idx);
                        }
                        last_pert = idx;
                    }
                }
                let first = match first_pert {
                    Some(i) => i,
                    None => return true,
                };
                // Check interior (first+1 .. last_pert) must be strictly Full!
                for idx in (first + 1)..last_pert {
                    if self.nodes[ch[idx]].mark != Mark::Full {
                        return false;
                    }
                }
                if first == last_pert {
                    // Single partial child inside Q -> recurse on it? Wait: LCA is deepest node containing all S,
                    // so if first == last_pert then all S are inside ch[first], contradicting LCA!
                    return self.reduce_root(ch[first], _s_size);
                }

                let mut new_ch = Vec::with_capacity(ch.len() + 4);
                new_ch.extend_from_slice(&ch[..first]);

                if self.nodes[ch[first]].mark == Mark::Partial {
                    match self.orient_end(ch[first], true) {
                        Some(mut seq) => new_ch.append(&mut seq),
                        None => return false,
                    }
                } else {
                    new_ch.push(ch[first]);
                }

                new_ch.extend_from_slice(&ch[(first + 1)..last_pert]);

                if self.nodes[ch[last_pert]].mark == Mark::Partial {
                    match self.orient_end(ch[last_pert], false) {
                        Some(mut seq) => new_ch.append(&mut seq),
                        None => return false,
                    }
                } else {
                    new_ch.push(ch[last_pert]);
                }

                new_ch.extend_from_slice(&ch[(last_pert + 1)..]);
                self.nodes[lca].children = new_ch;
                true
            }
        }
    }

    fn frontier(&self) -> Vec<usize> {
        let mut out = Vec::with_capacity(self.num_leaves);
        self.collect_frontier(self.root, &mut out);
        out
    }

    fn collect_frontier(&self, u: usize, out: &mut Vec<usize>) {
        match self.nodes[u].kind {
            NodeKind::Leaf(idx) => out.push(idx),
            NodeKind::P | NodeKind::Q => {
                for &c in &self.nodes[u].children {
                    self.collect_frontier(c, out);
                }
            }
        }
    }
}

pub struct IntervalRecognition {
    pub is_interval: bool,
    pub clique_order: Vec<usize>,
    pub intervals: Vec<(usize, usize)>,
}

/// Test Consecutive-Ones Property on maximal cliques and reconstruct verified 1D intervals.
pub fn recognize_interval_from_cliques(
    n: usize,
    adj: &[Vec<usize>],
    cliques: &[Vec<usize>],
) -> IntervalRecognition {
    let k = cliques.len();
    if k == 0 {
        return IntervalRecognition {
            is_interval: true,
            clique_order: Vec::new(),
            intervals: vec![(0, 0); n],
        };
    }

    // Build vertex -> list of cliques containing it
    let mut v_cliques = vec![Vec::new(); n];
    for (ci, clq) in cliques.iter().enumerate() {
        for &v in clq {
            v_cliques[v].push(ci);
        }
    }

    let mut pq = PqTree::new(k);
    let mut in_s = vec![false; k];
    for v in 0..n {
        let list = &v_cliques[v];
        if list.len() <= 1 || list.len() >= k {
            continue;
        }
        in_s.fill(false);
        for &ci in list {
            in_s[ci] = true;
        }
        if !pq.reduce(&in_s, list.len()) {
            return IntervalRecognition {
                is_interval: false,
                clique_order: Vec::new(),
                intervals: Vec::new(),
            };
        }
    }

    let order = pq.frontier();
    if order.len() != k {
        return IntervalRecognition {
            is_interval: false,
            clique_order: Vec::new(),
            intervals: Vec::new(),
        };
    }

    let mut pos_in_order = vec![0usize; k];
    for (idx, &ci) in order.iter().enumerate() {
        pos_in_order[ci] = idx;
    }

    let mut intervals = vec![(0usize, 0usize); n];
    for v in 0..n {
        let list = &v_cliques[v];
        if list.is_empty() {
            return IntervalRecognition {
                is_interval: false,
                clique_order: Vec::new(),
                intervals: Vec::new(),
            };
        }
        let mut lo = usize::MAX;
        let mut hi = 0usize;
        for &ci in list {
            let p = pos_in_order[ci];
            if p < lo {
                lo = p;
            }
            if p > hi {
                hi = p;
            }
        }
        // Consecutive-ones check: span must equal number of cliques containing v
        if hi - lo + 1 != list.len() {
            return IntervalRecognition {
                is_interval: false,
                clique_order: Vec::new(),
                intervals: Vec::new(),
            };
        }
        intervals[v] = (lo, hi);
    }

    // Exact 1D intersection model verification against graph adjacency
    for u in 0..n {
        let (lu, ru) = intervals[u];
        let mut adj_set = vec![false; n];
        for &v in &adj[u] {
            adj_set[v] = true;
        }
        for v in (u + 1)..n {
            let (lv, rv) = intervals[v];
            let intersects = lu.max(lv) <= ru.min(rv);
            if intersects != adj_set[v] {
                return IntervalRecognition {
                    is_interval: false,
                    clique_order: Vec::new(),
                    intervals: Vec::new(),
                };
            }
        }
    }

    IntervalRecognition {
        is_interval: true,
        clique_order: order,
        intervals,
    }
}
