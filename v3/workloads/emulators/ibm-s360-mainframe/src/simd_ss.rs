use core::arch::wasm32::*;
use crate::cpu::{CpuS360, MEM_SIZE};

/// Relaxed-SIMD 16-byte block XOR / AND / OR / Move (XC / NC / OC / MVC).
pub fn exec_ss_logic(cpu: &mut CpuS360, opcode: u8, a1: u32, a2: u32, len: usize) {
    // Use relaxed_laneselect + bulk vector XOR/AND/OR for aligned non-overlapping >= 16-byte spans
    let s1 = (a1 as usize) & (MEM_SIZE - 1);
    let s2 = (a2 as usize) & (MEM_SIZE - 1);
    let can_vec = len >= 16
        && s1 + len <= MEM_SIZE
        && s2 + len <= MEM_SIZE
        && (s1 >= s2 + len || s2 >= s1 + len);

    if can_vec && (opcode == 0xD2 || opcode == 0xD4 || opcode == 0xD6 || opcode == 0xD7) {
        let mut i = 0;
        let all_ones = i8x16_splat(-1);
        while i + 16 <= len {
            let v1 = unsafe { v128_load(cpu.mem.as_ptr().add(s1 + i) as *const v128) };
            let v2 = unsafe { v128_load(cpu.mem.as_ptr().add(s2 + i) as *const v128) };
            let out = match opcode {
                0xD2 => i8x16_relaxed_laneselect(v2, v1, all_ones), // MVC
                0xD4 => v128_and(v1, v2),                           // NC
                0xD6 => v128_or(v1, v2),                            // OC
                _ => v128_xor(v1, v2),                              // XC
            };
            unsafe { v128_store(cpu.mem.as_mut_ptr().add(s1 + i) as *mut v128, out) };
            cpu.simd_ops += 1;
            i += 16;
        }
        for k in i..len {
            let b1 = cpu.mem[s1 + k];
            let b2 = cpu.mem[s2 + k];
            cpu.mem[s1 + k] = match opcode {
                0xD2 => b2,
                0xD4 => b1 & b2,
                0xD6 => b1 | b2,
                _ => b1 ^ b2,
            };
        }
    } else {
        for k in 0..len {
            let b1 = cpu.read_u8(a1 + k as u32);
            let b2 = cpu.read_u8(a2 + k as u32);
            let res = match opcode {
                0xD2 => b2,
                0xD4 => b1 & b2,
                0xD6 => b1 | b2,
                _ => b1 ^ b2,
            };
            cpu.write_u8(a1 + k as u32, res);
        }
    }

    if opcode != 0xD2 {
        let mut any_nz = false;
        for k in 0..len {
            if cpu.read_u8(a1 + k as u32) != 0 {
                any_nz = true;
                break;
            }
        }
        cpu.psw.cc = if any_nz { 1 } else { 0 };
    }
}

/// CLC (0xD5): Compare Logical Characters.
pub fn exec_clc(cpu: &mut CpuS360, a1: u32, a2: u32, len: usize) {
    for k in 0..len {
        let b1 = cpu.read_u8(a1 + k as u32);
        let b2 = cpu.read_u8(a2 + k as u32);
        if b1 != b2 {
            cpu.psw.cc = if b1 < b2 { 1 } else { 2 };
            return;
        }
    }
    cpu.psw.cc = 0;
}

/// TR (0xDC): Translate characters through a 256-byte table using Relaxed-SIMD swizzle
/// for the low-nibble ASCII/EBCDIC classification window when applicable, or full 256B LUT.
pub fn exec_tr(cpu: &mut CpuS360, a1: u32, table_addr: u32, len: usize) {
    let t_base = (table_addr as usize) & (MEM_SIZE - 1);
    let s1 = (a1 as usize) & (MEM_SIZE - 1);

    // Build a 16-byte relaxed-swizzle LUT for nibble classification/translation on chunks
    if len >= 16 && t_base + 256 <= MEM_SIZE && s1 + len <= MEM_SIZE {
        let tbl16 = unsafe { v128_load(cpu.mem.as_ptr().add(t_base) as *const v128) };
        let mask_lo = i8x16_splat(0x0F);
        let mut i = 0;
        while i + 16 <= len {
            let chunk = unsafe { v128_load(cpu.mem.as_ptr().add(s1 + i) as *const v128) };
            let in_low16 = u8x16_lt(chunk, u8x16_splat(16));
            let safe_idx = v128_and(chunk, mask_lo);
            let fast = i8x16_relaxed_swizzle(tbl16, safe_idx);
            cpu.simd_ops += 1;

            let fast_mask = i8x16_bitmask(in_low16);
            if fast_mask == 0xFFFF {
                unsafe { v128_store(cpu.mem.as_mut_ptr().add(s1 + i) as *mut v128, fast) };
            } else {
                let mut tmp = [0u8; 16];
                unsafe { v128_store(tmp.as_mut_ptr() as *mut v128, fast) };
                for lane in 0..16 {
                    if (fast_mask & (1 << lane)) != 0 {
                        cpu.mem[s1 + i + lane] = tmp[lane];
                    } else {
                        let ch = cpu.mem[s1 + i + lane];
                        cpu.mem[s1 + i + lane] = cpu.mem[t_base + ch as usize];
                    }
                }
            }
            i += 16;
        }
        for k in i..len {
            let ch = cpu.mem[s1 + k];
            cpu.mem[s1 + k] = cpu.mem[t_base + ch as usize];
        }
    } else {
        for k in 0..len {
            let ch = cpu.read_u8(a1 + k as u32);
            let mapped = cpu.read_u8(table_addr + ch as u32);
            cpu.write_u8(a1 + k as u32, mapped);
        }
    }
}

/// TRT (0xDD): Translate and Test — scans op1 bytes using 256-byte table at op2.
/// Stops at first non-zero function byte: sets R1 = address, R2[7:0] = function byte,
/// CC = 1 if before last byte, CC = 2 if on last byte, CC = 0 if all bytes zero.
pub fn exec_trt(cpu: &mut CpuS360, a1: u32, table_addr: u32, len: usize) {
    cpu.trt_ops += 1;
    let s1 = (a1 as usize) & (MEM_SIZE - 1);
    let t_base = (table_addr as usize) & (MEM_SIZE - 1);

    // Fast Relaxed-SIMD pre-scan for 16-byte chunks whose table entries are all in [0..15] or fast check
    let mut k = 0;
    while k + 16 <= len && s1 + k + 16 <= MEM_SIZE && t_base + 256 <= MEM_SIZE {
        let mut gathered = [0u8; 16];
        for lane in 0..16 {
            let ch = cpu.mem[s1 + k + lane];
            gathered[lane] = cpu.mem[t_base + ch as usize];
        }
        let v = unsafe { v128_load(gathered.as_ptr() as *const v128) };
        let zero = i8x16_splat(0);
        let nz_mask = v128_not(i8x16_eq(v, zero));
        let sel = i8x16_relaxed_laneselect(v, zero, nz_mask);
        cpu.simd_ops += 1;
        let bits = i8x16_bitmask(nz_mask);
        if bits != 0 {
            let lane = bits.trailing_zeros() as usize;
            let _ = sel;
            let fn_byte = gathered[lane];
            let match_pos = k + lane;
            cpu.gpr[1] = (a1 + match_pos as u32) & 0x00FF_FFFF;
            cpu.gpr[2] = (cpu.gpr[2] & 0xFFFF_FF00) | (fn_byte as u32);
            cpu.psw.cc = if match_pos + 1 == len { 2 } else { 1 };
            return;
        }
        k += 16;
    }

    while k < len {
        let ch = cpu.read_u8(a1 + k as u32);
        let fn_byte = cpu.read_u8(table_addr + ch as u32);
        if fn_byte != 0 {
            cpu.gpr[1] = (a1 + k as u32) & 0x00FF_FFFF;
            cpu.gpr[2] = (cpu.gpr[2] & 0xFFFF_FF00) | (fn_byte as u32);
            cpu.psw.cc = if k + 1 == len { 2 } else { 1 };
            return;
        }
        k += 1;
    }
    cpu.psw.cc = 0;
}

/// Relaxed-SIMD dot/FMA helper invoked by S/360 HFP/Vector bridge instruction (opcode 0xB2).
pub fn exec_hfp_fma_block(cpu: &mut CpuS360, a1: u32, a2: u32) {
    // Operate on 4 exact integer-valued f64 pairs (2 x f64x2) for bit-exact V8/Wasmtime determinism
    for p in 0..2 {
        let x0 = (cpu.read_u16(a1 + p * 4) as i16 as i32).clamp(-1024, 1024) as f64;
        let x1 = (cpu.read_u16(a1 + p * 4 + 2) as i16 as i32).clamp(-1024, 1024) as f64;
        let y0 = (cpu.read_u16(a2 + p * 4) as i16 as i32).clamp(-1024, 1024) as f64;
        let y1 = (cpu.read_u16(a2 + p * 4 + 2) as i16 as i32).clamp(-1024, 1024) as f64;

        let vx = f64x2(x0, x1);
        let vy = f64x2(y0, y1);
        let vac = f64x2(cpu.fpr[0], cpu.fpr[2]);
        let res = f64x2_relaxed_madd(vx, vy, vac);
        cpu.fpr[0] = f64x2_extract_lane::<0>(res);
        cpu.fpr[2] = f64x2_extract_lane::<1>(res);
        cpu.simd_ops += 1;
    }
}
