#![no_std]

extern crate alloc;

mod alloc_bump;
mod dag;
mod scheduler;

use core::panic::PanicInfo;
use dag::{build_dep_dag, generate_basic_block, FuncUnit, InstNode, OpKind};
use scheduler::{schedule_dag, MachineModel};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn fnv1a(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

fn verify_kat() -> bool {
    // Diamond block with high-latency load (4 cyc) + independent ALU chain
    let insns = [
        InstNode { orig_idx: 0, op: OpKind::Load, unit: FuncUnit::Mem, latency: 4, dst: Some(1), src1: Some(0), src2: None },
        InstNode { orig_idx: 1, op: OpKind::Mul, unit: FuncUnit::Mul, latency: 3, dst: Some(2), src1: Some(1), src2: Some(3) },
        InstNode { orig_idx: 2, op: OpKind::Add, unit: FuncUnit::Alu, latency: 1, dst: Some(4), src1: Some(5), src2: Some(6) },
        InstNode { orig_idx: 3, op: OpKind::Sub, unit: FuncUnit::Alu, latency: 1, dst: Some(7), src1: Some(4), src2: Some(6) },
        InstNode { orig_idx: 4, op: OpKind::Add, unit: FuncUnit::Alu, latency: 1, dst: Some(8), src1: Some(2), src2: Some(7) },
    ];
    let dag = build_dep_dag(&insns);
    let res = schedule_dag(&dag, MachineModel::SUPERSCALAR_4WIDE);
    if !res.valid {
        return false;
    }
    // Critical path: Load(4) -> Mul(3) -> Add(1) = 8 cycles!
    // Load at cyc 0, Add(4) at cyc 0, Sub(7) at cyc 1, Mul(2) at cyc 4, Add(8) at cyc 7 -> makespan = 8.
    res.critical_path == 8 && res.makespan == 8
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    if !verify_kat() {
        return 0xDEAD_0001;
    }

    let mut acc: u64 = 14695981039346656037;
    for trial in 0..24u64 {
        let blk_len = 32 + ((trial as usize * 13) % 64);
        let insns = generate_basic_block(blk_len, 0x1357_2468 + trial * 7919);
        let dag = build_dep_dag(&insns);

        for model in [MachineModel::IN_ORDER_2WIDE, MachineModel::SUPERSCALAR_4WIDE] {
            let res = schedule_dag(&dag, model);
            if !res.valid || res.makespan < res.critical_path {
                return 0xDEAD_0002 + trial;
            }
            acc = fnv1a(acc, res.makespan as u64);
            acc = fnv1a(acc, res.critical_path as u64);
            for (idx, &node_i) in res.sched_order.iter().enumerate() {
                let packed = ((idx as u64) << 24)
                    | ((node_i as u64) << 12)
                    | (res.sched_cycles[node_i] as u64);
                acc = fnv1a(acc, packed);
            }
        }
    }
    acc
}
