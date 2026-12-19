use petgraph::graph::{DiGraph, NodeIndex};
use petgraph::Direction;
use smallvec::SmallVec;

#[link(wasm_import_module = "bpmn_rt")]
extern "C" {
    fn bpmn_gc_reset();
    fn bpmn_gc_spawn_token(node_id: i32, scope_id: i32, payload: u64) -> i32;
    fn bpmn_gc_step(tok_idx: i32, gw_kind: i32, next_node: i32, cond_mask: i32, err_code: i32) -> i32;
    fn bpmn_gc_complete_token(tok_idx: i32);
    fn bpmn_gc_snapshot() -> u64;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BpmnKind {
    Start,
    Task,
    SubProcess,
    XorSplit,
    XorJoin,
    AndFork,
    AndJoin,
    OrSplit,
    OrJoin,
    BoundaryError,
    End,
}

#[derive(Clone, Copy, Debug)]
pub struct BpmnNode {
    pub id: i32,
    pub kind: BpmnKind,
    pub scope: i32,
}

#[derive(Clone, Copy, Debug)]
pub struct BpmnEdge {
    pub branch_bit: i32, // 1, 2, or 4 for split branches; 0 for boundary/default
    pub is_boundary: bool,
}

#[derive(Clone, Copy, Debug)]
struct ActiveToken {
    gc_idx: i32,
    node: NodeIndex,
    or_expected_group: u8,
}

pub struct WorkflowModel {
    pub graph: DiGraph<BpmnNode, BpmnEdge>,
    pub start: NodeIndex,
}

pub fn build_order_fulfillment_bpmn() -> WorkflowModel {
    let mut g = DiGraph::new();
    let start = g.add_node(BpmnNode { id: 0, kind: BpmnKind::Start, scope: 0 });
    let and_fork = g.add_node(BpmnNode { id: 1, kind: BpmnKind::AndFork, scope: 0 });

    // Branch A: Payment SubProcess with Boundary Error Event -> Backup Retry -> XOR Join
    let pay_sub = g.add_node(BpmnNode { id: 2, kind: BpmnKind::SubProcess, scope: 1 });
    let pay_err = g.add_node(BpmnNode { id: 3, kind: BpmnKind::BoundaryError, scope: 1 });
    let pay_retry = g.add_node(BpmnNode { id: 4, kind: BpmnKind::Task, scope: 1 });
    let pay_xor_join = g.add_node(BpmnNode { id: 5, kind: BpmnKind::XorJoin, scope: 0 });

    // Branch B: Inclusive OR split (Warehouse + optional Fraud Check) -> OR Join
    let or_split = g.add_node(BpmnNode { id: 6, kind: BpmnKind::OrSplit, scope: 2 });
    let inv_task = g.add_node(BpmnNode { id: 7, kind: BpmnKind::Task, scope: 2 });
    let fraud_task = g.add_node(BpmnNode { id: 8, kind: BpmnKind::Task, scope: 2 });
    let or_join = g.add_node(BpmnNode { id: 9, kind: BpmnKind::OrJoin, scope: 2 });

    // Convergence: AND Join -> XOR Split (Express vs Standard shipping) -> End
    let and_join = g.add_node(BpmnNode { id: 10, kind: BpmnKind::AndJoin, scope: 0 });
    let ship_xor = g.add_node(BpmnNode { id: 11, kind: BpmnKind::XorSplit, scope: 0 });
    let ship_express = g.add_node(BpmnNode { id: 12, kind: BpmnKind::Task, scope: 0 });
    let ship_std = g.add_node(BpmnNode { id: 13, kind: BpmnKind::Task, scope: 0 });
    let ship_merge = g.add_node(BpmnNode { id: 14, kind: BpmnKind::XorJoin, scope: 0 });
    let end = g.add_node(BpmnNode { id: 15, kind: BpmnKind::End, scope: 0 });

    g.add_edge(start, and_fork, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(and_fork, pay_sub, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(and_fork, or_split, BpmnEdge { branch_bit: 2, is_boundary: false });

    g.add_edge(pay_sub, pay_xor_join, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(pay_sub, pay_err, BpmnEdge { branch_bit: 0, is_boundary: true });
    g.add_edge(pay_err, pay_retry, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(pay_retry, pay_xor_join, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(pay_xor_join, and_join, BpmnEdge { branch_bit: 1, is_boundary: false });

    g.add_edge(or_split, inv_task, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(or_split, fraud_task, BpmnEdge { branch_bit: 2, is_boundary: false });
    g.add_edge(inv_task, or_join, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(fraud_task, or_join, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(or_join, and_join, BpmnEdge { branch_bit: 1, is_boundary: false });

    g.add_edge(and_join, ship_xor, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(ship_xor, ship_express, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(ship_xor, ship_std, BpmnEdge { branch_bit: 2, is_boundary: false });
    g.add_edge(ship_express, ship_merge, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(ship_std, ship_merge, BpmnEdge { branch_bit: 1, is_boundary: false });
    g.add_edge(ship_merge, end, BpmnEdge { branch_bit: 1, is_boundary: false });

    WorkflowModel { graph: g, start }
}

pub fn execute_instance(model: &WorkflowModel, order_payload: u64, force_pay_err: i32) -> (u32, u64) {
    unsafe { bpmn_gc_reset(); }

    let start_tok = unsafe { bpmn_gc_spawn_token(model.graph[model.start].id, 0, order_payload) };
    let mut queue: SmallVec<[ActiveToken; 16]> = SmallVec::new();
    queue.push(ActiveToken {
        gc_idx: start_tok,
        node: model.start,
        or_expected_group: 0,
    });

    let mut and_arrived = [0usize; 16];
    let mut or_arrived = [0usize; 16];
    let mut or_expected = [0usize; 16];
    let mut completed = 0u32;

    while let Some(tok) = queue.pop() {
        let info = model.graph[tok.node];
        match info.kind {
            BpmnKind::End => {
                unsafe { bpmn_gc_complete_token(tok.gc_idx); }
                completed += 1;
            }
            BpmnKind::Start | BpmnKind::XorJoin | BpmnKind::BoundaryError => {
                for edge in model.graph.neighbors_directed(tok.node, Direction::Outgoing) {
                    queue.push(ActiveToken {
                        gc_idx: tok.gc_idx,
                        node: edge,
                        or_expected_group: tok.or_expected_group,
                    });
                }
            }
            BpmnKind::Task | BpmnKind::SubProcess => {
                let err = if info.kind == BpmnKind::SubProcess { force_pay_err } else { 0 };
                let res = unsafe { bpmn_gc_step(tok.gc_idx, 0, info.id, 0x3f, err) };
                if res < 0 {
                    // Caught Wasm 3.0 boundary exception -> route along boundary error edge
                    for e in model.graph.edges_directed(tok.node, Direction::Outgoing) {
                        if e.weight().is_boundary {
                            use petgraph::visit::EdgeRef;
                            queue.push(ActiveToken {
                                gc_idx: tok.gc_idx,
                                node: e.target(),
                                or_expected_group: tok.or_expected_group,
                            });
                        }
                    }
                } else {
                    for e in model.graph.edges_directed(tok.node, Direction::Outgoing) {
                        if !e.weight().is_boundary {
                            use petgraph::visit::EdgeRef;
                            queue.push(ActiveToken {
                                gc_idx: tok.gc_idx,
                                node: e.target(),
                                or_expected_group: tok.or_expected_group,
                            });
                        }
                    }
                }
            }
            BpmnKind::XorSplit => {
                let choice = unsafe { bpmn_gc_step(tok.gc_idx, 1, info.id, 0x01, 0) };
                for e in model.graph.edges_directed(tok.node, Direction::Outgoing) {
                    use petgraph::visit::EdgeRef;
                    if e.weight().branch_bit == choice {
                        queue.push(ActiveToken {
                            gc_idx: tok.gc_idx,
                            node: e.target(),
                            or_expected_group: tok.or_expected_group,
                        });
                        break;
                    }
                }
            }
            BpmnKind::AndFork => {
                let mask = unsafe { bpmn_gc_step(tok.gc_idx, 2, info.id, 0x03, 0) };
                let mut first = true;
                for e in model.graph.edges_directed(tok.node, Direction::Outgoing) {
                    use petgraph::visit::EdgeRef;
                    if (mask & e.weight().branch_bit) != 0 {
                        let gidx = if first {
                            first = false;
                            tok.gc_idx
                        } else {
                            unsafe { bpmn_gc_spawn_token(info.id, info.scope, order_payload ^ 0x55) }
                        };
                        queue.push(ActiveToken {
                            gc_idx: gidx,
                            node: e.target(),
                            or_expected_group: 0,
                        });
                    }
                }
            }
            BpmnKind::AndJoin => {
                let nid = info.id as usize;
                let incoming = model.graph.neighbors_directed(tok.node, Direction::Incoming).count();
                and_arrived[nid] += 1;
                if and_arrived[nid] >= incoming {
                    and_arrived[nid] = 0;
                    for edge in model.graph.neighbors_directed(tok.node, Direction::Outgoing) {
                        queue.push(ActiveToken {
                            gc_idx: tok.gc_idx,
                            node: edge,
                            or_expected_group: 0,
                        });
                    }
                } else {
                    unsafe { bpmn_gc_complete_token(tok.gc_idx); }
                }
            }
            BpmnKind::OrSplit => {
                let mask = unsafe { bpmn_gc_step(tok.gc_idx, 3, info.id, 0x02, 0) };
                let active_cnt = (mask & 0x03).count_ones() as usize;
                or_expected[info.scope as usize] = active_cnt;
                let mut first = true;
                for e in model.graph.edges_directed(tok.node, Direction::Outgoing) {
                    use petgraph::visit::EdgeRef;
                    if (mask & e.weight().branch_bit) != 0 {
                        let gidx = if first {
                            first = false;
                            tok.gc_idx
                        } else {
                            unsafe { bpmn_gc_spawn_token(info.id, info.scope, order_payload ^ 0xaa) }
                        };
                        queue.push(ActiveToken {
                            gc_idx: gidx,
                            node: e.target(),
                            or_expected_group: info.scope as u8,
                        });
                    }
                }
            }
            BpmnKind::OrJoin => {
                let grp = tok.or_expected_group as usize;
                or_arrived[grp] += 1;
                if or_arrived[grp] >= or_expected[grp] {
                    or_arrived[grp] = 0;
                    for edge in model.graph.neighbors_directed(tok.node, Direction::Outgoing) {
                        queue.push(ActiveToken {
                            gc_idx: tok.gc_idx,
                            node: edge,
                            or_expected_group: 0,
                        });
                    }
                } else {
                    unsafe { bpmn_gc_complete_token(tok.gc_idx); }
                }
            }
        }
    }

    let snap = unsafe { bpmn_gc_snapshot() };
    (completed, snap)
}
