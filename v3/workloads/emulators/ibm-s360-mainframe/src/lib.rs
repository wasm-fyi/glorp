#![allow(dead_code)]

mod assembler;
mod channel_io;
mod cpu;
mod decimal;
mod decode;
mod simd_ss;

use assembler::{CODE_BASE, DATA_BASE, RECORD_AREA};
use cpu::CpuS360;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut cpu = CpuS360::new(CODE_BASE);
    assembler::load_mainframe_job(&mut cpu);

    let mut steps = 0usize;
    while !cpu.halted && steps < 50_000 {
        decode::step(&mut cpu);
        steps += 1;
    }

    if !cpu.halted
        || cpu.rx_count < 64
        || cpu.rs_count < 64
        || cpu.ss_count < 500
        || cpu.decimal_ops < 400
        || cpu.trt_ops < 64
        || cpu.ccw_io_ops < 6
        || cpu.svc_count == 0
        || cpu.simd_ops < 100
    {
        core::arch::wasm32::unreachable();
    }

    let mut crc = crc32fast::Hasher::new();
    crc.update(&cpu.mem[RECORD_AREA as usize..(RECORD_AREA as usize + 4096)]);
    crc.update(&cpu.mem[0xA000..0xA200]);
    crc.update(&cpu.mem[DATA_BASE as usize + 0x220..DATA_BASE as usize + 0x270]);
    let mem_crc = crc.finalize();

    let mut state_buf = [0u8; 160];
    for i in 0..16 {
        state_buf[i * 4..i * 4 + 4].copy_from_slice(&cpu.gpr[i].to_le_bytes());
    }
    state_buf[64..72].copy_from_slice(&cpu.fpr[0].to_bits().to_le_bytes());
    state_buf[72..80].copy_from_slice(&cpu.fpr[2].to_bits().to_le_bytes());
    state_buf[80..88].copy_from_slice(&cpu.psw.pack().to_le_bytes());
    state_buf[88..92].copy_from_slice(&mem_crc.to_le_bytes());
    state_buf[96..104].copy_from_slice(&cpu.insn_count.to_le_bytes());
    state_buf[104..112].copy_from_slice(&cpu.decimal_ops.to_le_bytes());
    state_buf[112..120].copy_from_slice(&cpu.trt_ops.to_le_bytes());
    state_buf[120..128].copy_from_slice(&cpu.ccw_io_ops.to_le_bytes());
    state_buf[128..136].copy_from_slice(&cpu.simd_ops.to_le_bytes());

    xxh3_64(&state_buf)
}
