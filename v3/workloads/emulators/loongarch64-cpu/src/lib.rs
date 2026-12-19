#![allow(dead_code)]

mod assembler;
mod cpu;
mod csr;
mod decode;
mod mmu;

use assembler::{PA_BOOT, PA_KERN_DATA, PA_USER_DATA};
use cpu::LoongCpu;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut cpu = LoongCpu::new(PA_BOOT);
    assembler::load_guest_workload(&mut cpu);

    let mut steps = 0usize;
    while !cpu.halted && steps < 100_000 {
        decode::step(&mut cpu);
        steps += 1;
    }

    if !cpu.halted
        || cpu.bitfield_ops < 100
        || cpu.atomic_ops < 200
        || cpu.csr_ops < 10
        || cpu.priv_transitions < 10
        || cpu.mmu.page_walks < 4
        || cpu.mmu.tlb_hits < 500
        || cpu.mmu.simd_tlb_probes < 500
        || cpu.lsx_relaxed_ops < 200
    {
        core::arch::wasm32::unreachable();
    }

    let mut crc = crc32fast::Hasher::new();
    crc.update(&cpu.ram[PA_USER_DATA as usize..(PA_USER_DATA as usize + 0x1000)]);
    crc.update(&cpu.ram[PA_KERN_DATA as usize..(PA_KERN_DATA as usize + 0x100)]);
    let ram_crc = crc.finalize();

    let mut buf = [0u8; 320];
    for i in 0..32 {
        buf[i * 8..i * 8 + 8].copy_from_slice(&cpu.gpr[i].to_le_bytes());
    }
    let stats = [
        cpu.insn_count,
        cpu.bitfield_ops,
        cpu.atomic_ops,
        cpu.csr_ops,
        cpu.priv_transitions,
        cpu.mmu.page_walks,
        cpu.mmu.tlb_hits,
        ram_crc as u64,
    ];
    for (i, s) in stats.iter().enumerate() {
        buf[256 + i * 8..264 + i * 8].copy_from_slice(&s.to_le_bytes());
    }

    xxh3_64(&buf)
}
