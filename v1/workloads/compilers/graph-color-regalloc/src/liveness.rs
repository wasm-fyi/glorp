use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::ir::{MachFunc, RegId};

pub struct LivenessInfo {
    pub live_in: Vec<FixedBitSet>,
    pub live_out: Vec<FixedBitSet>,
    pub spill_cost: Vec<u64>,
    pub live_across_call: FixedBitSet,
}

#[inline]
fn loop_weight(depth: u8) -> u64 {
    match depth {
        0 => 1,
        1 => 10,
        2 => 100,
        3 => 1000,
        _ => 10000,
    }
}

pub fn compute_liveness(func: &MachFunc) -> LivenessInfo {
    let nb = func.blocks.len();
    let nr = func.num_regs;
    let np = func.arch.num_phys;

    let mut use_set = vec![FixedBitSet::with_capacity(nr); nb];
    let mut def_set = vec![FixedBitSet::with_capacity(nr); nb];
    let mut live_in = vec![FixedBitSet::with_capacity(nr); nb];
    let mut live_out = vec![FixedBitSet::with_capacity(nr); nb];
    let mut spill_cost = vec![0u64; nr];

    let mut defs_buf: SmallVec<[RegId; 16]> = SmallVec::new();
    let mut uses_buf: SmallVec<[RegId; 8]> = SmallVec::new();

    for (bi, bb) in func.blocks.iter().enumerate() {
        let w = loop_weight(bb.loop_depth);
        for inst in &bb.insts {
            inst.uses(&mut uses_buf);
            for &u in &uses_buf {
                let ui = u as usize;
                if !def_set[bi].contains(ui) {
                    use_set[bi].insert(ui);
                }
                spill_cost[ui] = spill_cost[ui].saturating_add(w);
            }
            inst.defs(np, &mut defs_buf);
            for &d in &defs_buf {
                let di = d as usize;
                def_set[bi].insert(di);
                spill_cost[di] = spill_cost[di].saturating_add(w);
            }
        }
    }

    // Iterative backward dataflow to fixed point
    let mut temp_out = FixedBitSet::with_capacity(nr);
    let mut temp_in = FixedBitSet::with_capacity(nr);
    let mut changed = true;
    while changed {
        changed = false;
        for bi in (0..nb).rev() {
            temp_out.clear();
            for &s in &func.blocks[bi].succs {
                temp_out.union_with(&live_in[s as usize]);
            }
            if temp_out != live_out[bi] {
                live_out[bi].clone_from(&temp_out);
                changed = true;
            }
            // live_in = use_set U (live_out - def_set)
            temp_in.clone_from(&live_out[bi]);
            temp_in.difference_with(&def_set[bi]);
            temp_in.union_with(&use_set[bi]);
            if temp_in != live_in[bi] {
                live_in[bi].clone_from(&temp_in);
                changed = true;
            }
        }
    }

    // Track which virtual regs are live across at least one Call (guides callee-saved coloring bias)
    let mut live_across_call = FixedBitSet::with_capacity(nr);
    let mut live = FixedBitSet::with_capacity(nr);
    for (bi, bb) in func.blocks.iter().enumerate() {
        live.clone_from(&live_out[bi]);
        for inst in bb.insts.iter().rev() {
            inst.defs(np, &mut defs_buf);
            for &d in &defs_buf {
                live.set(d as usize, false);
            }
            if matches!(inst, crate::ir::InstKind::Call { .. }) {
                live_across_call.union_with(&live);
            }
            inst.uses(&mut uses_buf);
            for &u in &uses_buf {
                live.insert(u as usize);
            }
        }
    }

    LivenessInfo {
        live_in,
        live_out,
        spill_cost,
        live_across_call,
    }
}
