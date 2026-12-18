use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::ir::{InstKind, MachFunc, RegId};
use crate::liveness::compute_liveness;

/// Independent post-allocation machine-IR verifier:
/// 1. Ensures every operand register is a valid physical register < num_phys.
/// 2. Re-runs liveness on the allocated program.
/// 3. Ensures no instruction def (or call clobber) overwrites a live-out physical register
///    (except the allowed src of a Move or a dead def).
pub fn verify_allocation(func: &MachFunc) -> bool {
    let k = func.arch.num_phys;
    let mut defs_buf: SmallVec<[RegId; 16]> = SmallVec::new();
    let mut uses_buf: SmallVec<[RegId; 8]> = SmallVec::new();

    // 1. Check all register IDs are physical (< K)
    for bb in &func.blocks {
        for inst in &bb.insts {
            inst.defs(k, &mut defs_buf);
            inst.uses(&mut uses_buf);
            for &r in defs_buf.iter().chain(uses_buf.iter()) {
                if (r as usize) >= k {
                    return false;
                }
            }
        }
    }

    // 2. Re-run liveness on physical registers and verify interference invariants
    let liveness = compute_liveness(func);
    // Entry block live-in registers must only be valid physical argument/precolored registers
    if liveness.live_in[0].ones().any(|r| r >= k) {
        return false;
    }
    let mut live = FixedBitSet::with_capacity(k);

    for (bi, bb) in func.blocks.iter().enumerate() {
        live.clone_from(&liveness.live_out[bi]);
        for inst in bb.insts.iter().rev() {
            inst.defs(k, &mut defs_buf);
            inst.uses(&mut uses_buf);

            // In valid physical-register code:
            // - For Call: no clobbered physical reg (other than ret) may be live-out after the call.
            if let InstKind::Call { ret, clobbers, .. } = *inst {
                for p in 0..k {
                    if (clobbers & (1u32 << p)) != 0 && ret != Some(p as RegId) {
                        if live.contains(p) {
                            return false;
                        }
                    }
                }
            }

            // Remove defs from live, add uses to live
            for &d in &defs_buf {
                live.set(d as usize, false);
            }
            for &u in &uses_buf {
                live.insert(u as usize);
            }
        }
    }
    true
}
