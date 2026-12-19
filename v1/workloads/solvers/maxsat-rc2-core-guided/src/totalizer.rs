use alloc::vec;
use alloc::vec::Vec;

use crate::lit::Lit;
use crate::sat::SatSolver;

struct TotNode {
    left: Option<usize>,
    right: Option<usize>,
    max_val: usize,
    outputs: Vec<Lit>,
    encoded_bound: usize,
}

/// Incremental Totalizer cardinality tree (Bailleux & Boufkhad / Martins et al.).
/// Lazily emits clauses for `sum(inputs) >= k => outputs[k - 1]` as the bound increases.
pub struct IncrementalTotalizer {
    nodes: Vec<TotNode>,
    root: usize,
    pub clauses_added: u64,
    pub aux_vars_added: u64,
}

impl IncrementalTotalizer {
    /// Build a balanced binary totalizer tree over `inputs` and encode up to `init_bound`.
    pub fn new(sat: &mut SatSolver, inputs: &[Lit], init_bound: usize) -> Self {
        let mut tot = Self {
            nodes: Vec::with_capacity(inputs.len() * 2),
            root: 0,
            clauses_added: 0,
            aux_vars_added: 0,
        };
        tot.root = tot.build_tree(inputs);
        tot.increase_bound(sat, init_bound);
        tot
    }

    fn build_tree(&mut self, inputs: &[Lit]) -> usize {
        if inputs.len() == 1 {
            let id = self.nodes.len();
            self.nodes.push(TotNode {
                left: None,
                right: None,
                max_val: 1,
                outputs: vec![inputs[0]],
                encoded_bound: 1,
            });
            return id;
        }
        let mid = inputs.len() / 2;
        let left = self.build_tree(&inputs[..mid]);
        let right = self.build_tree(&inputs[mid..]);
        let max_val = self.nodes[left].max_val + self.nodes[right].max_val;
        let id = self.nodes.len();
        self.nodes.push(TotNode {
            left: Some(left),
            right: Some(right),
            max_val,
            outputs: Vec::new(),
            encoded_bound: 0,
        });
        id
    }

    #[inline]
    pub fn max_bound(&self) -> usize {
        self.nodes[self.root].max_val
    }

    #[inline]
    pub fn current_bound(&self) -> usize {
        self.nodes[self.root].encoded_bound
    }

    /// Returns output literal `o_{k}` representing `sum(inputs) >= k + 1` (0-indexed).
    #[inline]
    pub fn output(&self, k: usize) -> Lit {
        self.nodes[self.root].outputs[k]
    }

    /// Incrementally expand encoding up to `new_bound` (clamped to `max_bound()`).
    pub fn increase_bound(&mut self, sat: &mut SatSolver, new_bound: usize) {
        let root = self.root;
        self.ensure_node_bound(sat, root, new_bound);
    }

    fn ensure_node_bound(&mut self, sat: &mut SatSolver, id: usize, req_bound: usize) {
        let max_val = self.nodes[id].max_val;
        let target = req_bound.min(max_val);
        let old = self.nodes[id].encoded_bound;
        if target <= old {
            return;
        }
        let (left_id, right_id) = match (self.nodes[id].left, self.nodes[id].right) {
            (Some(l), Some(r)) => (l, r),
            _ => return, // Leaf already encoded at bound 1
        };

        self.ensure_node_bound(sat, left_id, target);
        self.ensure_node_bound(sat, right_id, target);

        // Allocate fresh unary output variables for (old..target)
        for _ in old..target {
            let v = sat.new_var();
            self.nodes[id].outputs.push(Lit::pos(v));
            self.aux_vars_added += 1;
        }

        let l_max = self.nodes[left_id].encoded_bound;
        let r_max = self.nodes[right_id].encoded_bound;

        // Emit incremental linking clauses for sums in (old + 1 ..= target)
        for a in 0..=l_max {
            let b_min = if a <= old { old + 1 - a } else { 0 };
            let b_max = if a < target {
                r_max.min(target - a)
            } else {
                0
            };
            if b_min > b_max {
                continue;
            }
            for b in b_min..=b_max {
                let s = a + b;
                if s <= old || s > target {
                    continue;
                }
                let out_lit = self.nodes[id].outputs[s - 1];
                if a == 0 {
                    let rl = self.nodes[right_id].outputs[b - 1];
                    sat.add_clause(&[rl.not(), out_lit]);
                } else if b == 0 {
                    let ll = self.nodes[left_id].outputs[a - 1];
                    sat.add_clause(&[ll.not(), out_lit]);
                } else {
                    let ll = self.nodes[left_id].outputs[a - 1];
                    let rl = self.nodes[right_id].outputs[b - 1];
                    sat.add_clause(&[ll.not(), rl.not(), out_lit]);
                }
                self.clauses_added += 1;
            }
        }

        // Unary monotonicity clauses: (~o_s v o_{s-1}) for propagation strength
        let start_mono = if old == 0 { 1 } else { old };
        for s in start_mono..target {
            let hi = self.nodes[id].outputs[s];
            let lo = self.nodes[id].outputs[s - 1];
            sat.add_clause(&[hi.not(), lo]);
            self.clauses_added += 1;
        }

        self.nodes[id].encoded_bound = target;
    }
}
