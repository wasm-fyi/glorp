// Double Depth-First Search (DDFS) for Micali-Vazirani General Graph Matching.
//
// Given a bridge (bu, bv) at tenacity 2*i + 1, runs synchronized Red and Blue
// DFS traversals downward along alternating BFS predecessors until either:
//   1. Two distinct free vertices (r0, b0) at min_level == 0 are found
//      -> shortest augmenting path!
//   2. Both traversals collapse onto a single unique bottleneck vertex `b`
//      -> new blossom petal with bud `b` and bridge `(bu, bv)`!

use smallvec::SmallVec;

pub const NONE: usize = usize::MAX;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Side {
    Unvisited = 0,
    Red = 1,
    Blue = 2,
}

#[derive(Clone, Copy, Debug)]
pub struct DownStep {
    /// Vertex inside the parent sub-blossom where the predecessor edge exits.
    pub from_v: usize,
    /// Predecessor vertex (inside the child sub-blossom) reached by this edge.
    pub to_pred: usize,
    /// Base vertex of the parent sub-blossom at the time DDFS stepped down.
    pub parent_base: usize,
}

impl Default for DownStep {
    fn default() -> Self {
        Self {
            from_v: NONE,
            to_pred: NONE,
            parent_base: NONE,
        }
    }
}

pub enum DdfsOutcome {
    /// Found two distinct free (level 0) bases `r_free` and `b_free`.
    AugmentingPath { r_free: usize, b_free: usize },
    /// Found a unique bottleneck `bud`; `red_nodes` and `blue_nodes` are all
    /// bases strictly above `bud` that form the new petal.
    Bottleneck {
        bud: usize,
        red_nodes: Vec<usize>,
        blue_nodes: Vec<usize>,
    },
    /// Bridge already collapsed or blocked by erased vertices.
    NoAction,
}

/// Cross-edge recorded when one DDFS side sees a vertex currently on the opposite stack.
#[derive(Clone, Copy)]
struct CrossEdge {
    from_base: usize,
    from_v: usize,
    to_pred: usize,
    target_base: usize,
}

pub struct DdfsState {
    pub gen: u32,
    pub visit_gen: Vec<u32>,
    pub color: Vec<Side>,
    /// For each vertex `x` visited in this DDFS, records how DDFS stepped into `x`
    /// from its parent in its color's DFS tree.
    pub tree_parent: Vec<DownStep>,
    /// Active stack membership index (`NONE` if not on stack).
    pub r_pos: Vec<usize>,
    pub b_pos: Vec<usize>,
    /// Per-base predecessor scan cursor for the current DDFS.
    pub cursor: Vec<usize>,
    /// Vertices touched in the current DDFS (for fast O(|touched|) state cleanup).
    pub touched: Vec<usize>,
}

impl DdfsState {
    pub fn new(n: usize) -> Self {
        Self {
            gen: 0,
            visit_gen: vec![0; n],
            color: vec![Side::Unvisited; n],
            tree_parent: vec![DownStep::default(); n],
            r_pos: vec![NONE; n],
            b_pos: vec![NONE; n],
            cursor: vec![0; n],
            touched: Vec::with_capacity(n),
        }
    }

    pub fn reset_phase(&mut self) {
        self.gen = self.gen.wrapping_add(1);
        if self.gen == 0 {
            self.visit_gen.fill(0);
            self.gen = 1;
        }
    }

    #[inline]
    fn is_visited(&self, v: usize) -> bool {
        self.visit_gen[v] == self.gen
    }

    #[inline]
    fn mark(&mut self, v: usize, side: Side, step: DownStep) {
        if self.visit_gen[v] != self.gen {
            self.touched.push(v);
            self.cursor[v] = 0;
        }
        self.visit_gen[v] = self.gen;
        self.color[v] = side;
        self.tree_parent[v] = step;
    }

    /// Execute synchronized Red/Blue DDFS starting from bases `r_start` and `b_start`.
    pub fn run<FBase>(
        &mut self,
        r_start: usize,
        b_start: usize,
        min_level: &[i32],
        preds: &[SmallVec<[(usize, usize); 8]>],
        erased: &[bool],
        mut find_base: FBase,
    ) -> DdfsOutcome
    where
        FBase: FnMut(usize) -> usize,
    {
        if r_start == b_start || erased[r_start] || erased[b_start] {
            return DdfsOutcome::NoAction;
        }

        self.gen = self.gen.wrapping_add(1);
        if self.gen == 0 {
            self.visit_gen.fill(0);
            self.gen = 1;
        }
        self.touched.clear();

        let mut r_stack: Vec<usize> = Vec::with_capacity(64);
        let mut b_stack: Vec<usize> = Vec::with_capacity(64);
        let mut r_all: Vec<usize> = Vec::with_capacity(64);
        let mut b_all: Vec<usize> = Vec::with_capacity(64);

        // Cross-edges discovered from Blue -> Red stack and Red -> Blue stack
        let mut blue_to_red: Vec<CrossEdge> = Vec::new();
        let mut red_to_blue: Vec<CrossEdge> = Vec::new();

        self.mark(r_start, Side::Red, DownStep::default());
        self.mark(b_start, Side::Blue, DownStep::default());
        r_stack.push(r_start);
        b_stack.push(b_start);
        self.r_pos[r_start] = 0;
        self.b_pos[b_start] = 0;
        r_all.push(r_start);
        b_all.push(b_start);

        let mut center: usize = NONE;
        let mut center_owner: Side = Side::Unvisited;

        let outcome = loop {
            let r_top = *r_stack.last().unwrap();
            let b_top = *b_stack.last().unwrap();

            if min_level[r_top] == 0 && min_level[b_top] == 0 && r_top != b_top {
                break DdfsOutcome::AugmentingPath {
                    r_free: r_top,
                    b_free: b_top,
                };
            }

            // Always advance the deeper side (higher min_level); break ties toward Red
            // unless Red is already at level 0.
            let move_red = if min_level[r_top] == 0 {
                false
            } else if min_level[b_top] == 0 {
                true
            } else {
                min_level[r_top] >= min_level[b_top]
            };

            if move_red {
                let cur = r_top;
                let mut advanced = false;
                let plist = &preds[cur];
                while self.cursor[cur] < plist.len() {
                    let (exit_v, p) = plist[self.cursor[cur]];
                    self.cursor[cur] += 1;
                    if erased[exit_v] || erased[p] {
                        continue;
                    }
                    let pb = find_base(p);
                    if pb == cur || erased[pb] {
                        continue;
                    }
                    if !self.is_visited(pb) {
                        self.mark(
                            pb,
                            Side::Red,
                            DownStep {
                                from_v: exit_v,
                                to_pred: p,
                                parent_base: cur,
                            },
                        );
                        self.r_pos[pb] = r_stack.len();
                        r_stack.push(pb);
                        r_all.push(pb);
                        advanced = true;
                        break;
                    } else if self.color[pb] == Side::Blue && self.b_pos[pb] != NONE {
                        red_to_blue.push(CrossEdge {
                            from_base: cur,
                            from_v: exit_v,
                            to_pred: p,
                            target_base: pb,
                        });
                    }
                }

                if !advanced {
                    if r_stack.len() > 1 {
                        let popped = r_stack.pop().unwrap();
                        self.r_pos[popped] = NONE;
                    } else {
                        // Red exhausted! Check if Red has a cross-edge onto b_stack
                        // strictly below any existing center (or any vertex on b_stack).
                        let mut best_ce: Option<(usize, CrossEdge)> = None;
                        for &ce in &red_to_blue {
                            let idx = self.b_pos[ce.target_base];
                            if idx != NONE {
                                // Prefer deepest (highest index on b_stack) target
                                let is_better = match best_ce {
                                    None => true,
                                    Some((best_idx, _)) => idx > best_idx,
                                };
                                if is_better {
                                    best_ce = Some((idx, ce));
                                }
                            }
                        }

                        if let Some((t_idx, ce)) = best_ce {
                            let target = ce.target_base;
                            // If `target` is already the bottleneck center pinned on Blue,
                            // BOTH sides are exhausted at `center` -> Bottleneck!
                            if center_owner == Side::Blue && target == center && t_idx == 0 {
                                break DdfsOutcome::Bottleneck {
                                    bud: center,
                                    red_nodes: r_all,
                                    blue_nodes: b_all,
                                };
                            }

                            // Unwind Blue stack strictly below `target` so Red can take `target`
                            // and Blue can backtrack above `target` to search for an alternate path!
                            while b_stack.len() > t_idx + 1 {
                                let popped = b_stack.pop().unwrap();
                                self.b_pos[popped] = NONE;
                                // Release unwound nodes below `target` back to unvisited so
                                // Red can explore through them from `target`.
                                self.visit_gen[popped] = 0;
                                self.color[popped] = Side::Unvisited;
                                self.cursor[popped] = 0;
                            }
                            // Pop `target` from Blue stack and hand it to Red as the new center
                            let popped_t = b_stack.pop().unwrap();
                            self.b_pos[popped_t] = NONE;

                            // Clear stale Red stack and set Red to start at `target`
                            while let Some(p) = r_stack.pop() {
                                self.r_pos[p] = NONE;
                            }
                            center = target;
                            center_owner = Side::Red;
                            // Preserve Red's entry step into `target` for path reconstruction
                            self.color[target] = Side::Red;
                            self.tree_parent[target] = DownStep {
                                from_v: ce.from_v,
                                to_pred: ce.to_pred,
                                parent_base: ce.from_base,
                            };
                            self.r_pos[target] = 0;
                            r_stack.push(target);
                            r_all.push(target);

                            if b_stack.is_empty() {
                                // Blue had nothing above `target` -> `target` IS the bottleneck!
                                break DdfsOutcome::Bottleneck {
                                    bud: target,
                                    red_nodes: r_all,
                                    blue_nodes: b_all,
                                };
                            }
                        } else if center != NONE {
                            break DdfsOutcome::Bottleneck {
                                bud: center,
                                red_nodes: r_all,
                                blue_nodes: b_all,
                            };
                        } else {
                            break DdfsOutcome::NoAction;
                        }
                    }
                }
            } else {
                // Move Blue
                let cur = b_top;
                let mut advanced = false;
                let plist = &preds[cur];
                while self.cursor[cur] < plist.len() {
                    let (exit_v, p) = plist[self.cursor[cur]];
                    self.cursor[cur] += 1;
                    if erased[exit_v] || erased[p] {
                        continue;
                    }
                    let pb = find_base(p);
                    if pb == cur || erased[pb] {
                        continue;
                    }
                    if !self.is_visited(pb) {
                        self.mark(
                            pb,
                            Side::Blue,
                            DownStep {
                                from_v: exit_v,
                                to_pred: p,
                                parent_base: cur,
                            },
                        );
                        self.b_pos[pb] = b_stack.len();
                        b_stack.push(pb);
                        b_all.push(pb);
                        advanced = true;
                        break;
                    } else if self.color[pb] == Side::Red && self.r_pos[pb] != NONE {
                        blue_to_red.push(CrossEdge {
                            from_base: cur,
                            from_v: exit_v,
                            to_pred: p,
                            target_base: pb,
                        });
                    }
                }

                if !advanced {
                    if b_stack.len() > 1 {
                        let popped = b_stack.pop().unwrap();
                        self.b_pos[popped] = NONE;
                    } else {
                        // Blue exhausted! Find deepest cross-edge onto r_stack.
                        let mut best_ce: Option<(usize, CrossEdge)> = None;
                        for &ce in &blue_to_red {
                            let idx = self.r_pos[ce.target_base];
                            if idx != NONE {
                                let is_better = match best_ce {
                                    None => true,
                                    Some((best_idx, _)) => idx > best_idx,
                                };
                                if is_better {
                                    best_ce = Some((idx, ce));
                                }
                            }
                        }

                        if let Some((t_idx, ce)) = best_ce {
                            let target = ce.target_base;
                            if center_owner == Side::Red && target == center && t_idx == 0 {
                                break DdfsOutcome::Bottleneck {
                                    bud: center,
                                    red_nodes: r_all,
                                    blue_nodes: b_all,
                                };
                            }

                            // Unwind Red stack strictly below `target`
                            while r_stack.len() > t_idx + 1 {
                                let popped = r_stack.pop().unwrap();
                                self.r_pos[popped] = NONE;
                                self.visit_gen[popped] = 0;
                                self.color[popped] = Side::Unvisited;
                                self.cursor[popped] = 0;
                            }
                            let popped_t = r_stack.pop().unwrap();
                            self.r_pos[popped_t] = NONE;

                            while let Some(p) = b_stack.pop() {
                                self.b_pos[p] = NONE;
                            }
                            center = target;
                            center_owner = Side::Blue;
                            self.color[target] = Side::Blue;
                            self.tree_parent[target] = DownStep {
                                from_v: ce.from_v,
                                to_pred: ce.to_pred,
                                parent_base: ce.from_base,
                            };
                            self.b_pos[target] = 0;
                            b_stack.push(target);
                            b_all.push(target);

                            if r_stack.is_empty() {
                                break DdfsOutcome::Bottleneck {
                                    bud: target,
                                    red_nodes: r_all,
                                    blue_nodes: b_all,
                                };
                            }
                        } else if center != NONE {
                            break DdfsOutcome::Bottleneck {
                                bud: center,
                                red_nodes: r_all,
                                blue_nodes: b_all,
                            };
                        } else {
                            break DdfsOutcome::NoAction;
                        }
                    }
                }
            }
        };

        // Clean up stack position markers in O(|r_stack| + |b_stack|)
        for &v in &r_stack {
            self.r_pos[v] = NONE;
        }
        for &v in &b_stack {
            self.b_pos[v] = NONE;
        }

        outcome
    }
}
