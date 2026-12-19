#![allow(dead_code)]

mod belt;
mod decoder;

use decoder::{ExuOp, FlowOp, MillCpu, SplitBundle};
use xxhash_rust::xxh3::xxh3_64;

fn build_mill_program() -> Vec<SplitBundle> {
    // EBB 0 (pc 0..20): Loop over indices 0..320 (256..319 intentionally trigger speculative NaR loads!),
    // rescues NaRs, calls subroutine at pc=22, updates scratchpad & spiller, and accumulates checksum.
    // Spiller slots: slot 0 = loop idx i, slot 1 = limit (320), slot 2 = acc
    let mut p = vec![
        // 0: drop const 0, spill to slot 0 (i = 0)
        SplitBundle { exu: ExuOp::Con(0), flow: FlowOp::Nop },
        SplitBundle { exu: ExuOp::Con(320), flow: FlowOp::Spill(0, 0) }, // spill i=0, drop 320
        SplitBundle { exu: ExuOp::Con(0), flow: FlowOp::Spill(0, 1) },   // spill limit=320, drop 0
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Spill(0, 2) },      // spill acc=0

        // 4 (loop_head): fill i (slot 0) -> b0
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Fill(0) },
        // 5: speculative Load mem[b0] (out-of-bounds for i>=256 -> produces NaR!) -> b0; i becomes b1
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Load(0, 0) },
        // 6: Rescue b0 (if NaR -> fallback 17) -> b0; loaded becomes b1; i becomes b2
        SplitBundle { exu: ExuOp::Rescue(0, 17), flow: FlowOp::Nop },
        // 7: Call helper at pc=16 with rescued value b0 -> return drops at b0
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Call(16, 0) },
        // 8: ScratchSt(0, b0) and Fill acc (slot 2) -> b0 = acc, b1 = ret
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Fill(2) },
        // 9: Add b0 + b1 (acc + ret) -> b0; ScratchLd(0) -> wait sequential
        SplitBundle { exu: ExuOp::Add(0, 1), flow: FlowOp::ScratchSt(0, 1) },
        // 10: Spill new acc b0 -> slot 2, Fill i (slot 0) -> b0
        SplitBundle { exu: ExuOp::Con(1), flow: FlowOp::Spill(0, 2) }, // b0=1, b1=old_acc; spill b0 (wait spill runs against pre-bundle!)
        // Wait: FlowOp::Spill reads pre-bundle b0 (=new acc) and ExuOp::Con(1) drops 1!
        // 11: Fill i (slot 0) -> b0 = i, b1 = 1
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Fill(0) },
        // 12: Add i + 1 (b0 + b1) -> b0 = i+1; Fill limit (slot 1) -> b1 = 320 (drops 2 items: exu at b0, flow at b1!)
        SplitBundle { exu: ExuOp::Add(0, 1), flow: FlowOp::Fill(1) },
        // 13: Spill b0 (i+1) -> slot 0, CmpLt(0, 1) -> b0 = (i+1 < 320)
        SplitBundle { exu: ExuOp::CmpLt(0, 1), flow: FlowOp::Spill(0, 0) },
        // 14: BrTrue(0, 4)
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::BrTrue(0, 4) },
        // 15: Fill final acc (slot 2) and Halt
        SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Halt },

        // Subroutine at pc=16: receives arg at b0
        // 16: Con(7) -> b0=7, b1=arg
        SplitBundle { exu: ExuOp::Con(7), flow: FlowOp::Nop },
        // 17: Mul(1, 0) -> b0 = arg*7, b1=7, b2=arg
        SplitBundle { exu: ExuOp::Mul(1, 0), flow: FlowOp::Nop },
        // 18: Con(0x5A3) -> b0=0x5A3, b1=arg*7
        SplitBundle { exu: ExuOp::Con(0x5A3), flow: FlowOp::Nop },
        // 19: Xor(1, 0) -> b0 = (arg*7)^0x5A3
        SplitBundle { exu: ExuOp::Xor(1, 0), flow: FlowOp::Retn(0) },
    ];
    // Fix pc=19: Retn reads pre-bundle belt, so put Retn on pc=20!
    p[19] = SplitBundle { exu: ExuOp::Xor(1, 0), flow: FlowOp::Nop };
    p.push(SplitBundle { exu: ExuOp::Nop, flow: FlowOp::Retn(0) });
    p
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ebb = build_mill_program();
    let mut cpu = MillCpu::new();

    let mut steps = 0usize;
    while !cpu.halted && steps < 50_000 {
        cpu.step(&ebb);
        steps += 1;
    }

    if !cpu.halted
        || cpu.belt.belt_shifts < 1000
        || cpu.belt.nar_generated != 64
        || cpu.belt.nar_rescued != 64
        || cpu.belt.spills < 600
        || cpu.belt.fills < 600
        || cpu.calls_exec != 320
        || cpu.belt.simd_belt_ops < 1000
    {
        core::arch::wasm32::unreachable();
    }

    let mut buf = [0u8; 256];
    for i in 0..16 {
        buf[i * 8..i * 8 + 8].copy_from_slice(&cpu.belt.vals[i].to_le_bytes());
    }
    let stats = [
        cpu.belt.spill_vals[2] as u64,
        cpu.belt.belt_shifts,
        cpu.belt.nar_generated,
        cpu.belt.nar_rescued,
        cpu.belt.spills,
        cpu.belt.fills,
        cpu.calls_exec,
        cpu.belt.read_scratch_i64(0) as u64,
    ];
    for (i, s) in stats.iter().enumerate() {
        buf[128 + i * 8..136 + i * 8].copy_from_slice(&s.to_le_bytes());
    }

    xxh3_64(&buf)
}
