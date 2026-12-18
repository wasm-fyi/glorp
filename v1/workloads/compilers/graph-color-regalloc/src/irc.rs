use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::interference::{InterferenceGraph, MoveState};
use crate::ir::{InstKind, MachFunc, RegId};
use crate::liveness::LivenessInfo;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum NodeSet {
    Precolored,
    Initial,
    SimplifyWorklist,
    FreezeWorklist,
    SpillWorklist,
    SpilledNodes,
    CoalescedNodes,
    ColoredNodes,
    SelectStack,
}

#[derive(Clone, Debug, Default)]
pub struct IrcRoundStats {
    pub total_moves: u32,
    pub coalesced_moves: u32,
    pub constrained_moves: u32,
    pub frozen_moves: u32,
    pub spilled_count: u32,
    pub edges_added: u32,
}

pub struct IrcResult {
    pub color: Vec<RegId>,
    pub spilled_nodes: Vec<usize>,
    pub stats: IrcRoundStats,
}

/// Complete Appel & George Iterated Register Coalescing (Chaitin-Briggs) solver
pub struct IrcAllocator<'a> {
    func: &'a MachFunc,
    liveness: &'a LivenessInfo,
    graph: InterferenceGraph,
    node_set: Vec<NodeSet>,
    simplify_wl: Vec<usize>,
    freeze_wl: Vec<usize>,
    spill_wl: Vec<usize>,
    worklist_moves: Vec<usize>,
    select_stack: Vec<usize>,
    coalesced_nodes: Vec<usize>,
    spilled_nodes: Vec<usize>,
    alias: Vec<usize>,
    color: Vec<RegId>,
    stats: IrcRoundStats,
}

impl<'a> IrcAllocator<'a> {
    pub fn run(func: &'a MachFunc, liveness: &'a LivenessInfo) -> IrcResult {
        let n = func.num_regs;
        let k = func.arch.num_phys;
        let mut node_set = vec![NodeSet::Initial; n];
        let mut color = vec![u32::MAX; n];
        let mut alias = Vec::with_capacity(n);
        for i in 0..n {
            alias.push(i);
            if i < k {
                node_set[i] = NodeSet::Precolored;
                color[i] = i as RegId;
            }
        }

        let mut alloc = Self {
            func,
            liveness,
            graph: InterferenceGraph::new(n, k),
            node_set,
            simplify_wl: Vec::new(),
            freeze_wl: Vec::new(),
            spill_wl: Vec::new(),
            worklist_moves: Vec::new(),
            select_stack: Vec::new(),
            coalesced_nodes: Vec::new(),
            spilled_nodes: Vec::new(),
            alias,
            color,
            stats: IrcRoundStats::default(),
        };

        alloc.build();
        alloc.make_worklist();

        loop {
            if !alloc.simplify_wl.is_empty() {
                alloc.simplify();
            } else if !alloc.worklist_moves.is_empty() {
                alloc.coalesce();
            } else if !alloc.freeze_wl.is_empty() {
                alloc.freeze();
            } else if !alloc.spill_wl.is_empty() {
                alloc.select_spill();
            } else {
                break;
            }
        }

        alloc.assign_colors();
        alloc.stats.spilled_count = alloc.spilled_nodes.len() as u32;

        IrcResult {
            color: alloc.color,
            spilled_nodes: alloc.spilled_nodes,
            stats: alloc.stats,
        }
    }

    fn build(&mut self) {
        let nr = self.func.num_regs;
        let np = self.func.arch.num_phys;
        let mut live = FixedBitSet::with_capacity(nr);
        let mut defs_buf: SmallVec<[RegId; 16]> = SmallVec::new();
        let mut uses_buf: SmallVec<[RegId; 8]> = SmallVec::new();

        for (bi, bb) in self.func.blocks.iter().enumerate() {
            live.clone_from(&self.liveness.live_out[bi]);
            for inst in bb.insts.iter().rev() {
                inst.defs(np, &mut defs_buf);
                inst.uses(&mut uses_buf);

                if let InstKind::Move { dst, src } = *inst {
                    let du = dst as usize;
                    let su = src as usize;
                    if du != su {
                        live.set(su, false);
                        let mid = self.graph.add_move(du, su);
                        self.worklist_moves.push(mid);
                        self.stats.total_moves += 1;
                    }
                }

                for &d in &defs_buf {
                    live.insert(d as usize);
                }

                for &d in &defs_buf {
                    let du = d as usize;
                    for l in live.ones() {
                        if !self.graph.has_edge(du, l) && du != l {
                            self.stats.edges_added += 1;
                        }
                        self.graph.add_edge(du, l);
                    }
                }

                for &d in &defs_buf {
                    live.set(d as usize, false);
                }
                for &u in &uses_buf {
                    live.insert(u as usize);
                }
            }
        }
    }

    #[inline]
    fn is_removed(&self, n: usize) -> bool {
        matches!(self.node_set[n], NodeSet::SelectStack | NodeSet::CoalescedNodes)
    }

    fn move_related(&self, n: usize) -> bool {
        for &m in &self.graph.move_list[n] {
            if matches!(self.graph.moves[m].state, MoveState::Worklist | MoveState::Active) {
                return true;
            }
        }
        false
    }

    fn make_worklist(&mut self) {
        let k = self.graph.k;
        for n in k..self.graph.n {
            if self.graph.degree[n] >= k {
                self.node_set[n] = NodeSet::SpillWorklist;
                self.spill_wl.push(n);
            } else if self.move_related(n) {
                self.node_set[n] = NodeSet::FreezeWorklist;
                self.freeze_wl.push(n);
            } else {
                self.node_set[n] = NodeSet::SimplifyWorklist;
                self.simplify_wl.push(n);
            }
        }
    }

    fn simplify(&mut self) {
        while let Some(n) = self.simplify_wl.pop() {
            if self.node_set[n] != NodeSet::SimplifyWorklist {
                continue;
            }
            self.node_set[n] = NodeSet::SelectStack;
            self.select_stack.push(n);
            let adj_len = self.graph.adj_list[n].len();
            for i in 0..adj_len {
                let m = self.graph.adj_list[n][i];
                if !self.is_removed(m) {
                    self.decrement_degree(m);
                }
            }
            break;
        }
    }

    fn decrement_degree(&mut self, m: usize) {
        if self.node_set[m] == NodeSet::Precolored {
            return;
        }
        let d = self.graph.degree[m];
        if d == 0 {
            return;
        }
        self.graph.degree[m] = d - 1;
        if d == self.graph.k {
            // Enable moves on m and all its active neighbors
            let mut nodes: SmallVec<[usize; 32]> = SmallVec::new();
            nodes.push(m);
            for &t in &self.graph.adj_list[m] {
                if !self.is_removed(t) {
                    nodes.push(t);
                }
            }
            self.enable_moves(&nodes);
            if self.node_set[m] == NodeSet::SpillWorklist {
                if self.move_related(m) {
                    self.node_set[m] = NodeSet::FreezeWorklist;
                    self.freeze_wl.push(m);
                } else {
                    self.node_set[m] = NodeSet::SimplifyWorklist;
                    self.simplify_wl.push(m);
                }
            }
        }
    }

    fn enable_moves(&mut self, nodes: &[usize]) {
        for &n in nodes {
            for &m in &self.graph.move_list[n] {
                if self.graph.moves[m].state == MoveState::Active {
                    self.graph.moves[m].state = MoveState::Worklist;
                    self.worklist_moves.push(m);
                }
            }
        }
    }

    fn get_alias(&mut self, mut n: usize) -> usize {
        while self.node_set[n] == NodeSet::CoalescedNodes {
            let next = self.alias[n];
            if self.node_set[next] == NodeSet::CoalescedNodes {
                self.alias[n] = self.alias[next];
            }
            n = next;
        }
        n
    }

    fn add_worklist(&mut self, u: usize) {
        if self.node_set[u] != NodeSet::Precolored
            && !self.move_related(u)
            && self.graph.degree[u] < self.graph.k
        {
            if self.node_set[u] == NodeSet::FreezeWorklist {
                self.node_set[u] = NodeSet::SimplifyWorklist;
                self.simplify_wl.push(u);
            }
        }
    }

    /// George's conservative coalescing criterion for precolored register r and virtual v
    fn george_ok(&self, v: usize, r: usize) -> bool {
        let k = self.graph.k;
        for &t in &self.graph.adj_list[v] {
            if self.is_removed(t) {
                continue;
            }
            let ok = self.graph.degree[t] < k
                || self.node_set[t] == NodeSet::Precolored
                || self.graph.has_edge(t, r);
            if !ok {
                return false;
            }
        }
        true
    }

    /// Briggs's conservative coalescing criterion for two virtual temps u and v
    fn conservative_briggs(&self, u: usize, v: usize) -> bool {
        let k = self.graph.k;
        let mut high_deg = 0usize;
        let mut seen: SmallVec<[usize; 64]> = SmallVec::new();

        for &n in self.graph.adj_list[u].iter().chain(self.graph.adj_list[v].iter()) {
            if self.is_removed(n) || n == u || n == v {
                continue;
            }
            if seen.contains(&n) {
                continue;
            }
            seen.push(n);
            // If n is adjacent to BOTH u and v, coalescing reduces n's degree by 1!
            let eff_deg = if self.graph.has_edge(n, u) && self.graph.has_edge(n, v) && self.node_set[n] != NodeSet::Precolored {
                self.graph.degree[n].saturating_sub(1)
            } else {
                self.graph.degree[n]
            };
            if eff_deg >= k {
                high_deg += 1;
                if high_deg >= k {
                    return false;
                }
            }
        }
        true
    }

    fn coalesce(&mut self) {
        while let Some(m) = self.worklist_moves.pop() {
            if self.graph.moves[m].state != MoveState::Worklist {
                continue;
            }
            let x = self.get_alias(self.graph.moves[m].dst);
            let y = self.get_alias(self.graph.moves[m].src);
            let (u, v) = if self.node_set[y] == NodeSet::Precolored {
                (y, x)
            } else {
                (x, y)
            };

            if u == v {
                self.graph.moves[m].state = MoveState::Coalesced;
                self.stats.coalesced_moves += 1;
                self.add_worklist(u);
            } else if self.node_set[v] == NodeSet::Precolored || self.graph.has_edge(u, v) {
                self.graph.moves[m].state = MoveState::Constrained;
                self.stats.constrained_moves += 1;
                self.add_worklist(u);
                self.add_worklist(v);
            } else {
                let can_coalesce = if self.node_set[u] == NodeSet::Precolored {
                    self.george_ok(v, u)
                } else {
                    self.conservative_briggs(u, v)
                };
                if can_coalesce {
                    self.graph.moves[m].state = MoveState::Coalesced;
                    self.stats.coalesced_moves += 1;
                    self.combine(u, v);
                    self.add_worklist(u);
                } else {
                    self.graph.moves[m].state = MoveState::Active;
                }
            }
            break;
        }
    }

    fn combine(&mut self, u: usize, v: usize) {
        self.node_set[v] = NodeSet::CoalescedNodes;
        self.coalesced_nodes.push(v);
        self.alias[v] = u;

        // Merge move_list[v] into move_list[u]
        let v_moves = self.graph.move_list[v].clone();
        for mid in v_moves {
            if !self.graph.move_list[u].contains(&mid) {
                self.graph.move_list[u].push(mid);
            }
        }
        self.enable_moves(&[v]);

        let adj_v = self.graph.adj_list[v].clone();
        for t in adj_v {
            if !self.is_removed(t) {
                self.graph.add_edge(t, u);
                self.decrement_degree(t);
            }
        }
        if self.graph.degree[u] >= self.graph.k && self.node_set[u] == NodeSet::FreezeWorklist {
            self.node_set[u] = NodeSet::SpillWorklist;
            self.spill_wl.push(u);
        }
    }

    fn freeze(&mut self) {
        // Pick lowest-degree active node in freeze_wl
        let mut best_idx = None;
        let mut best_deg = usize::MAX;
        for (i, &u) in self.freeze_wl.iter().enumerate() {
            if self.node_set[u] == NodeSet::FreezeWorklist && self.graph.degree[u] < best_deg {
                best_deg = self.graph.degree[u];
                best_idx = Some(i);
            }
        }
        if let Some(idx) = best_idx {
            let u = self.freeze_wl.swap_remove(idx);
            self.node_set[u] = NodeSet::SimplifyWorklist;
            self.simplify_wl.push(u);
            self.freeze_moves(u);
        } else {
            self.freeze_wl.clear();
        }
    }

    fn freeze_moves(&mut self, u: usize) {
        let u_moves = self.graph.move_list[u].clone();
        for m in u_moves {
            if !matches!(self.graph.moves[m].state, MoveState::Worklist | MoveState::Active) {
                continue;
            }
            let x = self.get_alias(self.graph.moves[m].dst);
            let y = self.get_alias(self.graph.moves[m].src);
            let v = if y == self.get_alias(u) { x } else { y };
            self.graph.moves[m].state = MoveState::Frozen;
            self.stats.frozen_moves += 1;
            if self.node_set[v] == NodeSet::FreezeWorklist
                && !self.move_related(v)
                && self.graph.degree[v] < self.graph.k
            {
                self.node_set[v] = NodeSet::SimplifyWorklist;
                self.simplify_wl.push(v);
            }
        }
    }

    fn select_spill(&mut self) {
        // Choose node minimizing spill_cost / degree, strongly avoiding cannot_spill temps
        let mut best_idx = None;
        let mut best_cannot = true;
        let mut best_cost_num: u64 = u64::MAX;
        let mut best_cost_den: u64 = 1;

        for (i, &m) in self.spill_wl.iter().enumerate() {
            if self.node_set[m] != NodeSet::SpillWorklist {
                continue;
            }
            let cannot = self.func.cannot_spill.contains(m);
            let cost = self.liveness.spill_cost[m].max(1);
            let deg = (self.graph.degree[m] as u64).max(1);

            let better = if best_idx.is_none() {
                true
            } else if cannot != best_cannot {
                !cannot
            } else {
                // Compare cost/deg < best_cost_num/best_cost_den via u128 cross-multiplication
                (cost as u128) * (best_cost_den as u128)
                    < (best_cost_num as u128) * (deg as u128)
            };
            if better {
                best_idx = Some(i);
                best_cannot = cannot;
                best_cost_num = cost;
                best_cost_den = deg;
            }
        }

        if let Some(idx) = best_idx {
            let m = self.spill_wl.swap_remove(idx);
            self.node_set[m] = NodeSet::SimplifyWorklist;
            self.simplify_wl.push(m);
            self.freeze_moves(m);
        } else {
            self.spill_wl.clear();
        }
    }

    fn assign_colors(&mut self) {
        let k = self.graph.k;
        let full_mask: u32 = if k >= 32 { u32::MAX } else { (1u32 << k) - 1 };

        while let Some(n) = self.select_stack.pop() {
            let mut avail = full_mask;
            let adj_len = self.graph.adj_list[n].len();
            for i in 0..adj_len {
                let w = self.graph.adj_list[n][i];
                let aw = self.get_alias(w);
                if matches!(self.node_set[aw], NodeSet::ColoredNodes | NodeSet::Precolored) {
                    let c = self.color[aw];
                    if (c as usize) < k {
                        avail &= !(1u32 << c);
                    }
                }
            }

            if avail == 0 {
                self.node_set[n] = NodeSet::SpilledNodes;
                self.spilled_nodes.push(n);
            } else {
                self.node_set[n] = NodeSet::ColoredNodes;
                // Biased coloring:
                // 1) Prefer a color already assigned to a frozen move partner
                let mut chosen = u32::MAX;
                let mv_len = self.graph.move_list[n].len();
                for i in 0..mv_len {
                    let mid = self.graph.move_list[n][i];
                    let mv = self.graph.moves[mid];
                    let partner = if self.get_alias(mv.dst) == n {
                        self.get_alias(mv.src)
                    } else {
                        self.get_alias(mv.dst)
                    };
                    let pc = self.color[partner];
                    if (pc as usize) < k && (avail & (1u32 << pc)) != 0 {
                        chosen = pc;
                        break;
                    }
                }
                // 2) Otherwise prefer callee-saved if live across a call, else caller-saved
                if chosen == u32::MAX {
                    let pref_mask = if self.liveness.live_across_call.contains(n) {
                        avail & self.func.arch.callee_saved_mask
                    } else {
                        avail & self.func.arch.caller_saved_mask
                    };
                    let pick_from = if pref_mask != 0 { pref_mask } else { avail };
                    chosen = pick_from.trailing_zeros();
                }
                self.color[n] = chosen;
            }
        }

        // Propagate colors to coalesced nodes
        let coal_len = self.coalesced_nodes.len();
        for i in 0..coal_len {
            let n = self.coalesced_nodes[i];
            let a = self.get_alias(n);
            self.color[n] = self.color[a];
        }
    }
}
