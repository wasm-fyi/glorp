use crate::memory::NdsBus;
use crate::regs::{
    add_with_flags, barrel_shift_imm, barrel_shift_reg, saturating_add_i32, saturating_sub_i32,
    sub_with_flags, ArmCpu, Cpsr, CpuKind, CpuMode,
};

#[inline]
fn reg_read(cpu: &ArmCpu, r: usize, pc_plus8: u32) -> u32 {
    if r == 15 {
        pc_plus8
    } else {
        cpu.r[r]
    }
}

/// Execute one 32-bit ARM instruction. Returns cycle cost.
pub fn step_arm(cpu: &mut ArmCpu, bus: &mut NdsBus) -> u32 {
    let pc = cpu.r[15] & !3;
    let insn = bus.read32(cpu.kind, pc);
    let next_pc = pc.wrapping_add(4);
    let pc_plus8 = pc.wrapping_add(8);
    cpu.r[15] = next_pc;
    cpu.instr_count += 1;

    let cond = insn >> 28;
    // ARMv5TE unconditional BLX (immediate): 1111 101 H offset24
    if cond == 0xF {
        if cpu.kind == CpuKind::Arm9 && ((insn >> 25) & 0x7) == 0x5 {
            let h = (insn >> 24) & 1;
            let imm24 = ((insn & 0x00FF_FFFF) as i32) << 8 >> 8;
            let offset = (imm24 << 2) | ((h as i32) << 1);
            cpu.r[14] = next_pc;
            cpu.cpsr.insert(Cpsr::T);
            cpu.r[15] = pc_plus8.wrapping_add(offset as u32) & !1;
            return 3;
        }
        return 1;
    }

    if !cpu.check_cond(cond) {
        return 1;
    }

    let op_bits = (insn >> 25) & 0x7;

    match op_bits {
        0 => decode_group0(cpu, bus, insn, next_pc, pc_plus8),
        1 => decode_group1(cpu, insn, pc_plus8),
        2 => exec_single_transfer(cpu, bus, insn, pc_plus8, false),
        3 => {
            if (insn & 0x10) == 0 {
                exec_single_transfer(cpu, bus, insn, pc_plus8, true)
            } else {
                // Undefined
                1
            }
        }
        4 => exec_block_transfer(cpu, bus, insn, pc_plus8),
        5 => exec_branch(cpu, insn, next_pc, pc_plus8),
        6 => 1, // Coprocessor data transfer (unused)
        _ => decode_group7(cpu, insn, next_pc),
    }
}

fn decode_group0(
    cpu: &mut ArmCpu,
    bus: &mut NdsBus,
    insn: u32,
    next_pc: u32,
    pc_plus8: u32,
) -> u32 {
    // BX / BLX register: xxxx 0001 0010 1111 1111 1111 00 L 1 Rm
    if (insn & 0x0FFF_FFD0) == 0x012F_FF10 {
        let is_blx = ((insn >> 5) & 1) != 0;
        let rm = (insn & 0xF) as usize;
        let target = reg_read(cpu, rm, pc_plus8);
        if is_blx && cpu.kind == CpuKind::Arm9 {
            cpu.r[14] = next_pc;
        }
        if (target & 1) != 0 {
            cpu.cpsr.insert(Cpsr::T);
            cpu.r[15] = target & !1;
        } else {
            cpu.cpsr.remove(Cpsr::T);
            cpu.r[15] = target & !3;
        }
        return 3;
    }

    // ARMv5TE CLZ: xxxx 0001 0110 1111 Rd 1111 0001 Rm
    if cpu.kind == CpuKind::Arm9 && (insn & 0x0FFF_0FF0) == 0x016F_0F10 {
        let rd = ((insn >> 12) & 0xF) as usize;
        let rm = (insn & 0xF) as usize;
        let v = reg_read(cpu, rm, pc_plus8);
        cpu.r[rd] = v.leading_zeros();
        return 1;
    }

    // ARMv5TE Saturating arithmetic QADD / QSUB / QDADD / QDSUB
    if cpu.kind == CpuKind::Arm9 && (insn & 0x0F90_0FF0) == 0x0100_0050 {
        let op = (insn >> 21) & 3;
        let rn = ((insn >> 16) & 0xF) as usize;
        let rd = ((insn >> 12) & 0xF) as usize;
        let rm = (insn & 0xF) as usize;
        let a = reg_read(cpu, rm, pc_plus8) as i32;
        let b = reg_read(cpu, rn, pc_plus8) as i32;
        let (res, sat) = match op {
            0 => saturating_add_i32(a, b),
            1 => saturating_sub_i32(a, b),
            2 => {
                let (db, s1) = saturating_add_i32(b, b);
                let (r, s2) = saturating_add_i32(a, db);
                (r, s1 || s2)
            }
            _ => {
                let (db, s1) = saturating_add_i32(b, b);
                let (r, s2) = saturating_sub_i32(a, db);
                (r, s1 || s2)
            }
        };
        cpu.r[rd] = res as u32;
        if sat {
            cpu.cpsr.insert(Cpsr::Q);
        }
        return 1;
    }

    // ARMv5TE Signed halfword DSP multiplies (SMLAxy, SMLAWy, SMULWy, SMLALxy, SMULxy)
    if cpu.kind == CpuKind::Arm9 && (insn & 0x0F90_0090) == 0x0100_0080 {
        let op = (insn >> 21) & 3;
        let rd = ((insn >> 16) & 0xF) as usize;
        let rn = ((insn >> 12) & 0xF) as usize;
        let rs = ((insn >> 8) & 0xF) as usize;
        let rm = (insn & 0xF) as usize;
        let x_top = ((insn >> 5) & 1) != 0;
        let y_top = ((insn >> 6) & 1) != 0;
        let v_rm = cpu.r[rm];
        let v_rs = cpu.r[rs];
        let op1 = if x_top {
            ((v_rm >> 16) as i16) as i32
        } else {
            (v_rm as i16) as i32
        };
        let op2 = if y_top {
            ((v_rs >> 16) as i16) as i32
        } else {
            (v_rs as i16) as i32
        };
        match op {
            0 => {
                // SMLAxy
                let prod = op1.wrapping_mul(op2);
                let acc = cpu.r[rn] as i32;
                let (sum, ovf) = prod.overflowing_add(acc);
                cpu.r[rd] = sum as u32;
                if ovf {
                    cpu.cpsr.insert(Cpsr::Q);
                }
            }
            1 => {
                // SMLAWy / SMULWy
                let prod = ((v_rm as i32 as i64) * (op2 as i64)) >> 16;
                if !x_top {
                    let acc = cpu.r[rn] as i32;
                    let (sum, ovf) = (prod as i32).overflowing_add(acc);
                    cpu.r[rd] = sum as u32;
                    if ovf {
                        cpu.cpsr.insert(Cpsr::Q);
                    }
                } else {
                    cpu.r[rd] = prod as u32;
                }
            }
            2 => {
                // SMLALxy
                let prod = (op1 as i64) * (op2 as i64);
                let cur = ((cpu.r[rd] as u64) << 32) | (cpu.r[rn] as u64);
                let sum = (cur as i64).wrapping_add(prod) as u64;
                cpu.r[rn] = sum as u32;
                cpu.r[rd] = (sum >> 32) as u32;
            }
            _ => {
                // SMULxy
                cpu.r[rd] = op1.wrapping_mul(op2) as u32;
            }
        }
        return 2;
    }

    // Multiply & Multiply-Long (bits 7..4 == 1001)
    if (insn & 0x0FC0_00F0) == 0x0000_0090 {
        return exec_multiply(cpu, insn);
    }
    if (insn & 0x0F80_00F0) == 0x0080_0090 {
        return exec_multiply_long(cpu, insn);
    }

    // Single Data Swap SWP / SWPB
    if (insn & 0x0FB0_0FF0) == 0x0100_0090 {
        let byte = ((insn >> 22) & 1) != 0;
        let rn = ((insn >> 16) & 0xF) as usize;
        let rd = ((insn >> 12) & 0xF) as usize;
        let rm = (insn & 0xF) as usize;
        let addr = cpu.r[rn];
        let val = cpu.r[rm];
        if byte {
            let old = bus.read8(cpu.kind, addr) as u32;
            bus.write8(cpu.kind, addr, val as u8);
            cpu.r[rd] = old;
        } else {
            let old = bus.read32(cpu.kind, addr).rotate_right((addr & 3) * 8);
            bus.write32(cpu.kind, addr, val);
            cpu.r[rd] = old;
        }
        return 4;
    }

    // Halfword / Signed / Doubleword Data Transfer (bits 7 == 1, bit 4 == 1, bits 6..5 != 00)
    if (insn & 0x0E00_0090) == 0x0000_0090 && ((insn >> 5) & 3) != 0 {
        return exec_halfword_transfer(cpu, bus, insn, pc_plus8);
    }

    // MRS / MSR (register)
    if (insn & 0x0FBF_0FFF) == 0x010F_0000 {
        let use_spsr = ((insn >> 22) & 1) != 0;
        let rd = ((insn >> 12) & 0xF) as usize;
        cpu.r[rd] = if use_spsr {
            cpu.current_spsr().bits()
        } else {
            cpu.cpsr.bits()
        };
        return 1;
    }
    if (insn & 0x0FB0_FFF0) == 0x0120_F000 {
        let rm = (insn & 0xF) as usize;
        let val = cpu.r[rm];
        return exec_msr(cpu, insn, val);
    }

    // Standard Data Processing (register / register-shifted-by-register)
    exec_data_proc(cpu, insn, pc_plus8, false)
}

fn decode_group1(cpu: &mut ArmCpu, insn: u32, pc_plus8: u32) -> u32 {
    // MSR immediate: xxxx 0011 0 R 10 mask 1111 rot imm8
    if (insn & 0x0FB0_F000) == 0x0320_F000 {
        let imm = insn & 0xFF;
        let rot = ((insn >> 8) & 0xF) * 2;
        return exec_msr(cpu, insn, imm.rotate_right(rot));
    }
    exec_data_proc(cpu, insn, pc_plus8, true)
}

fn exec_msr(cpu: &mut ArmCpu, insn: u32, val: u32) -> u32 {
    let use_spsr = ((insn >> 22) & 1) != 0;
    let field_mask = (insn >> 16) & 0xF;
    let mut mask = 0u32;
    if (field_mask & 1) != 0 && cpu.cpsr.mode() != CpuMode::User {
        mask |= 0x0000_00FF;
    }
    if (field_mask & 2) != 0 && cpu.cpsr.mode() != CpuMode::User {
        mask |= 0x0000_FF00;
    }
    if (field_mask & 4) != 0 && cpu.cpsr.mode() != CpuMode::User {
        mask |= 0x00FF_0000;
    }
    if (field_mask & 8) != 0 {
        mask |= 0xFF00_0000;
    }
    if use_spsr {
        let cur = cpu.current_spsr().bits();
        cpu.set_current_spsr(Cpsr::from_bits_retain((cur & !mask) | (val & mask)));
    } else {
        let old_mode = cpu.cpsr.mode();
        let next = (cpu.cpsr.bits() & !mask) | (val & mask);
        let new_mode = CpuMode::from_bits(next);
        if new_mode != old_mode {
            cpu.switch_mode(new_mode);
        }
        cpu.cpsr = Cpsr::from_bits_retain(next);
    }
    1
}

fn exec_data_proc(cpu: &mut ArmCpu, insn: u32, pc_plus8: u32, is_imm: bool) -> u32 {
    let opcode = (insn >> 21) & 0xF;
    let set_flags = ((insn >> 20) & 1) != 0;
    let rn_idx = ((insn >> 16) & 0xF) as usize;
    let rd_idx = ((insn >> 12) & 0xF) as usize;

    let carry_in = cpu.cpsr.contains(Cpsr::C);
    let mut rn_val = reg_read(cpu, rn_idx, pc_plus8);

    let (op2, shifter_carry) = if is_imm {
        let imm = insn & 0xFF;
        let rot = ((insn >> 8) & 0xF) * 2;
        if rot == 0 {
            (imm, carry_in)
        } else {
            let v = imm.rotate_right(rot);
            (v, (v & 0x8000_0000) != 0)
        }
    } else {
        let rm_idx = (insn & 0xF) as usize;
        let shift_type = (insn >> 5) & 3;
        if (insn & 0x10) == 0 {
            let amount = (insn >> 7) & 0x1F;
            let rm_val = reg_read(cpu, rm_idx, pc_plus8);
            barrel_shift_imm(rm_val, shift_type, amount, carry_in)
        } else {
            // Register-shifted by register: PC reads as PC+12
            let rs_idx = ((insn >> 8) & 0xF) as usize;
            let pc12 = pc_plus8.wrapping_add(4);
            if rn_idx == 15 {
                rn_val = pc12;
            }
            let rm_val = reg_read(cpu, rm_idx, pc12);
            let rs_val = cpu.r[rs_idx];
            barrel_shift_reg(rm_val, shift_type, rs_val, carry_in)
        }
    };

    let c_in = if carry_in { 1u32 } else { 0u32 };
    let mut write_rd = true;
    let mut carry_out = shifter_carry;
    let mut overflow_out = cpu.cpsr.contains(Cpsr::V);

    let result = match opcode {
        0x0 => rn_val & op2, // AND
        0x1 => rn_val ^ op2, // EOR
        0x2 => {
            let (r, c, v) = sub_with_flags(rn_val, op2, 1);
            carry_out = c;
            overflow_out = v;
            r
        } // SUB
        0x3 => {
            let (r, c, v) = sub_with_flags(op2, rn_val, 1);
            carry_out = c;
            overflow_out = v;
            r
        } // RSB
        0x4 => {
            let (r, c, v) = add_with_flags(rn_val, op2, 0);
            carry_out = c;
            overflow_out = v;
            r
        } // ADD
        0x5 => {
            let (r, c, v) = add_with_flags(rn_val, op2, c_in);
            carry_out = c;
            overflow_out = v;
            r
        } // ADC
        0x6 => {
            let (r, c, v) = sub_with_flags(rn_val, op2, c_in);
            carry_out = c;
            overflow_out = v;
            r
        } // SBC
        0x7 => {
            let (r, c, v) = sub_with_flags(op2, rn_val, c_in);
            carry_out = c;
            overflow_out = v;
            r
        } // RSC
        0x8 => {
            write_rd = false;
            rn_val & op2
        } // TST
        0x9 => {
            write_rd = false;
            rn_val ^ op2
        } // TEQ
        0xA => {
            write_rd = false;
            let (r, c, v) = sub_with_flags(rn_val, op2, 1);
            carry_out = c;
            overflow_out = v;
            r
        } // CMP
        0xB => {
            write_rd = false;
            let (r, c, v) = add_with_flags(rn_val, op2, 0);
            carry_out = c;
            overflow_out = v;
            r
        } // CMN
        0xC => rn_val | op2, // ORR
        0xD => op2,          // MOV
        0xE => rn_val & !op2, // BIC
        _ => !op2,           // MVN
    };

    if set_flags {
        if rd_idx == 15 && write_rd {
            // Restore CPSR from SPSR (exception return e.g. SUBS pc, lr, #4)
            let spsr = cpu.current_spsr();
            cpu.switch_mode(spsr.mode());
            cpu.cpsr = spsr;
        } else {
            cpu.cpsr.set_nz(result);
            cpu.cpsr.set(Cpsr::C, carry_out);
            cpu.cpsr.set(Cpsr::V, overflow_out);
        }
    }

    if write_rd {
        if rd_idx == 15 {
            if cpu.cpsr.is_thumb() {
                cpu.r[15] = result & !1;
            } else {
                cpu.r[15] = result & !3;
            }
            return 3;
        } else {
            cpu.r[rd_idx] = result;
        }
    }
    1
}

fn exec_multiply(cpu: &mut ArmCpu, insn: u32) -> u32 {
    let acc = ((insn >> 21) & 1) != 0;
    let set_flags = ((insn >> 20) & 1) != 0;
    let rd = ((insn >> 16) & 0xF) as usize;
    let rn = ((insn >> 12) & 0xF) as usize;
    let rs = ((insn >> 8) & 0xF) as usize;
    let rm = (insn & 0xF) as usize;

    let mut res = cpu.r[rm].wrapping_mul(cpu.r[rs]);
    if acc {
        res = res.wrapping_add(cpu.r[rn]);
    }
    cpu.r[rd] = res;
    if set_flags {
        cpu.cpsr.set_nz(res);
    }
    3
}

fn exec_multiply_long(cpu: &mut ArmCpu, insn: u32) -> u32 {
    let signed = ((insn >> 22) & 1) != 0;
    let acc = ((insn >> 21) & 1) != 0;
    let set_flags = ((insn >> 20) & 1) != 0;
    let rd_hi = ((insn >> 16) & 0xF) as usize;
    let rd_lo = ((insn >> 12) & 0xF) as usize;
    let rs = ((insn >> 8) & 0xF) as usize;
    let rm = (insn & 0xF) as usize;

    let prod: u64 = if signed {
        ((cpu.r[rm] as i32 as i64).wrapping_mul(cpu.r[rs] as i32 as i64)) as u64
    } else {
        (cpu.r[rm] as u64).wrapping_mul(cpu.r[rs] as u64)
    };
    let res = if acc {
        let cur = ((cpu.r[rd_hi] as u64) << 32) | (cpu.r[rd_lo] as u64);
        cur.wrapping_add(prod)
    } else {
        prod
    };
    cpu.r[rd_lo] = res as u32;
    cpu.r[rd_hi] = (res >> 32) as u32;
    if set_flags {
        cpu.cpsr.set(Cpsr::N, (res & (1u64 << 63)) != 0);
        cpu.cpsr.set(Cpsr::Z, res == 0);
    }
    4
}

fn exec_single_transfer(
    cpu: &mut ArmCpu,
    bus: &mut NdsBus,
    insn: u32,
    pc_plus8: u32,
    reg_offset: bool,
) -> u32 {
    let pre = ((insn >> 24) & 1) != 0;
    let up = ((insn >> 23) & 1) != 0;
    let byte = ((insn >> 22) & 1) != 0;
    let writeback = ((insn >> 21) & 1) != 0;
    let load = ((insn >> 20) & 1) != 0;
    let rn = ((insn >> 16) & 0xF) as usize;
    let rd = ((insn >> 12) & 0xF) as usize;

    let offset = if reg_offset {
        let rm = (insn & 0xF) as usize;
        let shift_type = (insn >> 5) & 3;
        let amount = (insn >> 7) & 0x1F;
        let (v, _) = barrel_shift_imm(cpu.r[rm], shift_type, amount, cpu.cpsr.contains(Cpsr::C));
        v
    } else {
        insn & 0xFFF
    };

    let base = reg_read(cpu, rn, pc_plus8);
    let ea = if up {
        base.wrapping_add(offset)
    } else {
        base.wrapping_sub(offset)
    };
    let addr = if pre { ea } else { base };

    if load {
        let val = if byte {
            bus.read8(cpu.kind, addr) as u32
        } else {
            bus.read32(cpu.kind, addr).rotate_right((addr & 3) * 8)
        };
        if !pre || writeback {
            if rn != rd {
                cpu.r[rn] = ea;
            }
        }
        if rd == 15 {
            if cpu.kind == CpuKind::Arm9 && (val & 1) != 0 {
                cpu.cpsr.insert(Cpsr::T);
                cpu.r[15] = val & !1;
            } else {
                cpu.r[15] = val & !3;
            }
            return 5;
        } else {
            cpu.r[rd] = val;
        }
        3
    } else {
        let val = if rd == 15 {
            pc_plus8.wrapping_add(4)
        } else {
            cpu.r[rd]
        };
        if byte {
            bus.write8(cpu.kind, addr, val as u8);
        } else {
            bus.write32(cpu.kind, addr, val);
        }
        if !pre || writeback {
            cpu.r[rn] = ea;
        }
        2
    }
}

fn exec_halfword_transfer(cpu: &mut ArmCpu, bus: &mut NdsBus, insn: u32, pc_plus8: u32) -> u32 {
    let pre = ((insn >> 24) & 1) != 0;
    let up = ((insn >> 23) & 1) != 0;
    let imm = ((insn >> 22) & 1) != 0;
    let writeback = ((insn >> 21) & 1) != 0;
    let load = ((insn >> 20) & 1) != 0;
    let rn = ((insn >> 16) & 0xF) as usize;
    let rd = ((insn >> 12) & 0xF) as usize;
    let sh = (insn >> 5) & 3;

    let offset = if imm {
        ((insn >> 4) & 0xF0) | (insn & 0xF)
    } else {
        cpu.r[(insn & 0xF) as usize]
    };

    let base = reg_read(cpu, rn, pc_plus8);
    let ea = if up {
        base.wrapping_add(offset)
    } else {
        base.wrapping_sub(offset)
    };
    let addr = if pre { ea } else { base };

    if load {
        let val = match sh {
            1 => bus.read16(cpu.kind, addr) as u32,                 // LDRH
            2 => (bus.read8(cpu.kind, addr) as i8 as i32) as u32,   // LDRSB
            _ => (bus.read16(cpu.kind, addr) as i16 as i32) as u32, // LDRSH
        };
        if (!pre || writeback) && rn != rd {
            cpu.r[rn] = ea;
        }
        cpu.r[rd] = val;
        3
    } else {
        match sh {
            1 => {
                // STRH
                bus.write16(cpu.kind, addr, cpu.r[rd] as u16);
            }
            2 if cpu.kind == CpuKind::Arm9 => {
                // LDRD
                let lo = bus.read32(cpu.kind, addr);
                let hi = bus.read32(cpu.kind, addr.wrapping_add(4));
                cpu.r[rd] = lo;
                if rd + 1 < 16 {
                    cpu.r[rd + 1] = hi;
                }
            }
            3 if cpu.kind == CpuKind::Arm9 => {
                // STRD
                bus.write32(cpu.kind, addr, cpu.r[rd]);
                if rd + 1 < 16 {
                    bus.write32(cpu.kind, addr.wrapping_add(4), cpu.r[rd + 1]);
                }
            }
            _ => {}
        }
        if !pre || writeback {
            cpu.r[rn] = ea;
        }
        2
    }
}

fn exec_block_transfer(cpu: &mut ArmCpu, bus: &mut NdsBus, insn: u32, pc_plus8: u32) -> u32 {
    let pre = ((insn >> 24) & 1) != 0;
    let up = ((insn >> 23) & 1) != 0;
    let s_bit = ((insn >> 22) & 1) != 0;
    let writeback = ((insn >> 21) & 1) != 0;
    let load = ((insn >> 20) & 1) != 0;
    let rn = ((insn >> 16) & 0xF) as usize;
    let rlist = insn & 0xFFFF;
    let count = rlist.count_ones();
    if count == 0 {
        return 2;
    }

    let base = cpu.r[rn];
    let mut addr = match (up, pre) {
        (true, false) => base,                                     // IA
        (true, true) => base.wrapping_add(4),                      // IB
        (false, false) => base.wrapping_sub(count * 4).wrapping_add(4), // DA
        (false, true) => base.wrapping_sub(count * 4),             // DB
    };
    let final_base = if up {
        base.wrapping_add(count * 4)
    } else {
        base.wrapping_sub(count * 4)
    };

    if load {
        for r in 0..16usize {
            if (rlist & (1 << r)) != 0 {
                let v = bus.read32(cpu.kind, addr);
                addr = addr.wrapping_add(4);
                if r == 15 {
                    if s_bit {
                        let spsr = cpu.current_spsr();
                        cpu.switch_mode(spsr.mode());
                        cpu.cpsr = spsr;
                    }
                    if cpu.kind == CpuKind::Arm9 && (v & 1) != 0 {
                        cpu.cpsr.insert(Cpsr::T);
                        cpu.r[15] = v & !1;
                    } else {
                        cpu.r[15] = v & !3;
                    }
                } else {
                    cpu.r[r] = v;
                }
            }
        }
        if writeback && (rlist & (1 << rn)) == 0 {
            cpu.r[rn] = final_base;
        }
    } else {
        for r in 0..16usize {
            if (rlist & (1 << r)) != 0 {
                let v = if r == 15 {
                    pc_plus8.wrapping_add(4)
                } else {
                    cpu.r[r]
                };
                bus.write32(cpu.kind, addr, v);
                addr = addr.wrapping_add(4);
            }
        }
        if writeback {
            cpu.r[rn] = final_base;
        }
    }
    count + 2
}

fn exec_branch(cpu: &mut ArmCpu, insn: u32, next_pc: u32, pc_plus8: u32) -> u32 {
    let link = ((insn >> 24) & 1) != 0;
    let imm24 = ((insn & 0x00FF_FFFF) as i32) << 8 >> 8;
    if link {
        cpu.r[14] = next_pc;
    }
    cpu.r[15] = pc_plus8.wrapping_add((imm24 << 2) as u32) & !3;
    3
}

fn decode_group7(cpu: &mut ArmCpu, insn: u32, next_pc: u32) -> u32 {
    // SWI: xxxx 1111 imm24
    if ((insn >> 24) & 0xF) == 0xF {
        let comment = (insn >> 16) & 0xFF;
        cpu.swi_count += 1;
        match comment {
            0x06 => {
                // Halt (Wait for IRQ)
                cpu.halted = true;
            }
            0xFF => {
                // Custom firmware completion marker
                cpu.done = true;
                cpu.halted = true;
            }
            _ => {
                // Fast BIOS SWI emulation (e.g. SWI 0x09 Div, 0x0D Sqrt, or vector)
                let vec_base = if cpu.kind == CpuKind::Arm9 {
                    0x0000_0008
                } else {
                    0x0380_0008
                };
                cpu.enter_exception(CpuMode::Supervisor, vec_base, next_pc);
            }
        }
        return 3;
    }

    // Coprocessor MRC / MCR (CP15 on ARM9)
    if cpu.kind == CpuKind::Arm9 && (insn & 0x10) != 0 {
        let cp = (insn >> 8) & 0xF;
        if cp == 15 {
            let is_mrc = ((insn >> 20) & 1) != 0;
            let cn = (insn >> 16) & 0xF;
            let rd = ((insn >> 12) & 0xF) as usize;
            let op2 = (insn >> 5) & 7;
            let cm = insn & 0xF;
            if is_mrc {
                let val = match (cn, cm, op2) {
                    (0, 0, 0) => 0x4105_9461, // ARM946E-S Main ID
                    (0, 0, 1) => 0x0F0D_2112, // Cache type
                    (1, 0, 0) => cpu.cp15_ctrl,
                    (9, 1, 0) => cpu.cp15_dtcm_base | 0x0A,
                    (9, 1, 1) => 0x0000_000C,
                    _ => 0,
                };
                cpu.r[rd] = val;
            } else {
                let val = cpu.r[rd];
                match (cn, cm, op2) {
                    (1, 0, 0) => cpu.cp15_ctrl = val,
                    (7, 0, 4) => cpu.halted = true, // Wait For Interrupt
                    (9, 1, 0) => cpu.cp15_dtcm_base = val & 0xFFFF_F000,
                    _ => {}
                }
            }
        }
        return 2;
    }
    1
}
