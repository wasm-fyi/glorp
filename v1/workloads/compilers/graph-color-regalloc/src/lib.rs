#![no_std]

extern crate alloc;

mod alloc_bump;
mod interference;
mod ir;
mod irc;
mod liveness;
mod spill;
mod verify;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::ir::{generate_suite, AluOp, InstKind, MachFunc};
use crate::spill::{allocate_function, AllocSummary};
use crate::verify::verify_allocation;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn encode_alu_op(op: AluOp) -> u8 {
    match op {
        AluOp::Add => 1,
        AluOp::Sub => 2,
        AluOp::Mul => 3,
        AluOp::Xor => 4,
        AluOp::And => 5,
        AluOp::Or => 6,
        AluOp::Shl => 7,
        AluOp::Shr => 8,
        AluOp::CmpLt => 9,
    }
}

fn serialize_func(func: &MachFunc, summary: &AllocSummary, out: &mut Vec<u8>) {
    out.extend_from_slice(&func.id.to_le_bytes());
    out.extend_from_slice(&(func.arch.num_phys as u32).to_le_bytes());
    out.extend_from_slice(&summary.rounds.to_le_bytes());
    out.extend_from_slice(&summary.total_spills.to_le_bytes());
    out.extend_from_slice(&summary.stack_slots_used.to_le_bytes());
    out.extend_from_slice(&summary.coalesced_moves.to_le_bytes());
    out.extend_from_slice(&summary.frozen_moves.to_le_bytes());
    out.extend_from_slice(&summary.eliminated_self_moves.to_le_bytes());
    out.extend_from_slice(&summary.total_edges.to_le_bytes());

    for bb in &func.blocks {
        out.extend_from_slice(&bb.id.to_le_bytes());
        out.extend_from_slice(&(bb.insts.len() as u32).to_le_bytes());
        for inst in &bb.insts {
            match *inst {
                InstKind::Move { dst, src } => {
                    out.push(1);
                    out.push(dst as u8);
                    out.push(src as u8);
                }
                InstKind::Const { dst, imm } => {
                    out.push(2);
                    out.push(dst as u8);
                    out.extend_from_slice(&imm.to_le_bytes());
                }
                InstKind::Alu { dst, lhs, rhs, op } => {
                    out.push(3);
                    out.push(encode_alu_op(op));
                    out.push(dst as u8);
                    out.push(lhs as u8);
                    out.push(rhs as u8);
                }
                InstKind::Unary { dst, src, op } => {
                    out.push(4);
                    out.push(op);
                    out.push(dst as u8);
                    out.push(src as u8);
                }
                InstKind::Load { dst, base, offset } => {
                    out.push(5);
                    out.push(dst as u8);
                    out.push(base as u8);
                    out.extend_from_slice(&offset.to_le_bytes());
                }
                InstKind::Store { base, val, offset } => {
                    out.push(6);
                    out.push(base as u8);
                    out.push(val as u8);
                    out.extend_from_slice(&offset.to_le_bytes());
                }
                InstKind::Call { ref args, ret, clobbers } => {
                    out.push(7);
                    out.push(args.len() as u8);
                    for &a in args.iter() {
                        out.push(a as u8);
                    }
                    out.push(ret.unwrap_or(255) as u8);
                    out.extend_from_slice(&clobbers.to_le_bytes());
                }
                InstKind::SpillLoad { dst, slot } => {
                    out.push(8);
                    out.push(dst as u8);
                    out.extend_from_slice(&slot.to_le_bytes());
                }
                InstKind::SpillStore { slot, src } => {
                    out.push(9);
                    out.push(src as u8);
                    out.extend_from_slice(&slot.to_le_bytes());
                }
                InstKind::Branch { cond, t_bb, f_bb } => {
                    out.push(10);
                    out.push(cond as u8);
                    out.push(t_bb as u8);
                    out.push(f_bb as u8);
                }
                InstKind::Jump { target } => {
                    out.push(11);
                    out.push(target as u8);
                }
                InstKind::Ret { val } => {
                    out.push(12);
                    out.push(val as u8);
                }
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // Guarantee strict idempotency & zero memory growth across repeated calls
    alloc_bump::reset_heap();

    let mut suite = generate_suite();
    let mut digest_buf: Vec<u8> = Vec::with_capacity(65536);

    for func in &mut suite {
        let summary = allocate_function(func);
        if !verify_allocation(func) {
            return 0xDEAD_C010_0000_0000u64 | (func.id as u64);
        }
        serialize_func(func, &summary, &mut digest_buf);
    }

    xxh3_64(&digest_buf)
}
