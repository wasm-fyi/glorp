use crate::channel_io;
use crate::cpu::CpuS360;
use crate::decimal;
use crate::simd_ss;

fn insn_len(op: u8) -> u32 {
    match op >> 6 {
        0 => 2,      // RR
        1 | 2 => 4,  // RX / RS / SI
        _ => 6,      // SS
    }
}

fn branch_cond_met(cc: u8, mask: u8) -> bool {
    let bit = 8 >> (cc & 3);
    (mask & bit) != 0
}

pub fn step(cpu: &mut CpuS360) {
    if cpu.halted {
        return;
    }

    let pc = cpu.psw.ic;
    let hw0 = cpu.read_u16(pc);
    let op = (hw0 >> 8) as u8;
    let r1 = ((hw0 >> 4) & 0x0F) as u8;
    let r2 = (hw0 & 0x0F) as u8;
    let len = insn_len(op);
    cpu.psw.ilc = (len / 2) as u8;
    cpu.insn_count += 1;

    let next_pc = pc.wrapping_add(len) & 0x00FF_FFFF;
    let mut jumped = false;

    match op >> 6 {
        // ==================== RR Format (2 bytes) ====================
        0 => match op {
            0x00 => { cpu.halted = true; } // Custom HALT / LPSW trap
            0x05 => { // BALR
                let target = cpu.gpr[r2 as usize];
                let link = ((cpu.psw.ilc as u32) << 30)
                    | ((cpu.psw.cc as u32) << 28)
                    | ((cpu.psw.prog_mask as u32) << 24)
                    | next_pc;
                cpu.gpr[r1 as usize] = link;
                if r2 != 0 {
                    cpu.psw.ic = target & 0x00FF_FFFF;
                    jumped = true;
                }
            }
            0x06 => { // BCTR
                let v = cpu.gpr[r1 as usize].wrapping_sub(1);
                cpu.gpr[r1 as usize] = v;
                if v != 0 && r2 != 0 {
                    cpu.psw.ic = cpu.gpr[r2 as usize] & 0x00FF_FFFF;
                    jumped = true;
                }
            }
            0x07 => { // BCR
                if r2 != 0 && branch_cond_met(cpu.psw.cc, r1) {
                    cpu.psw.ic = cpu.gpr[r2 as usize] & 0x00FF_FFFF;
                    jumped = true;
                }
            }
            0x0A => { // SVC Supervisor Call
                cpu.svc_count += 1;
                let code = hw0 & 0xFF;
                if code == 0 {
                    cpu.halted = true;
                } else {
                    cpu.gpr[15] = cpu.gpr[15].wrapping_add(code as u32);
                }
            }
            0x14 => { // NR
                let v = cpu.gpr[r1 as usize] & cpu.gpr[r2 as usize];
                cpu.gpr[r1 as usize] = v;
                cpu.psw.cc = if v == 0 { 0 } else { 1 };
            }
            0x16 => { // OR
                let v = cpu.gpr[r1 as usize] | cpu.gpr[r2 as usize];
                cpu.gpr[r1 as usize] = v;
                cpu.psw.cc = if v == 0 { 0 } else { 1 };
            }
            0x17 => { // XR
                let v = cpu.gpr[r1 as usize] ^ cpu.gpr[r2 as usize];
                cpu.gpr[r1 as usize] = v;
                cpu.psw.cc = if v == 0 { 0 } else { 1 };
            }
            0x18 => { cpu.gpr[r1 as usize] = cpu.gpr[r2 as usize]; } // LR
            0x19 => { // CR
                cpu.set_cmp_cc_signed(cpu.gpr[r1 as usize] as i32, cpu.gpr[r2 as usize] as i32);
            }
            0x1A => { // AR
                let res = (cpu.gpr[r1 as usize] as i32).wrapping_add(cpu.gpr[r2 as usize] as i32);
                cpu.gpr[r1 as usize] = res as u32;
                cpu.set_arith_cc(res);
            }
            0x1B => { // SR
                let res = (cpu.gpr[r1 as usize] as i32).wrapping_sub(cpu.gpr[r2 as usize] as i32);
                cpu.gpr[r1 as usize] = res as u32;
                cpu.set_arith_cc(res);
            }
            0x1C => { // MR (even/odd register pair R1, R1+1)
                let even = (r1 as usize) & !1;
                let a = cpu.gpr[even + 1] as i32 as i64;
                let b = cpu.gpr[r2 as usize] as i32 as i64;
                let prod = a * b;
                cpu.gpr[even] = ((prod >> 32) & 0xFFFF_FFFF) as u32;
                cpu.gpr[even + 1] = (prod & 0xFFFF_FFFF) as u32;
            }
            0x1D => { // DR (even/odd pair / R2)
                let even = (r1 as usize) & !1;
                let hi = (cpu.gpr[even] as i64) << 32;
                let lo = cpu.gpr[even + 1] as u32 as i64;
                let dividend = hi | lo;
                let divisor = cpu.gpr[r2 as usize] as i32 as i64;
                if divisor != 0 {
                    cpu.gpr[even] = (dividend % divisor) as i32 as u32;
                    cpu.gpr[even + 1] = (dividend / divisor) as i32 as u32;
                }
            }
            _ => {}
        },

        // ==================== RX Format (4 bytes) ====================
        1 => {
            cpu.rx_count += 1;
            let hw1 = cpu.read_u16(pc + 2);
            let b2 = ((hw1 >> 12) & 0x0F) as u8;
            let d2 = hw1 & 0x0FFF;
            let addr = cpu.eff_addr(b2, r2, d2);

            match op {
                0x41 => { cpu.gpr[r1 as usize] = addr; } // LA
                0x43 => { // IC
                    let b = cpu.read_u8(addr) as u32;
                    cpu.gpr[r1 as usize] = (cpu.gpr[r1 as usize] & 0xFFFF_FF00) | b;
                }
                0x42 => { cpu.write_u8(addr, (cpu.gpr[r1 as usize] & 0xFF) as u8); } // STC
                0x45 => { // BAL
                    let link = ((cpu.psw.ilc as u32) << 30)
                        | ((cpu.psw.cc as u32) << 28)
                        | ((cpu.psw.prog_mask as u32) << 24)
                        | next_pc;
                    cpu.gpr[r1 as usize] = link;
                    cpu.psw.ic = addr;
                    jumped = true;
                }
                0x46 => { // BCT
                    let v = cpu.gpr[r1 as usize].wrapping_sub(1);
                    cpu.gpr[r1 as usize] = v;
                    if v != 0 {
                        cpu.psw.ic = addr;
                        jumped = true;
                    }
                }
                0x47 => { // BC
                    if branch_cond_met(cpu.psw.cc, r1) {
                        cpu.psw.ic = addr;
                        jumped = true;
                    }
                }
                0x48 => { // LH
                    cpu.gpr[r1 as usize] = (cpu.read_u16(addr) as i16 as i32) as u32;
                }
                0x40 => { cpu.write_u16(addr, (cpu.gpr[r1 as usize] & 0xFFFF) as u16); } // STH
                0x50 => { cpu.write_u32(addr, cpu.gpr[r1 as usize]); } // ST
                0x54 => { // N
                    let v = cpu.gpr[r1 as usize] & cpu.read_u32(addr);
                    cpu.gpr[r1 as usize] = v;
                    cpu.psw.cc = if v == 0 { 0 } else { 1 };
                }
                0x56 => { // O
                    let v = cpu.gpr[r1 as usize] | cpu.read_u32(addr);
                    cpu.gpr[r1 as usize] = v;
                    cpu.psw.cc = if v == 0 { 0 } else { 1 };
                }
                0x57 => { // X
                    let v = cpu.gpr[r1 as usize] ^ cpu.read_u32(addr);
                    cpu.gpr[r1 as usize] = v;
                    cpu.psw.cc = if v == 0 { 0 } else { 1 };
                }
                0x58 => { cpu.gpr[r1 as usize] = cpu.read_u32(addr); } // L
                0x59 => { // C
                    cpu.set_cmp_cc_signed(cpu.gpr[r1 as usize] as i32, cpu.read_u32(addr) as i32);
                }
                0x5A => { // A
                    let res = (cpu.gpr[r1 as usize] as i32).wrapping_add(cpu.read_u32(addr) as i32);
                    cpu.gpr[r1 as usize] = res as u32;
                    cpu.set_arith_cc(res);
                }
                0x5B => { // S
                    let res = (cpu.gpr[r1 as usize] as i32).wrapping_sub(cpu.read_u32(addr) as i32);
                    cpu.gpr[r1 as usize] = res as u32;
                    cpu.set_arith_cc(res);
                }
                0x5C => { // M
                    let even = (r1 as usize) & !1;
                    let a = cpu.gpr[even + 1] as i32 as i64;
                    let b = cpu.read_u32(addr) as i32 as i64;
                    let prod = a * b;
                    cpu.gpr[even] = ((prod >> 32) & 0xFFFF_FFFF) as u32;
                    cpu.gpr[even + 1] = (prod & 0xFFFF_FFFF) as u32;
                }
                _ => {}
            }
        }

        // ==================== RS & SI Formats (4 bytes) ====================
        2 => {
            let hw1 = cpu.read_u16(pc + 2);
            let b2 = ((hw1 >> 12) & 0x0F) as u8;
            let d2 = hw1 & 0x0FFF;

            match op {
                0x86 | 0x87 => { // BXH / BXLE
                    cpu.rs_count += 1;
                    let target = cpu.eff_addr(b2, 0, d2);
                    let inc_reg = r2 as usize;
                    let cmp_reg = if (r2 & 1) == 0 { (r2 as usize + 1) & 15 } else { r2 as usize };
                    let sum = (cpu.gpr[r1 as usize] as i32).wrapping_add(cpu.gpr[inc_reg] as i32);
                    cpu.gpr[r1 as usize] = sum as u32;
                    let cmp_val = cpu.gpr[cmp_reg] as i32;
                    let take = if op == 0x86 { sum > cmp_val } else { sum <= cmp_val };
                    if take {
                        cpu.psw.ic = target;
                        jumped = true;
                    }
                }
                0x88 => { // SRL
                    cpu.rs_count += 1;
                    let sh = cpu.eff_addr(b2, 0, d2) & 63;
                    cpu.gpr[r1 as usize] = if sh >= 32 { 0 } else { cpu.gpr[r1 as usize] >> sh };
                }
                0x89 => { // SLL
                    cpu.rs_count += 1;
                    let sh = cpu.eff_addr(b2, 0, d2) & 63;
                    cpu.gpr[r1 as usize] = if sh >= 32 { 0 } else { cpu.gpr[r1 as usize] << sh };
                }
                0x8A => { // SRA
                    cpu.rs_count += 1;
                    let sh = cpu.eff_addr(b2, 0, d2) & 63;
                    let v = cpu.gpr[r1 as usize] as i32;
                    let r = if sh >= 32 { if v < 0 { -1 } else { 0 } } else { v >> sh };
                    cpu.gpr[r1 as usize] = r as u32;
                    cpu.set_arith_cc(r);
                }
                0x90 => { // STM
                    cpu.rs_count += 1;
                    let mut addr = cpu.eff_addr(b2, 0, d2);
                    let mut reg = r1 as usize;
                    loop {
                        cpu.write_u32(addr, cpu.gpr[reg]);
                        if reg == r2 as usize { break; }
                        reg = (reg + 1) & 15;
                        addr += 4;
                    }
                }
                0x98 => { // LM
                    cpu.rs_count += 1;
                    let mut addr = cpu.eff_addr(b2, 0, d2);
                    let mut reg = r1 as usize;
                    loop {
                        cpu.gpr[reg] = cpu.read_u32(addr);
                        if reg == r2 as usize { break; }
                        reg = (reg + 1) & 15;
                        addr += 4;
                    }
                }
                0x92 => { // MVI
                    let addr = cpu.eff_addr(b2, 0, d2);
                    let imm = (hw0 & 0xFF) as u8;
                    cpu.write_u8(addr, imm);
                }
                0x95 => { // CLI
                    let addr = cpu.eff_addr(b2, 0, d2);
                    let imm = (hw0 & 0xFF) as u8;
                    let mem = cpu.read_u8(addr);
                    cpu.set_cmp_cc_unsigned(mem as u32, imm as u32);
                }
                0x94 | 0x96 | 0x97 => { // NI / OI / XI
                    let addr = cpu.eff_addr(b2, 0, d2);
                    let imm = (hw0 & 0xFF) as u8;
                    let m = cpu.read_u8(addr);
                    let res = match op {
                        0x94 => m & imm,
                        0x96 => m | imm,
                        _ => m ^ imm,
                    };
                    cpu.write_u8(addr, res);
                    cpu.psw.cc = if res == 0 { 0 } else { 1 };
                }
                0x9C => { // SIO Start I/O
                    let dev = cpu.eff_addr(b2, 0, d2);
                    channel_io::exec_sio(cpu, dev);
                }
                0x9D => { // TIO Test I/O
                    cpu.psw.cc = 0; // Device available
                }
                0xB2 => { // Custom Relaxed-SIMD HFP block FMA bridge
                    let a1 = cpu.gpr[r1 as usize];
                    let a2 = cpu.eff_addr(b2, 0, d2);
                    simd_ss::exec_hfp_fma_block(cpu, a1, a2);
                }
                _ => {}
            }
        }

        // ==================== SS Format (6 bytes) ====================
        _ => {
            cpu.ss_count += 1;
            let hw1 = cpu.read_u16(pc + 2);
            let hw2 = cpu.read_u16(pc + 4);
            let b1 = ((hw1 >> 12) & 0x0F) as u8;
            let d1 = hw1 & 0x0FFF;
            let b2 = ((hw2 >> 12) & 0x0F) as u8;
            let d2 = hw2 & 0x0FFF;
            let a1 = cpu.eff_addr(b1, 0, d1);
            let a2 = cpu.eff_addr(b2, 0, d2);

            if op >= 0xF0 {
                // Two 4-bit lengths (L1+1, L2+1)
                let l1 = (r1 as usize) + 1;
                let l2 = (r2 as usize) + 1;
                match op {
                    0xF2 => decimal::exec_pack(cpu, a1, l1, a2, l2),
                    0xF3 => decimal::exec_unpk(cpu, a1, l1, a2, l2),
                    0xF8 => decimal::exec_zap(cpu, a1, l1, a2, l2),
                    0xF9 => decimal::exec_cp(cpu, a1, l1, a2, l2),
                    0xFA => decimal::exec_ap(cpu, a1, l1, a2, l2),
                    0xFB => decimal::exec_sp(cpu, a1, l1, a2, l2),
                    0xFC => decimal::exec_mp(cpu, a1, l1, a2, l2),
                    0xFD => decimal::exec_dp(cpu, a1, l1, a2, l2),
                    _ => {}
                }
            } else {
                // Single 8-bit length L+1
                let length = ((hw0 & 0xFF) as usize) + 1;
                match op {
                    0xD2 | 0xD4 | 0xD6 | 0xD7 => simd_ss::exec_ss_logic(cpu, op, a1, a2, length),
                    0xD5 => simd_ss::exec_clc(cpu, a1, a2, length),
                    0xDC => simd_ss::exec_tr(cpu, a1, a2, length),
                    0xDD => simd_ss::exec_trt(cpu, a1, a2, length),
                    _ => {}
                }
            }
        }
    }

    if !jumped && !cpu.halted {
        cpu.psw.ic = next_pc;
    }
}
