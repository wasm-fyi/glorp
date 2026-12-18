use alloc::collections::BinaryHeap;
use alloc::vec;
use alloc::vec::Vec;
use core::cmp::Ordering;
use petgraph::algo::toposort;
use petgraph::visit::EdgeRef;
use petgraph::Direction;

use crate::dag::{DepDag, DepKind, FuncUnit};

#[derive(Clone, Copy)]
pub struct MachineModel {
    pub issue_width: u8,
    pub pipes: [u8; 4], // Alu, Mul, Mem, Branch
}

impl MachineModel {
    pub const IN_ORDER_2WIDE: MachineModel = MachineModel {
        issue_width: 2,
        pipes: [2, 1, 1, 1],
    };

    pub const SUPERSCALAR_4WIDE: MachineModel = MachineModel {
        issue_width: 4,
        pipes: [2, 1, 1, 1],
    };
}

#[derive(Clone, Copy, Eq, PartialEq)]
struct ReadyItem {
    cp_height: u32,
    inv_slack: u32, // u32::MAX - slack (larger = tighter slack = higher priority)
    fanout: u32,
    neg_orig: u32,
    node_idx: usize,
}

impl Ord for ReadyItem {
    fn cmp(&self, other: &Self) -> Ordering {
        self.cp_height
            .cmp(&other.cp_height)
            .then_with(|| self.inv_slack.cmp(&other.inv_slack))
            .then_with(|| self.fanout.cmp(&other.fanout))
            .then_with(|| self.neg_orig.cmp(&other.neg_orig))
            .then_with(|| other.node_idx.cmp(&self.node_idx))
    }
}

impl PartialOrd for ReadyItem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

pub struct ScheduleResult {
    pub makespan: u32,
    pub critical_path: u32,
    pub sched_cycles: Vec<u32>,
    pub sched_order: Vec<usize>,
    pub valid: bool,
}

pub fn schedule_dag(dag: &DepDag, model: MachineModel) -> ScheduleResult {
    let n = dag.node_count();
    let topo = match toposort(dag, None) {
        Ok(t) => t,
        Err(_) => {
            return ScheduleResult {
                makespan: 0,
                critical_path: 0,
                sched_cycles: Vec::new(),
                sched_order: Vec::new(),
                valid: false,
            };
        }
    };

    let mut cp_height = vec![0u32; n];
    let mut asap = vec![0u32; n];
    let mut preds_left = vec![0u32; n];
    let mut earliest_ready = vec![0u32; n];

    // Forward pass: ASAP & predecessor counts
    for &u in &topo {
        let ui = u.index();
        let mut in_deg = 0u32;
        for edge in dag.edges_directed(u, Direction::Incoming) {
            in_deg += 1;
            let pi = edge.source().index();
            let cand = asap[pi] + edge.weight().latency;
            if cand > asap[ui] {
                asap[ui] = cand;
            }
        }
        preds_left[ui] = in_deg;
    }

    // Backward pass: critical-path height
    let mut max_cp = 0u32;
    for &u in topo.iter().rev() {
        let ui = u.index();
        let mut h = dag[u].latency;
        for edge in dag.edges_directed(u, Direction::Outgoing) {
            let vi = edge.target().index();
            let cand = edge.weight().latency + cp_height[vi];
            if cand > h {
                h = cand;
            }
        }
        cp_height[ui] = h;
        if h > max_cp {
            max_cp = h;
        }
    }

    // Reservation table: dynamic cycles as needed
    let mut res_total: Vec<u8> = Vec::new();
    let mut res_pipes: Vec<[u8; 4]> = Vec::new();

    let mut pending: Vec<usize> = Vec::new();
    let mut ready_heap: BinaryHeap<ReadyItem> = BinaryHeap::new();

    let make_item = |idx: usize| -> ReadyItem {
        let node = petgraph::graph::NodeIndex::new(idx);
        let slack = max_cp.saturating_sub(asap[idx] + cp_height[idx]);
        let fanout = dag.edges_directed(node, Direction::Outgoing).count() as u32;
        ReadyItem {
            cp_height: cp_height[idx],
            inv_slack: u32::MAX - slack,
            fanout,
            neg_orig: u32::MAX - (dag[node].orig_idx as u32),
            node_idx: idx,
        }
    };

    for i in 0..n {
        if preds_left[i] == 0 {
            ready_heap.push(make_item(i));
        }
    }

    let mut sched_cycles = vec![0u32; n];
    let mut sched_order = Vec::with_capacity(n);
    let mut cur_cycle = 0u32;
    let mut scheduled_count = 0usize;

    while scheduled_count < n {
        // Move newly ready pending instructions whose latency has elapsed
        let mut still_pending = Vec::with_capacity(pending.len());
        for &idx in &pending {
            if earliest_ready[idx] <= cur_cycle {
                ready_heap.push(make_item(idx));
            } else {
                still_pending.push(idx);
            }
        }
        pending = still_pending;

        // Ensure reservation table entry for cur_cycle
        while res_total.len() <= cur_cycle as usize {
            res_total.push(0);
            res_pipes.push([0; 4]);
        }

        let mut deferred: Vec<ReadyItem> = Vec::new();
        while let Some(item) = ready_heap.pop() {
            let cyc = cur_cycle as usize;
            if res_total[cyc] >= model.issue_width {
                ready_heap.push(item);
                break;
            }
            let node = petgraph::graph::NodeIndex::new(item.node_idx);
            let unit_idx = match dag[node].unit {
                FuncUnit::Alu => 0,
                FuncUnit::Mul => 1,
                FuncUnit::Mem => 2,
                FuncUnit::Branch => 3,
            };
            if res_pipes[cyc][unit_idx] >= model.pipes[unit_idx] {
                deferred.push(item);
                continue;
            }

            // Issue instruction at cur_cycle
            res_total[cyc] += 1;
            res_pipes[cyc][unit_idx] += 1;
            sched_cycles[item.node_idx] = cur_cycle;
            sched_order.push(item.node_idx);
            scheduled_count += 1;

            for edge in dag.edges_directed(node, Direction::Outgoing) {
                let vi = edge.target().index();
                let ready_at = cur_cycle + edge.weight().latency;
                if ready_at > earliest_ready[vi] {
                    earliest_ready[vi] = ready_at;
                }
                preds_left[vi] -= 1;
                if preds_left[vi] == 0 {
                    if earliest_ready[vi] <= cur_cycle && edge.weight().latency == 0 {
                        ready_heap.push(make_item(vi));
                    } else {
                        pending.push(vi);
                    }
                }
            }
        }

        for item in deferred {
            ready_heap.push(item);
        }

        cur_cycle += 1;
    }

    // Compute makespan (max completion cycle) and verify all DAG & reservation invariants
    let mut makespan = 0u32;
    let mut valid = sched_order.len() == n;
    for i in 0..n {
        let node = petgraph::graph::NodeIndex::new(i);
        let done = sched_cycles[i] + dag[node].latency;
        if done > makespan {
            makespan = done;
        }
        for edge in dag.edges_directed(node, Direction::Outgoing) {
            let vi = edge.target().index();
            let w = edge.weight();
            if w.kind == DepKind::Raw && w.latency == 0 {
                valid = false;
            }
            if sched_cycles[vi] < sched_cycles[i] + w.latency {
                valid = false;
            }
        }
    }
    for (c, &cnt) in res_total.iter().enumerate() {
        if cnt > model.issue_width {
            valid = false;
        }
        for u in 0..4 {
            if res_pipes[c][u] > model.pipes[u] {
                valid = false;
            }
        }
    }

    ScheduleResult {
        makespan,
        critical_path: max_cp,
        sched_cycles,
        sched_order,
        valid,
    }
}
