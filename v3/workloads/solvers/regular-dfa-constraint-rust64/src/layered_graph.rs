use alloc::vec;
use alloc::vec::Vec;

use crate::dfa::{Dfa, DEAD_STATE};

/// Pesant's layered unrolled DFA graph for a sequence of `seq_len` finite-domain variables.
/// Nodes are `(layer, state)` for layer in `0..=seq_len` and state in `0..dfa.num_states`.
/// Arcs connect `(i, q) --val--> (i+1, dfa.step(q, val))` when active.
#[derive(Clone)]
pub struct LayeredDfaGraph {
    pub seq_len: usize,
    pub num_states: usize,
    pub sigma: usize,
    /// Node alive flag: `(seq_len + 1) * num_states`
    pub node_alive: Vec<u8>,
    /// In-degree & out-degree of each node `(i, q)`
    pub in_deg: Vec<u16>,
    pub out_deg: Vec<u16>,
    /// Arc alive flag: `seq_len * num_states * sigma`
    pub arc_alive: Vec<u8>,
    /// Support count of value `v` at layer `i`: `seq_len * sigma`
    pub val_support: Vec<u16>,
    /// Reverse adjacency list per node `(i+1, q')`: list of `(prev_state, sym)`
    pub rev_arcs: Vec<Vec<(u16, u8)>>,
}

#[derive(Clone)]
pub struct GraphCheckpoint {
    pub node_alive: Vec<u8>,
    pub in_deg: Vec<u16>,
    pub out_deg: Vec<u16>,
    pub arc_alive: Vec<u8>,
    pub val_support: Vec<u16>,
}

impl LayeredDfaGraph {
    pub fn build(dfa: &Dfa, domains: &[u32]) -> Option<Self> {
        let seq_len = domains.len();
        let num_states = dfa.num_states;
        let sigma = dfa.alphabet_size;
        let num_nodes = (seq_len + 1) * num_states;

        // Forward reachability from (0, start)
        let mut fwd = vec![false; num_nodes];
        fwd[dfa.start as usize] = true;
        for i in 0..seq_len {
            let dom = domains[i];
            for q in 0..num_states {
                if !fwd[i * num_states + q] {
                    continue;
                }
                for v in 0..sigma {
                    if (dom & (1u32 << v)) == 0 {
                        continue;
                    }
                    let nq = dfa.step(q as u16, v);
                    if nq != DEAD_STATE {
                        fwd[(i + 1) * num_states + nq as usize] = true;
                    }
                }
            }
        }

        // Backward reachability from accepting states at layer `seq_len`
        let mut bwd = vec![false; num_nodes];
        let mut any_accept = false;
        for q in dfa.accepting.ones() {
            if fwd[seq_len * num_states + q] {
                bwd[seq_len * num_states + q] = true;
                any_accept = true;
            }
        }
        if !any_accept {
            return None;
        }

        for i in (0..seq_len).rev() {
            let dom = domains[i];
            for q in 0..num_states {
                if !fwd[i * num_states + q] {
                    continue;
                }
                for v in 0..sigma {
                    if (dom & (1u32 << v)) == 0 {
                        continue;
                    }
                    let nq = dfa.step(q as u16, v);
                    if nq != DEAD_STATE && bwd[(i + 1) * num_states + nq as usize] {
                        bwd[i * num_states + q] = true;
                        break;
                    }
                }
            }
        }

        if !bwd[dfa.start as usize] {
            return None;
        }

        let mut node_alive = vec![0u8; num_nodes];
        for idx in 0..num_nodes {
            if fwd[idx] && bwd[idx] {
                node_alive[idx] = 1;
            }
        }

        let mut in_deg = vec![0u16; num_nodes];
        let mut out_deg = vec![0u16; num_nodes];
        let mut arc_alive = vec![0u8; seq_len * num_states * sigma];
        let mut val_support = vec![0u16; seq_len * sigma];
        let mut rev_arcs = vec![Vec::new(); num_nodes];

        for i in 0..seq_len {
            let dom = domains[i];
            for q in 0..num_states {
                let u_idx = i * num_states + q;
                if node_alive[u_idx] == 0 {
                    continue;
                }
                for v in 0..sigma {
                    if (dom & (1u32 << v)) == 0 {
                        continue;
                    }
                    let nq = dfa.step(q as u16, v);
                    if nq == DEAD_STATE {
                        continue;
                    }
                    let v_idx = (i + 1) * num_states + nq as usize;
                    if node_alive[v_idx] == 0 {
                        continue;
                    }
                    let a_idx = (i * num_states + q) * sigma + v;
                    arc_alive[a_idx] = 1;
                    out_deg[u_idx] += 1;
                    in_deg[v_idx] += 1;
                    val_support[i * sigma + v] += 1;
                    rev_arcs[v_idx].push((q as u16, v as u8));
                }
            }
        }

        Some(LayeredDfaGraph {
            seq_len,
            num_states,
            sigma,
            node_alive,
            in_deg,
            out_deg,
            arc_alive,
            val_support,
            rev_arcs,
        })
    }

    pub fn new_checkpoint(&self) -> GraphCheckpoint {
        GraphCheckpoint {
            node_alive: self.node_alive.clone(),
            in_deg: self.in_deg.clone(),
            out_deg: self.out_deg.clone(),
            arc_alive: self.arc_alive.clone(),
            val_support: self.val_support.clone(),
        }
    }

    pub fn save_into(&self, cp: &mut GraphCheckpoint) {
        cp.node_alive.copy_from_slice(&self.node_alive);
        cp.in_deg.copy_from_slice(&self.in_deg);
        cp.out_deg.copy_from_slice(&self.out_deg);
        cp.arc_alive.copy_from_slice(&self.arc_alive);
        cp.val_support.copy_from_slice(&self.val_support);
    }

    pub fn restore(&mut self, cp: &GraphCheckpoint) {
        self.node_alive.copy_from_slice(&cp.node_alive);
        self.in_deg.copy_from_slice(&cp.in_deg);
        self.out_deg.copy_from_slice(&cp.out_deg);
        self.arc_alive.copy_from_slice(&cp.arc_alive);
        self.val_support.copy_from_slice(&cp.val_support);
    }

    /// Synchronizes the layered graph with current variable domains and prunes unsupported values.
    /// Returns `Err(())` if any domain becomes empty or the root/accept path collapses,
    /// otherwise returns `Ok(pruned_values_count)`.
    pub fn propagate(
        &mut self,
        dfa: &Dfa,
        domains: &mut [u32],
        kill_nodes_fwd: &mut Vec<(usize, usize)>,
        kill_nodes_bwd: &mut Vec<(usize, usize)>,
    ) -> Result<usize, ()> {
        kill_nodes_fwd.clear();
        kill_nodes_bwd.clear();
        let mut pruned_vals = 0usize;

        // 1. Remove any arc whose label `v` was removed from `domains[i]`
        for i in 0..self.seq_len {
            let dom = domains[i];
            for v in 0..self.sigma {
                if (dom & (1u32 << v)) != 0 || self.val_support[i * self.sigma + v] == 0 {
                    continue;
                }
                for q in 0..self.num_states {
                    let a_idx = (i * self.num_states + q) * self.sigma + v;
                    if self.arc_alive[a_idx] == 0 {
                        continue;
                    }
                    self.arc_alive[a_idx] = 0;
                    self.val_support[i * self.sigma + v] -= 1;

                    let u_idx = i * self.num_states + q;
                    self.out_deg[u_idx] -= 1;
                    if self.out_deg[u_idx] == 0 && self.node_alive[u_idx] != 0 {
                        kill_nodes_bwd.push((i, q));
                    }

                    let nq = dfa.step(q as u16, v) as usize;
                    let v_idx = (i + 1) * self.num_states + nq;
                    self.in_deg[v_idx] -= 1;
                    if self.in_deg[v_idx] == 0 && self.node_alive[v_idx] != 0 {
                        kill_nodes_fwd.push((i + 1, nq));
                    }
                }
            }
        }

        // 2. Propagate forward (nodes with in_deg == 0) & backward (nodes with out_deg == 0)
        while !kill_nodes_fwd.is_empty() || !kill_nodes_bwd.is_empty() {
            while let Some((layer, q)) = kill_nodes_fwd.pop() {
                let u_idx = layer * self.num_states + q;
                if self.node_alive[u_idx] == 0 {
                    continue;
                }
                self.node_alive[u_idx] = 0;
                if layer < self.seq_len {
                    for v in 0..self.sigma {
                        let a_idx = (layer * self.num_states + q) * self.sigma + v;
                        if self.arc_alive[a_idx] == 0 {
                            continue;
                        }
                        self.arc_alive[a_idx] = 0;
                        self.val_support[layer * self.sigma + v] -= 1;
                        self.out_deg[u_idx] -= 1;

                        let nq = dfa.step(q as u16, v) as usize;
                        let v_idx = (layer + 1) * self.num_states + nq;
                        self.in_deg[v_idx] -= 1;
                        if self.in_deg[v_idx] == 0 && self.node_alive[v_idx] != 0 {
                            kill_nodes_fwd.push((layer + 1, nq));
                        }
                    }
                }
            }

            while let Some((layer, q)) = kill_nodes_bwd.pop() {
                let v_idx = layer * self.num_states + q;
                if self.node_alive[v_idx] == 0 {
                    continue;
                }
                self.node_alive[v_idx] = 0;
                if layer > 0 {
                    for idx in 0..self.rev_arcs[v_idx].len() {
                        let (pq, sym) = self.rev_arcs[v_idx][idx];
                        let pq_usize = pq as usize;
                        let sym_usize = sym as usize;
                        let a_idx = ((layer - 1) * self.num_states + pq_usize) * self.sigma + sym_usize;
                        if self.arc_alive[a_idx] == 0 {
                            continue;
                        }
                        self.arc_alive[a_idx] = 0;
                        self.val_support[(layer - 1) * self.sigma + sym_usize] -= 1;
                        self.in_deg[v_idx] -= 1;

                        let u_idx = (layer - 1) * self.num_states + pq_usize;
                        self.out_deg[u_idx] -= 1;
                        if self.out_deg[u_idx] == 0 && self.node_alive[u_idx] != 0 {
                            kill_nodes_bwd.push((layer - 1, pq_usize));
                        }
                    }
                }
            }
        }

        // 3. Prune unsupported values from variable domains
        for i in 0..self.seq_len {
            let mut dom = domains[i];
            for v in 0..self.sigma {
                let bit = 1u32 << v;
                if (dom & bit) != 0 && self.val_support[i * self.sigma + v] == 0 {
                    dom &= !bit;
                    pruned_vals += 1;
                }
            }
            if dom == 0 {
                return Err(());
            }
            domains[i] = dom;
        }

        Ok(pruned_vals)
    }
}
