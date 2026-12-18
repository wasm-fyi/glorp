use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::ir::{InstKind, MachFunc, RegId};
use crate::irc::{IrcAllocator, IrcRoundStats};
use crate::liveness::{compute_liveness, LivenessInfo};

#[derive(Clone, Debug, Default)]
pub struct AllocSummary {
    pub rounds: u32,
    pub total_spills: u32,
    pub stack_slots_used: u32,
    pub coalesced_moves: u32,
    pub frozen_moves: u32,
    pub eliminated_self_moves: u32,
    pub total_edges: u32,
}

/// Assign stack slots to spilled virtual regs with greedy slot-coloring reuse!
/// Non-interfering spilled virtual regs share the same stack frame slot.
fn assign_spill_slots(
    func: &mut MachFunc,
    liveness: &LivenessInfo,
    spilled: &[usize],
) -> Vec<(usize, u32)> {
    let m = spilled.len();
    let mut spill_idx = vec![usize::MAX; func.num_regs];
    for (i, &r) in spilled.iter().enumerate() {
        spill_idx[r] = i;
    }

    // Build interference among spilled temps so non-overlapping spills share stack slots
    let mut adj = vec![FixedBitSet::with_capacity(m); m];
    let mut live = FixedBitSet::with_capacity(func.num_regs);
    let mut defs_buf: SmallVec<[RegId; 16]> = SmallVec::new();
    let mut uses_buf: SmallVec<[RegId; 8]> = SmallVec::new();
    let np = func.arch.num_phys;

    for (bi, bb) in func.blocks.iter().enumerate() {
        live.clone_from(&liveness.live_out[bi]);
        for inst in bb.insts.iter().rev() {
            inst.defs(np, &mut defs_buf);
            inst.uses(&mut uses_buf);
            for &d in &defs_buf {
                live.insert(d as usize);
            }
            for &d in &defs_buf {
                let si = spill_idx[d as usize];
                if si != usize::MAX {
                    for l in live.ones() {
                        let sj = spill_idx[l];
                        if sj != usize::MAX && si != sj {
                            adj[si].insert(sj);
                            adj[sj].insert(si);
                        }
                    }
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

    // Greedy slot coloring starting at func.num_spill_slots
    let base_slot = func.num_spill_slots;
    let mut slot_of = vec![u32::MAX; m];
    let mut max_rel_slot = 0u32;
    let mut used = FixedBitSet::with_capacity(m + 1);

    for i in 0..m {
        used.clear();
        for j in adj[i].ones() {
            if slot_of[j] != u32::MAX {
                used.insert((slot_of[j] - base_slot) as usize);
            }
        }
        let mut s = 0u32;
        while used.contains(s as usize) {
            s += 1;
        }
        slot_of[i] = base_slot + s;
        if s + 1 > max_rel_slot {
            max_rel_slot = s + 1;
        }
    }
    func.num_spill_slots = base_slot + max_rel_slot;

    spilled
        .iter()
        .enumerate()
        .map(|(i, &r)| (r, slot_of[i]))
        .collect()
}

/// Rewrite all uses and defs of spilled virtual temps with fresh short-lived unspillable temps
fn rewrite_spills(func: &mut MachFunc, spill_slots: &[(usize, u32)]) {
    let mut slot_map = vec![u32::MAX; func.num_regs];
    for &(r, s) in spill_slots {
        slot_map[r] = s;
    }

    let nb = func.blocks.len();
    for bi in 0..nb {
        let old_insts = core::mem::take(&mut func.blocks[bi].insts);
        let mut new_insts = Vec::with_capacity(old_insts.len() + 8);

        for inst in old_insts {
            let mut inst = inst;
            let mut reload_map: SmallVec<[(RegId, RegId); 4]> = SmallVec::new();
            let mut store_after: SmallVec<[(RegId, u32); 2]> = SmallVec::new();

            // Helper closure to get/create a reload vreg for a spilled use
            let mut get_reload = |f: &mut MachFunc, r: RegId, pre: &mut Vec<InstKind>| -> RegId {
                let ru = r as usize;
                if ru < slot_map.len() && slot_map[ru] != u32::MAX {
                    for &(orig, fresh) in &reload_map {
                        if orig == r {
                            return fresh;
                        }
                    }
                    let fresh = f.alloc_vreg(false);
                    pre.push(InstKind::SpillLoad {
                        dst: fresh,
                        slot: slot_map[ru],
                    });
                    reload_map.push((r, fresh));
                    fresh
                } else {
                    r
                }
            };

            let mut rewrite_def = |f: &mut MachFunc, r: RegId| -> RegId {
                let ru = r as usize;
                if ru < slot_map.len() && slot_map[ru] != u32::MAX {
                    let fresh = f.alloc_vreg(false);
                    store_after.push((fresh, slot_map[ru]));
                    fresh
                } else {
                    r
                }
            };

            match &mut inst {
                InstKind::Move { dst, src } => {
                    *src = get_reload(func, *src, &mut new_insts);
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::Const { dst, .. } => {
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::Alu { dst, lhs, rhs, .. } => {
                    *lhs = get_reload(func, *lhs, &mut new_insts);
                    *rhs = get_reload(func, *rhs, &mut new_insts);
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::Unary { dst, src, .. } => {
                    *src = get_reload(func, *src, &mut new_insts);
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::Load { dst, base, .. } => {
                    *base = get_reload(func, *base, &mut new_insts);
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::Store { base, val, .. } => {
                    *base = get_reload(func, *base, &mut new_insts);
                    *val = get_reload(func, *val, &mut new_insts);
                }
                InstKind::Call { args, ret, .. } => {
                    for a in args.iter_mut() {
                        *a = get_reload(func, *a, &mut new_insts);
                    }
                    if let Some(r) = ret {
                        *r = rewrite_def(func, *r);
                    }
                }
                InstKind::SpillLoad { dst, .. } => {
                    *dst = rewrite_def(func, *dst);
                }
                InstKind::SpillStore { src, .. } => {
                    *src = get_reload(func, *src, &mut new_insts);
                }
                InstKind::Branch { cond, .. } => {
                    *cond = get_reload(func, *cond, &mut new_insts);
                }
                InstKind::Jump { .. } => {}
                InstKind::Ret { val } => {
                    *val = get_reload(func, *val, &mut new_insts);
                }
            }

            new_insts.push(inst);
            for (fresh, slot) in store_after {
                new_insts.push(InstKind::SpillStore { slot, src: fresh });
            }
        }
        func.blocks[bi].insts = new_insts;
    }
}

/// Complete iterative Chaitin-Briggs / IRC driver: loops until zero spills remain
pub fn allocate_function(func: &mut MachFunc) -> AllocSummary {
    let mut summary = AllocSummary::default();
    let final_color: Vec<RegId>;

    loop {
        summary.rounds += 1;
        let liveness = compute_liveness(func);
        let res = IrcAllocator::run(func, &liveness);
        let st: IrcRoundStats = res.stats;
        summary.coalesced_moves += st.coalesced_moves;
        summary.frozen_moves += st.frozen_moves;
        summary.total_edges += st.edges_added;

        if res.spilled_nodes.is_empty() {
            final_color = res.color;
            break;
        }

        summary.total_spills += res.spilled_nodes.len() as u32;
        let slots = assign_spill_slots(func, &liveness, &res.spilled_nodes);
        rewrite_spills(func, &slots);

        if summary.rounds > 24 {
            // Safety guard (well-formed IR always converges in <= 5 rounds)
            core::arch::wasm32::unreachable();
        }
    }

    summary.stack_slots_used = func.num_spill_slots;

    // Apply physical register assignment and eliminate redundant self-moves (mov rX, rX)
    let mut elim = 0u32;
    for bb in &mut func.blocks {
        let mut kept = Vec::with_capacity(bb.insts.len());
        for mut inst in bb.insts.drain(..) {
            inst.remap_regs(&final_color);
            if let InstKind::Move { dst, src } = inst {
                if dst == src {
                    elim += 1;
                    continue;
                }
            }
            kept.push(inst);
        }
        bb.insts = kept;
    }
    func.num_regs = func.arch.num_phys;
    summary.eliminated_self_moves = elim;
    summary
}
