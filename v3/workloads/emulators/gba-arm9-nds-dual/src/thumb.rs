use crate::memory::NdsBus;
use crate::regs::{add_with_flags, sub_with_flags, ArmCpu, Cpsr, CpuKind};

/// Execute one 16-bit Thumb instruction. Returns cycle cost.
pub fn step_thumb(cpu: &mut ArmCpu, bus: &mut NdsBus) -> u32 {
    let pc = cpu.r[15] & !1;
    let insn = bus.read16(cpu.kind, pc);
    let next_pc = pc.wrapping_add(2);
    let pc_plus4 = pc.wrapping_add(4);
    cpu.r[15] = next_pc;
    cpu.instr_count += 1;

    match insn >> 13 {
        0 => {
            // Format 1 (shift) & Format 2 (add/sub)
            let op = (insn >> 11) & 3;
            let rd = (insn & 7) as usize;
            let rs = ((insn >> 3) & 7) as usize;
            if op == 3 {
                // Format 2: Add/Sub 3-operand
                let imm = ((insn >> 10) & 1) != 0;
                let sub = ((insn >> 9) & 1) != 0;
                let rn_or_imm = ((insn >> 6) & 7) as u32;
                let lhs = cpu.r[rs];
                let rhs = if imm {
                    rn_or_imm
                } else {
                    cpu.r[rn_or_imm as usize]
                };
                let (res, c, v) = if sub {
                    sub_with_flags(lhs, rhs, 1)
                } else {
                    add_with_flags(lhs, rhs, 0)
                };
                cpu.r[rd] = res;
                cpu.cpsr.set_nz(res);
                cpu.cpsr.set(Cpsr::C, c);
                cpu.cpsr.set(Cpsr::V, v);
            } else {
                // Format 1: Move shifted register
                let offset = ((insn >> 6) & 0x1F) as u32;
                let val = cpu.r[rs];
                let (res, c) = match op {
                    0 => {
                        if offset == 0 {
                            (val, cpu.cpsr.contains(Cpsr::C))
                        } else {
                            (val.wrapping_shl(offset), ((val >> (32 - offset)) & 1) != 0)
                        }
                    }
                    1 => {
                        if offset == 0 {
                            (0, (val & 0x8000_0000) != 0)
                        } else {
                            (val.wrapping_shr(offset), ((val >> (offset - 1)) & 1) != 0)
                        }
                    }
                    _ => {
                        if offset == 0 {
                            let s = (val & 0x8000_0000) != 0;
                            (if s { 0xFFFF_FFFF } else { 0 }, s)
                        } else {
                            (
                                ((val as i32).wrapping_shr(offset)) as u32,
                                ((val >> (offset - 1)) & 1) != 0,
                            )
                        }
                    }
                };
                cpu.r[rd] = res;
                cpu.cpsr.set_nz(res);
                cpu.cpsr.set(Cpsr::C, c);
            }
            1
        }
        1 => {
            // Format 3: MOV / CMP / ADD / SUB immediate 8-bit
            let op = (insn >> 11) & 3;
            let rd = ((insn >> 8) & 7) as usize;
            let imm = (insn & 0xFF) as u32;
            match op {
                0 => {
                    cpu.r[rd] = imm;
                    cpu.cpsr.set_nz(imm);
                }
                1 => {
                    let (r, c, v) = sub_with_flags(cpu.r[rd], imm, 1);
                    cpu.cpsr.set_nz(r);
                    cpu.cpsr.set(Cpsr::C, c);
                    cpu.cpsr.set(Cpsr::V, v);
                }
                2 => {
                    let (r, c, v) = add_with_flags(cpu.r[rd], imm, 0);
                    cpu.r[rd] = r;
                    cpu.cpsr.set_nz(r);
                    cpu.cpsr.set(Cpsr::C, c);
                    cpu.cpsr.set(Cpsr::V, v);
                }
                _ => {
                    let (r, c, v) = sub_with_flags(cpu.r[rd], imm, 1);
                    cpu.r[rd] = r;
                    cpu.cpsr.set_nz(r);
                    cpu.cpsr.set(Cpsr::C, c);
                    cpu.cpsr.set(Cpsr::V, v);
                }
            }
            1
        }
        2 => {
            if (insn & 0xFC00) == 0x4000 {
                // Format 4: ALU operations
                exec_thumb_alu(cpu, insn)
            } else if (insn & 0xFC00) == 0x4400 {
                // Format 5: Hi register operations / BX / BLX
                exec_thumb_hireg(cpu, insn, next_pc, pc_plus4)
            } else if (insn & 0xF800) == 0x4800 {
                // Format 6: PC-relative load
                let rd = ((insn >> 8) & 7) as usize;
                let imm = ((insn & 0xFF) as u32) << 2;
                let addr = (pc_plus4 & !3).wrapping_add(imm);
                cpu.r[rd] = bus.read32(cpu.kind, addr);
                3
            } else {
                // Format 7 & 8: Load/store with register offset
                let rd = (insn & 7) as usize;
                let rb = ((insn >> 3) & 7) as usize;
                let ro = ((insn >> 6) & 7) as usize;
                let addr = cpu.r[rb].wrapping_add(cpu.r[ro]);
                let sub_op = (insn >> 9) & 7;
                match sub_op {
                    0 => bus.write32(cpu.kind, addr, cpu.r[rd]), // STR
                    1 => bus.write16(cpu.kind, addr, cpu.r[rd] as u16), // STRH
                    2 => bus.write8(cpu.kind, addr, cpu.r[rd] as u8), // STRB
                    3 => cpu.r[rd] = (bus.read8(cpu.kind, addr) as i8 as i32) as u32, // LDSB
                    4 => cpu.r[rd] = bus.read32(cpu.kind, addr).rotate_right((addr & 3) * 8), // LDR
                    5 => cpu.r[rd] = bus.read16(cpu.kind, addr) as u32, // LDRH
                    6 => cpu.r[rd] = bus.read8(cpu.kind, addr) as u32, // LDRB
                    _ => cpu.r[rd] = (bus.read16(cpu.kind, addr) as i16 as i32) as u32, // LDSH
                }
                2
            }
        }
        3 => {
            // Format 9: Load/store with immediate offset (word/byte)
            let byte = ((insn >> 12) & 1) != 0;
            let load = ((insn >> 11) & 1) != 0;
            let off5 = ((insn >> 6) & 0x1F) as u32;
            let rb = ((insn >> 3) & 7) as usize;
            let rd = (insn & 7) as usize;
            let addr = cpu.r[rb].wrapping_add(if byte { off5 } else { off5 << 2 });
            match (load, byte) {
                (false, false) => bus.write32(cpu.kind, addr, cpu.r[rd]),
                (false, true) => bus.write8(cpu.kind, addr, cpu.r[rd] as u8),
                (true, false) => cpu.r[rd] = bus.read32(cpu.kind, addr).rotate_right((addr & 3) * 8),
                (true, true) => cpu.r[rd] = bus.read8(cpu.kind, addr) as u32,
            }
            2
        }
        4 => {
            if (insn & 0xF000) == 0x8000 {
                // Format 10: Load/store halfword imm
                let load = ((insn >> 11) & 1) != 0;
                let off = (((insn >> 6) & 0x1F) as u32) << 1;
                let rb = ((insn >> 3) & 7) as usize;
                let rd = (insn & 7) as usize;
                let addr = cpu.r[rb].wrapping_add(off);
                if load {
                    cpu.r[rd] = bus.read16(cpu.kind, addr) as u32;
                } else {
                    bus.write16(cpu.kind, addr, cpu.r[rd] as u16);
                }
            } else {
                // Format 11: SP-relative load/store
                let load = ((insn >> 11) & 1) != 0;
                let rd = ((insn >> 8) & 7) as usize;
                let off = ((insn & 0xFF) as u32) << 2;
                let addr = cpu.r[13].wrapping_add(off);
                if load {
                    cpu.r[rd] = bus.read32(cpu.kind, addr);
                } else {
                    bus.write32(cpu.kind, addr, cpu.r[rd]);
                }
            }
            2
        }
        5 => {
            if (insn & 0xF000) == 0xA000 {
                // Format 12: Load address (PC / SP)
                let use_sp = ((insn >> 11) & 1) != 0;
                let rd = ((insn >> 8) & 7) as usize;
                let imm = ((insn & 0xFF) as u32) << 2;
                let base = if use_sp { cpu.r[13] } else { pc_plus4 & !3 };
                cpu.r[rd] = base.wrapping_add(imm);
                1
            } else if (insn & 0xFF00) == 0xB000 {
                // Format 13: Add offset to SP
                let sub = ((insn >> 7) & 1) != 0;
                let imm = ((insn & 0x7F) as u32) << 2;
                cpu.r[13] = if sub {
                    cpu.r[13].wrapping_sub(imm)
                } else {
                    cpu.r[13].wrapping_add(imm)
                };
                1
            } else if (insn & 0xF600) == 0xB400 {
                // Format 14: PUSH / POP
                let pop = ((insn >> 11) & 1) != 0;
                let pclr = ((insn >> 8) & 1) != 0;
                let rlist = insn & 0xFF;
                if !pop {
                    let count = rlist.count_ones() + if pclr { 1 } else { 0 };
                    let mut sp = cpu.r[13].wrapping_sub(count * 4);
                    cpu.r[13] = sp;
                    for r in 0..8usize {
                        if (rlist & (1 << r)) != 0 {
                            bus.write32(cpu.kind, sp, cpu.r[r]);
                            sp = sp.wrapping_add(4);
                        }
                    }
                    if pclr {
                        bus.write32(cpu.kind, sp, cpu.r[14]);
                    }
                    count + 2
                } else {
                    let mut sp = cpu.r[13];
                    let mut count = 0u32;
                    for r in 0..8usize {
                        if (rlist & (1 << r)) != 0 {
                            cpu.r[r] = bus.read32(cpu.kind, sp);
                            sp = sp.wrapping_add(4);
                            count += 1;
                        }
                    }
                    if pclr {
                        let target = bus.read32(cpu.kind, sp);
                        sp = sp.wrapping_add(4);
                        count += 1;
                        if cpu.kind == CpuKind::Arm9 && (target & 1) == 0 {
                            cpu.cpsr.remove(Cpsr::T);
                            cpu.r[15] = target & !3;
                        } else {
                            cpu.r[15] = target & !1;
                        }
                    }
                    cpu.r[13] = sp;
                    count + 2
                }
            } else {
                1
            }
        }
        6 => {
            if (insn & 0xF000) == 0xC000 {
                // Format 15: LDMIA / STMIA
                let load = ((insn >> 11) & 1) != 0;
                let rb = ((insn >> 8) & 7) as usize;
                let rlist = insn & 0xFF;
                let mut addr = cpu.r[rb];
                let mut count = 0u32;
                if load {
                    for r in 0..8usize {
                        if (rlist & (1 << r)) != 0 {
                            cpu.r[r] = bus.read32(cpu.kind, addr);
                            addr = addr.wrapping_add(4);
                            count += 1;
                        }
                    }
                    if (rlist & (1 << rb)) == 0 {
                        cpu.r[rb] = addr;
                    }
                } else {
                    for r in 0..8usize {
                        if (rlist & (1 << r)) != 0 {
                            bus.write32(cpu.kind, addr, cpu.r[r]);
                            addr = addr.wrapping_add(4);
                            count += 1;
                        }
                    }
                    cpu.r[rb] = addr;
                }
                count + 2
            } else if (insn & 0xFF00) == 0xDF00 {
                // Format 17: SWI
                let imm = insn & 0xFF;
                cpu.swi_count += 1;
                if imm == 0x06 {
                    cpu.halted = true;
                } else if imm == 0xFF {
                    cpu.done = true;
                    cpu.halted = true;
                }
                3
            } else {
                // Format 16: Conditional branch
                let cond = ((insn >> 8) & 0xF) as u32;
                if cpu.check_cond(cond) {
                    let off = ((insn & 0xFF) as i8 as i32) << 1;
                    cpu.r[15] = pc_plus4.wrapping_add(off as u32) & !1;
                    return 3;
                }
                1
            }
        }
        _ => {
            if (insn & 0xF800) == 0xE000 {
                // Format 18: Unconditional branch
                let imm11 = (((insn & 0x7FF) as i32) << 21) >> 20;
                cpu.r[15] = pc_plus4.wrapping_add(imm11 as u32) & !1;
                3
            } else if (insn & 0xF800) == 0xF000 {
                // Format 19 prefix: LR = PC + 4 + (sign_ext(imm11) << 12)
                let imm11 = (((insn & 0x7FF) as i32) << 21) >> 9;
                cpu.r[14] = pc_plus4.wrapping_add(imm11 as u32);
                1
            } else if (insn & 0xE800) == 0xE800 {
                // Format 19 suffix: BL (H=11) or BLX (H=01 on ARM9)
                let is_bl = (insn & 0x1000) != 0;
                let off = ((insn & 0x7FF) as u32) << 1;
                let target = cpu.r[14].wrapping_add(off);
                cpu.r[14] = next_pc | 1;
                if !is_bl && cpu.kind == CpuKind::Arm9 {
                    cpu.cpsr.remove(Cpsr::T);
                    cpu.r[15] = target & !3;
                } else {
                    cpu.r[15] = target & !1;
                }
                3
            } else {
                1
            }
        }
    }
}

fn exec_thumb_alu(cpu: &mut ArmCpu, insn: u16) -> u32 {
    let op = (insn >> 6) & 0xF;
    let rs = ((insn >> 3) & 7) as usize;
    let rd = (insn & 7) as usize;
    let a = cpu.r[rd];
    let b = cpu.r[rs];
    match op {
        0 => {
            let r = a & b;
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
        }
        1 => {
            let r = a ^ b;
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
        }
        2 => {
            let s = b & 0xFF;
            let (r, c) = if s == 0 {
                (a, cpu.cpsr.contains(Cpsr::C))
            } else if s < 32 {
                (a.wrapping_shl(s), ((a >> (32 - s)) & 1) != 0)
            } else if s == 32 {
                (0, (a & 1) != 0)
            } else {
                (0, false)
            };
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
        }
        3 => {
            let s = b & 0xFF;
            let (r, c) = if s == 0 {
                (a, cpu.cpsr.contains(Cpsr::C))
            } else if s < 32 {
                (a.wrapping_shr(s), ((a >> (s - 1)) & 1) != 0)
            } else if s == 32 {
                (0, (a & 0x8000_0000) != 0)
            } else {
                (0, false)
            };
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
        }
        4 => {
            let s = b & 0xFF;
            let (r, c) = if s == 0 {
                (a, cpu.cpsr.contains(Cpsr::C))
            } else if s < 32 {
                (
                    ((a as i32).wrapping_shr(s)) as u32,
                    ((a >> (s - 1)) & 1) != 0,
                )
            } else {
                let sign = (a & 0x8000_0000) != 0;
                (if sign { 0xFFFF_FFFF } else { 0 }, sign)
            };
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
        }
        5 => {
            let c_in = if cpu.cpsr.contains(Cpsr::C) { 1 } else { 0 };
            let (r, c, v) = add_with_flags(a, b, c_in);
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        6 => {
            let c_in = if cpu.cpsr.contains(Cpsr::C) { 1 } else { 0 };
            let (r, c, v) = sub_with_flags(a, b, c_in);
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        7 => {
            let s = b & 0xFF;
            let (r, c) = if s == 0 {
                (a, cpu.cpsr.contains(Cpsr::C))
            } else {
                let m = s & 31;
                if m == 0 {
                    (a, (a & 0x8000_0000) != 0)
                } else {
                    (a.rotate_right(m), ((a >> (m - 1)) & 1) != 0)
                }
            };
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
        }
        8 => {
            cpu.cpsr.set_nz(a & b);
        }
        9 => {
            let (r, c, v) = sub_with_flags(0, b, 1);
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        10 => {
            let (r, c, v) = sub_with_flags(a, b, 1);
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        11 => {
            let (r, c, v) = add_with_flags(a, b, 0);
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        12 => {
            let r = a | b;
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
        }
        13 => {
            let r = a.wrapping_mul(b);
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
            return 3;
        }
        14 => {
            let r = a & !b;
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
        }
        _ => {
            let r = !b;
            cpu.r[rd] = r;
            cpu.cpsr.set_nz(r);
        }
    }
    1
}

fn exec_thumb_hireg(cpu: &mut ArmCpu, insn: u16, next_pc: u32, pc_plus4: u32) -> u32 {
    let op = (insn >> 8) & 3;
    let h1 = ((insn >> 7) & 1) as usize;
    let h2 = ((insn >> 6) & 1) as usize;
    let rs = (((insn >> 3) & 7) as usize) | (h2 << 3);
    let rd = ((insn & 7) as usize) | (h1 << 3);

    let rs_val = if rs == 15 { pc_plus4 } else { cpu.r[rs] };
    let rd_val = if rd == 15 { pc_plus4 } else { cpu.r[rd] };

    match op {
        0 => {
            // ADD
            let r = rd_val.wrapping_add(rs_val);
            if rd == 15 {
                cpu.r[15] = r & !1;
                return 3;
            }
            cpu.r[rd] = r;
        }
        1 => {
            // CMP
            let (r, c, v) = sub_with_flags(rd_val, rs_val, 1);
            cpu.cpsr.set_nz(r);
            cpu.cpsr.set(Cpsr::C, c);
            cpu.cpsr.set(Cpsr::V, v);
        }
        2 => {
            // MOV
            if rd == 15 {
                cpu.r[15] = rs_val & !1;
                return 3;
            }
            cpu.r[rd] = rs_val;
        }
        _ => {
            // BX / BLX
            if h1 == 1 && cpu.kind == CpuKind::Arm9 {
                cpu.r[14] = next_pc | 1;
            }
            if (rs_val & 1) != 0 {
                cpu.cpsr.insert(Cpsr::T);
                cpu.r[15] = rs_val & !1;
            } else {
                cpu.cpsr.remove(Cpsr::T);
                cpu.r[15] = rs_val & !3;
            }
            return 3;
        }
    }
    1
}
