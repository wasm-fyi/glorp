use alloc::collections::VecDeque;
use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;

use crate::ir::{BlockId, LatticeVal, SsaId, SsaOp, SsaProgram, Terminator};

pub struct SccpResult {
    pub lattice: Vec<LatticeVal>,
    pub reachable_blocks: FixedBitSet,
    pub const_count: u32,
    pub bottom_count: u32,
    pub top_count: u32,
    pub reachable_block_count: u32,
    pub reachable_edge_count: u32,
}

fn eval_binary(op: &SsaOp, va: LatticeVal, vb: LatticeVal, same_ssa: bool) -> LatticeVal {
    // Absorptive & identity rules on same SSA value or zero constants
    if same_ssa {
        match op {
            SsaOp::Sub(_, _) | SsaOp::Xor(_, _) => return LatticeVal::Const(0),
            SsaOp::Eq(_, _) => return LatticeVal::Const(1),
            SsaOp::Lt(_, _) => return LatticeVal::Const(0),
            SsaOp::Sle(_, _) => return LatticeVal::Const(1),
            _ => {}
        }
    }
    match op {
        SsaOp::Mul(_, _) | SsaOp::And(_, _) => {
            if matches!(va, LatticeVal::Const(0)) || matches!(vb, LatticeVal::Const(0)) {
                return LatticeVal::Const(0);
            }
        }
        _ => {}
    }

    match (va, vb) {
        (LatticeVal::Top, _) | (_, LatticeVal::Top) => LatticeVal::Top,
        (LatticeVal::Bottom, _) | (_, LatticeVal::Bottom) => LatticeVal::Bottom,
        (LatticeVal::Const(a), LatticeVal::Const(b)) => {
            let res = match op {
                SsaOp::Add(_, _) => a.wrapping_add(b),
                SsaOp::Sub(_, _) => a.wrapping_sub(b),
                SsaOp::Mul(_, _) => a.wrapping_mul(b),
                SsaOp::Div(_, _) => if b != 0 { a.wrapping_div(b) } else { 0 },
                SsaOp::And(_, _) => a & b,
                SsaOp::Or(_, _) => a | b,
                SsaOp::Xor(_, _) => a ^ b,
                SsaOp::Shl(_, _) => a.wrapping_shl((b as u32) & 63),
                SsaOp::Eq(_, _) => if a == b { 1 } else { 0 },
                SsaOp::Lt(_, _) => if a < b { 1 } else { 0 },
                SsaOp::Sle(_, _) => if a <= b { 1 } else { 0 },
                _ => 0,
            };
            LatticeVal::Const(res)
        }
    }
}

pub fn run_sccp(prog: &SsaProgram) -> SccpResult {
    let n_blocks = prog.blocks.len();
    let n_insts = prog.insts.len();
    let n_edges = prog.cfg.edge_count();

    let mut lattice = vec![LatticeVal::Top; n_insts];
    let mut reachable_blocks = FixedBitSet::with_capacity(n_blocks);
    let mut exec_edges = FixedBitSet::with_capacity(n_edges);
    let mut in_ssa_wl = FixedBitSet::with_capacity(n_insts);

    let mut cfg_wl: VecDeque<(Option<BlockId>, BlockId)> = VecDeque::new();
    let mut ssa_wl: VecDeque<SsaId> = VecDeque::new();

    let find_edge_idx = |from: BlockId, to: BlockId| -> Option<usize> {
        let nf = petgraph::graph::NodeIndex::new(from);
        let nt = petgraph::graph::NodeIndex::new(to);
        prog.cfg.find_edge(nf, nt).map(|e| e.index())
    };

    let is_edge_exec = |exec_edges: &FixedBitSet, from: BlockId, to: BlockId| -> bool {
        if let Some(eid) = find_edge_idx(from, to) {
            exec_edges.contains(eid)
        } else {
            false
        }
    };

    let eval_inst = |id: SsaId, lattice: &[LatticeVal], exec_edges: &FixedBitSet| -> LatticeVal {
        let inst = &prog.insts[id];
        match &inst.op {
            SsaOp::Const(c) => LatticeVal::Const(*c),
            SsaOp::Param(_) => LatticeVal::Bottom,
            SsaOp::Phi(incoming) => {
                let mut acc = LatticeVal::Top;
                for &(pred_bb, val_id) in incoming {
                    if is_edge_exec(exec_edges, pred_bb, inst.block) {
                        acc = acc.meet(lattice[val_id]);
                        if acc == LatticeVal::Bottom {
                            break;
                        }
                    }
                }
                acc
            }
            SsaOp::Add(a, b)
            | SsaOp::Sub(a, b)
            | SsaOp::Mul(a, b)
            | SsaOp::Div(a, b)
            | SsaOp::And(a, b)
            | SsaOp::Or(a, b)
            | SsaOp::Xor(a, b)
            | SsaOp::Shl(a, b)
            | SsaOp::Eq(a, b)
            | SsaOp::Lt(a, b)
            | SsaOp::Sle(a, b) => eval_binary(&inst.op, lattice[*a], lattice[*b], *a == *b),
        }
    };

    let push_ssa_users = |val_id: SsaId,
                          reachable_blocks: &FixedBitSet,
                          in_ssa_wl: &mut FixedBitSet,
                          ssa_wl: &mut VecDeque<SsaId>| {
        for &u in &prog.users[val_id] {
            if reachable_blocks.contains(prog.insts[u].block) && !in_ssa_wl.contains(u) {
                in_ssa_wl.insert(u);
                ssa_wl.push_back(u);
            }
        }
    };

    let eval_terminator = |bb: BlockId,
                           lattice: &[LatticeVal],
                           exec_edges: &FixedBitSet,
                           cfg_wl: &mut VecDeque<(Option<BlockId>, BlockId)>| {
        match prog.blocks[bb].term {
            Terminator::Jump(t) => {
                if !is_edge_exec(exec_edges, bb, t) {
                    cfg_wl.push_back((Some(bb), t));
                }
            }
            Terminator::Branch { cond, t_bb, f_bb } => match lattice[cond] {
                LatticeVal::Top => {}
                LatticeVal::Const(c) => {
                    let target = if c != 0 { t_bb } else { f_bb };
                    if !is_edge_exec(exec_edges, bb, target) {
                        cfg_wl.push_back((Some(bb), target));
                    }
                }
                LatticeVal::Bottom => {
                    if !is_edge_exec(exec_edges, bb, t_bb) {
                        cfg_wl.push_back((Some(bb), t_bb));
                    }
                    if !is_edge_exec(exec_edges, bb, f_bb) {
                        cfg_wl.push_back((Some(bb), f_bb));
                    }
                }
            },
            Terminator::Ret(_) => {}
        }
    };

    // Seed entry block 0
    cfg_wl.push_back((None, 0));

    while !cfg_wl.is_empty() || !ssa_wl.is_empty() {
        while let Some((from_opt, bb)) = cfg_wl.pop_front() {
            if let Some(from_bb) = from_opt {
                if let Some(eid) = find_edge_idx(from_bb, bb) {
                    if exec_edges.contains(eid) {
                        continue;
                    }
                    exec_edges.insert(eid);
                } else {
                    continue;
                }
            }

            let first_visit = !reachable_blocks.contains(bb);
            if first_visit {
                reachable_blocks.insert(bb);
            }

            // Visit phis (always, because a new incoming edge may have become executable)
            // and non-phis on first visit to block
            for &inst_id in &prog.blocks[bb].insts {
                let is_phi = matches!(prog.insts[inst_id].op, SsaOp::Phi(_));
                if first_visit || is_phi {
                    let new_val = eval_inst(inst_id, &lattice, &exec_edges);
                    if new_val != lattice[inst_id] {
                        lattice[inst_id] = new_val;
                        push_ssa_users(inst_id, &reachable_blocks, &mut in_ssa_wl, &mut ssa_wl);
                        for &t_bb in &prog.term_users[inst_id] {
                            if reachable_blocks.contains(t_bb) {
                                eval_terminator(t_bb, &lattice, &exec_edges, &mut cfg_wl);
                            }
                        }
                    }
                }
            }

            if first_visit {
                eval_terminator(bb, &lattice, &exec_edges, &mut cfg_wl);
            }
        }

        while let Some(inst_id) = ssa_wl.pop_front() {
            in_ssa_wl.set(inst_id, false);
            let bb = prog.insts[inst_id].block;
            if !reachable_blocks.contains(bb) {
                continue;
            }
            let new_val = eval_inst(inst_id, &lattice, &exec_edges);
            if new_val != lattice[inst_id] {
                lattice[inst_id] = new_val;
                push_ssa_users(inst_id, &reachable_blocks, &mut in_ssa_wl, &mut ssa_wl);
                for &t_bb in &prog.term_users[inst_id] {
                    if reachable_blocks.contains(t_bb) {
                        eval_terminator(t_bb, &lattice, &exec_edges, &mut cfg_wl);
                    }
                }
            }
        }
    }

    let mut const_count = 0u32;
    let mut bottom_count = 0u32;
    let mut top_count = 0u32;
    for &lv in &lattice {
        match lv {
            LatticeVal::Const(_) => const_count += 1,
            LatticeVal::Bottom => bottom_count += 1,
            LatticeVal::Top => top_count += 1,
        }
    }
    let reachable_block_count = reachable_blocks.count_ones(..) as u32;
    let reachable_edge_count = exec_edges.count_ones(..) as u32;

    SccpResult {
        lattice,
        reachable_blocks,
        const_count,
        bottom_count,
        top_count,
        reachable_block_count,
        reachable_edge_count,
    }
}
