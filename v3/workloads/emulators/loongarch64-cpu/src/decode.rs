use core::arch::wasm32::*;
use crate::cpu::LoongCpu;
use crate::mmu::{AccessKind, RAM_SIZE};

#[inline]
fn sext(v: u32, bits: u32) -> i64 {
    let sh = 64 - bits;
    ((v as i64) << sh) >> sh
}

pub fn step(cpu: &mut LoongCpu) {
    if cpu.halted {
        return;
    }

    let pc_pa = match cpu.mmu.translate(cpu.pc, AccessKind::Fetch, &cpu.csr, &cpu.ram) {
        Ok(pa) => pa,
        Err(()) => {
            let va = cpu.pc;
            cpu.raise_exception(0x01, va);
            return;
        }
    };

    let insn = cpu.read_pa_u32(pc_pa);
    cpu.insn_count += 1;
    let next_pc = cpu.pc.wrapping_add(4);
    let mut jumped = false;

    let rd = (insn & 0x1F) as usize;
    let rj = ((insn >> 5) & 0x1F) as usize;
    let rk = ((insn >> 10) & 0x1F) as usize;

    // 1. HALT custom sentinel (BREAK 0x7FFF -> 0x002A7FFF)
    if insn == 0x002A_7FFF {
        cpu.halted = true;
        return;
    }

    // 2. SYSCALL (0x002B_0000..0x002B_7FFF) & ERTN (0x0648_3800)
    if (insn >> 15) == (0x002B_0000 >> 15) {
        cpu.pc = next_pc; // ERA = PC + 4 for syscall
        cpu.raise_exception(0x0B, 0);
        return;
    }
    if insn == 0x0648_3800 {
        cpu.exec_ertn();
        return;
    }

    // 3. CSR instructions: CSRRD (rj==0), CSRWR (rj==1), CSRXCHG (rj>=2)
    //    Encoding: [31:24]=0x04, [23:10]=csr_num, [9:5]=rj, [4:0]=rd
    if (insn >> 24) == 0x04 {
        cpu.csr_ops += 1;
        let csr_num = ((insn >> 10) & 0x3FFF) as u16;
        let old = cpu.csr.read(csr_num);
        if rj == 1 {
            cpu.csr.write(csr_num, cpu.gpr[rd]);
        } else if rj >= 2 {
            let mask = cpu.gpr[rj];
            let newv = (old & !mask) | (cpu.gpr[rd] & mask);
            cpu.csr.write(csr_num, newv);
        }
        cpu.set_reg(rd, old);
        cpu.pc = next_pc;
        return;
    }

    // 4. Bit-field instructions: BSTRINS.D / BSTRPICK.D (op6 = 0b000010 / 0b000011)
    let top6 = insn >> 26;
    if top6 == 0b000010 || top6 == 0b000011 {
        cpu.bitfield_ops += 1;
        let msbd = ((insn >> 16) & 0x3F) as u32;
        let lsbd = ((insn >> 10) & 0x3F) as u32;
        if msbd >= lsbd {
            let width = msbd - lsbd + 1;
            let mask = if width >= 64 { u64::MAX } else { ((1u64 << width) - 1) << lsbd };
            if top6 == 0b000010 {
                // BSTRINS.D
                let src = cpu.gpr[rj] << lsbd;
                let dst = (cpu.gpr[rd] & !mask) | (src & mask);
                cpu.set_reg(rd, dst);
            } else {
                // BSTRPICK.D
                let extracted = (cpu.gpr[rj] & mask) >> lsbd;
                cpu.set_reg(rd, extracted);
            }
        }
        cpu.pc = next_pc;
        return;
    }

    // 5. Branches: BEQ(0x16), BNE(0x17), BLT(0x18), BGE(0x19), BLTU(0x1A), BGEU(0x1B),
    //              JIRL(0x13), B(0x14), BL(0x15)
    match top6 {
        0x13 => { // JIRL
            let off = sext((insn >> 10) & 0xFFFF, 16) << 2;
            let target = (cpu.gpr[rj] as i64).wrapping_add(off) as u64;
            cpu.set_reg(rd, next_pc);
            cpu.pc = target;
            return;
        }
        0x14 | 0x15 => { // B / BL
            let lo16 = (insn >> 10) & 0xFFFF;
            let hi10 = insn & 0x3FF;
            let imm26 = (hi10 << 16) | lo16;
            let off = sext(imm26, 26) << 2;
            if top6 == 0x15 {
                cpu.set_reg(1, next_pc);
            }
            cpu.pc = (cpu.pc as i64).wrapping_add(off) as u64;
            return;
        }
        0x16..=0x1B => {
            let off = sext((insn >> 10) & 0xFFFF, 16) << 2;
            let a = cpu.gpr[rj];
            let b = cpu.gpr[rd];
            let take = match top6 {
                0x16 => a == b,
                0x17 => a != b,
                0x18 => (a as i64) < (b as i64),
                0x19 => (a as i64) >= (b as i64),
                0x1A => a < b,
                _ => a >= b,
            };
            if take {
                cpu.pc = (cpu.pc as i64).wrapping_add(off) as u64;
                jumped = true;
            }
        }
        _ => {}
    }
    if jumped {
        return;
    }

    // 6. 1RI20: LU12I.W (0x0A), LU32I.D (0x0B), PCADDU12I (0x0E)
    let top7 = insn >> 25;
    if top7 == 0x0A || top7 == 0x0B || top7 == 0x0E {
        let si20 = sext((insn >> 5) & 0xF_FFFF, 20);
        match top7 {
            0x0A => cpu.set_reg(rd, (si20 << 12) as u64),
            0x0B => {
                let lo = cpu.gpr[rd] & 0xFFFF_FFFF;
                cpu.set_reg(rd, lo | ((si20 as u64) << 32));
            }
            _ => cpu.set_reg(rd, (cpu.pc as i64).wrapping_add(si20 << 12) as u64),
        }
        cpu.pc = next_pc;
        return;
    }

    // 7. LL.D (0x22) / SC.D (0x23) [top8 = 0x22/0x23]
    let top8 = insn >> 24;
    if top8 == 0x22 || top8 == 0x23 {
        let si14 = sext((insn >> 10) & 0x3FFF, 14) << 2;
        let va = (cpu.gpr[rj] as i64).wrapping_add(si14) as u64;
        if top8 == 0x22 {
            // LL.D
            if let Ok(pa) = cpu.mmu.translate(va, AccessKind::Read, &cpu.csr, &cpu.ram) {
                let v = cpu.read_pa_u64(pa);
                cpu.ll_bit = true;
                cpu.ll_pa = pa;
                cpu.set_reg(rd, v);
                cpu.atomic_ops += 1;
            }
        } else {
            // SC.D
            if cpu.ll_bit {
                if let Ok(pa) = cpu.mmu.translate(va, AccessKind::Write, &cpu.csr, &cpu.ram) {
                    if pa == cpu.ll_pa {
                        cpu.write_pa_u64(pa, cpu.gpr[rd]);
                        cpu.set_reg(rd, 1);
                    } else {
                        cpu.set_reg(rd, 0);
                    }
                } else {
                    cpu.set_reg(rd, 0);
                }
            } else {
                cpu.set_reg(rd, 0);
            }
            cpu.ll_bit = false;
            cpu.atomic_ops += 1;
        }
        cpu.pc = next_pc;
        return;
    }

    // 8. 2RI12 ALU & Load/Store: top10 = insn >> 22
    let top10 = insn >> 22;
    let si12 = sext((insn >> 10) & 0xFFF, 12);
    let ui12 = ((insn >> 10) & 0xFFF) as u64;
    match top10 {
        0x008 => { cpu.set_reg(rd, (cpu.gpr[rj] as i32).wrapping_add(si12 as i32) as i64 as u64); cpu.pc = next_pc; return; } // ADDI.W
        0x00B => { cpu.set_reg(rd, (cpu.gpr[rj] as i64).wrapping_add(si12) as u64); cpu.pc = next_pc; return; } // ADDI.D
        0x00D => { cpu.set_reg(rd, cpu.gpr[rj] & ui12); cpu.pc = next_pc; return; } // ANDI
        0x00E => { cpu.set_reg(rd, cpu.gpr[rj] | ui12); cpu.pc = next_pc; return; } // ORI
        0x00F => { cpu.set_reg(rd, cpu.gpr[rj] ^ ui12); cpu.pc = next_pc; return; } // XORI
        0x0A0 => { // LD.B
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            if let Ok(b) = cpu.load_u8(va) { cpu.set_reg(rd, b as i8 as i64 as u64); }
            cpu.pc = next_pc; return;
        }
        0x0A2 => { // LD.W
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            if let Ok(w) = cpu.load_u32(va) { cpu.set_reg(rd, w as i32 as i64 as u64); }
            cpu.pc = next_pc; return;
        }
        0x0A3 => { // LD.D
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            if let Ok(d) = cpu.load_u64(va) { cpu.set_reg(rd, d); }
            cpu.pc = next_pc; return;
        }
        0x0A4 => { // ST.B
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            let _ = cpu.store_u8(va, (cpu.gpr[rd] & 0xFF) as u8);
            cpu.pc = next_pc; return;
        }
        0x0A6 => { // ST.W
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            let _ = cpu.store_u32(va, cpu.gpr[rd] as u32);
            cpu.pc = next_pc; return;
        }
        0x0A7 => { // ST.D
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            let _ = cpu.store_u64(va, cpu.gpr[rd]);
            cpu.pc = next_pc; return;
        }
        0x0B0 => { // VLD vr[rd], rj + si12
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            if let Ok(pa) = cpu.mmu.translate(va, AccessKind::Read, &cpu.csr, &cpu.ram) {
                let a = (pa as usize) & (RAM_SIZE - 16);
                cpu.vr[rd] = unsafe { v128_load(cpu.ram.as_ptr().add(a) as *const v128) };
            }
            cpu.pc = next_pc; return;
        }
        0x0B1 => { // VST vr[rd], rj + si12
            let va = (cpu.gpr[rj] as i64).wrapping_add(si12) as u64;
            if let Ok(pa) = cpu.mmu.translate(va, AccessKind::Write, &cpu.csr, &cpu.ram) {
                let a = (pa as usize) & (RAM_SIZE - 16);
                unsafe { v128_store(cpu.ram.as_mut_ptr().add(a) as *mut v128, cpu.vr[rd]) };
            }
            cpu.pc = next_pc; return;
        }
        _ => {}
    }

    // 9. 3R ALU, Atomic AM*, and LSX Relaxed-SIMD: top17 = insn >> 15
    let top17 = insn >> 15;
    let a = cpu.gpr[rj];
    let b = cpu.gpr[rk];
    match top17 {
        0x00020 => cpu.set_reg(rd, (a as i32).wrapping_add(b as i32) as i64 as u64), // ADD.W
        0x00021 => cpu.set_reg(rd, a.wrapping_add(b)), // ADD.D
        0x00023 => cpu.set_reg(rd, a.wrapping_sub(b)), // SUB.D
        0x00024 => cpu.set_reg(rd, if (a as i64) < (b as i64) { 1 } else { 0 }), // SLT
        0x00025 => cpu.set_reg(rd, if a < b { 1 } else { 0 }), // SLTU
        0x00028 => cpu.set_reg(rd, !(a | b)), // NOR
        0x00029 => cpu.set_reg(rd, a & b),    // AND
        0x0002A => cpu.set_reg(rd, a | b),    // OR
        0x0002B => cpu.set_reg(rd, a ^ b),    // XOR
        0x00031 => cpu.set_reg(rd, a << (b & 63)), // SLL.D
        0x00032 => cpu.set_reg(rd, a >> (b & 63)), // SRL.D
        0x00033 => cpu.set_reg(rd, ((a as i64) >> (b & 63)) as u64), // SRA.D
        0x0003B => cpu.set_reg(rd, a.wrapping_mul(b)), // MUL.D

        // Atomic AM* operations (rj = address, rk = value, rd = old)
        0x070C1 => { // AMSWAP.D
            if let Ok(pa) = cpu.mmu.translate(a, AccessKind::Write, &cpu.csr, &cpu.ram) {
                let old = cpu.read_pa_u64(pa);
                cpu.write_pa_u64(pa, b);
                cpu.set_reg(rd, old);
                cpu.atomic_ops += 1;
            }
        }
        0x070C3 => { // AMADD.D
            if let Ok(pa) = cpu.mmu.translate(a, AccessKind::Write, &cpu.csr, &cpu.ram) {
                let old = cpu.read_pa_u64(pa);
                cpu.write_pa_u64(pa, old.wrapping_add(b));
                cpu.set_reg(rd, old);
                cpu.atomic_ops += 1;
            }
        }
        0x070C5 => { // AMAND.D
            if let Ok(pa) = cpu.mmu.translate(a, AccessKind::Write, &cpu.csr, &cpu.ram) {
                let old = cpu.read_pa_u64(pa);
                cpu.write_pa_u64(pa, old & b);
                cpu.set_reg(rd, old);
                cpu.atomic_ops += 1;
            }
        }
        0x070C7 => { // AMOR.D
            if let Ok(pa) = cpu.mmu.translate(a, AccessKind::Write, &cpu.csr, &cpu.ram) {
                let old = cpu.read_pa_u64(pa);
                cpu.write_pa_u64(pa, old | b);
                cpu.set_reg(rd, old);
                cpu.atomic_ops += 1;
            }
        }

        // LSX 128-bit Vector ops mapped to Wasm 3.0 Relaxed-SIMD
        0x0E010 => { // VFMADD.S (exact integer-clamped f32x4)
            let lo = i32x4_splat(-1024);
            let hi = i32x4_splat(1024);
            let va = f32x4_convert_i32x4(i32x4_max(i32x4_min(cpu.vr[rj], hi), lo));
            let vb = f32x4_convert_i32x4(i32x4_max(i32x4_min(cpu.vr[rk], hi), lo));
            let vc = f32x4_convert_i32x4(i32x4_max(i32x4_min(cpu.vr[rd], hi), lo));
            cpu.vr[rd] = i32x4_trunc_sat_f32x4(f32x4_relaxed_madd(va, vb, vc));
            cpu.lsx_relaxed_ops += 1;
        }
        0x0E011 => { // VSHUF.B
            let idx = v128_and(cpu.vr[rk], i8x16_splat(0x0F));
            cpu.vr[rd] = i8x16_relaxed_swizzle(cpu.vr[rj], idx);
            cpu.lsx_relaxed_ops += 1;
        }
        0x0E012 => { // VBITSEL.V (canonical mask from vr[rd] > 0)
            let mask = i32x4_gt(cpu.vr[rd], i32x4_splat(0));
            cpu.vr[rd] = i32x4_relaxed_laneselect(cpu.vr[rj], cpu.vr[rk], mask);
            cpu.lsx_relaxed_ops += 1;
        }
        0x0E013 => { // VMADD.I8 (relaxed dot i8x16 * i7x16 + acc)
            let weights = v128_and(cpu.vr[rk], i8x16_splat(0x7F));
            cpu.vr[rd] = i32x4_relaxed_dot_i8x16_i7x16_add(cpu.vr[rj], weights, cpu.vr[rd]);
            cpu.lsx_relaxed_ops += 1;
        }
        _ => {}
    }

    cpu.pc = next_pc;
}
