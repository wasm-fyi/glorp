use crate::state::XtensaLx6;

#[inline(always)]
fn sext(val: u32, bits: u32) -> i32 {
    let shift = 32 - bits;
    ((val << shift) as i32) >> shift
}

#[inline(always)]
fn b4const(idx: u32) -> i32 {
    const TBL: [i32; 16] = [-1, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16, 32, 64, 128, 256];
    TBL[(idx & 15) as usize]
}

#[inline(always)]
fn b4constu(idx: u32) -> u32 {
    const TBL: [u32; 16] = [32768, 65536, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16, 32, 64, 128, 256];
    TBL[(idx & 15) as usize]
}

pub fn step(cpu: &mut XtensaLx6) {
    if cpu.halted {
        return;
    }

    let pc = cpu.pc;
    let b0 = cpu.read8(pc) as u32;
    let b1 = cpu.read8(pc.wrapping_add(1)) as u32;

    cpu.insns += 1;

    // Xtensa ISA: bit 3 of byte 0 == 1 => 16-bit narrow instruction (op0 >= 8)
    let is_narrow = (b0 & 0x8) != 0;
    let mut next_pc = if is_narrow {
        cpu.narrow_insns += 1;
        pc.wrapping_add(2)
    } else {
        pc.wrapping_add(3)
    };

    if is_narrow {
        let insn = b0 | (b1 << 8);
        let op0 = insn & 0xF;
        let t = (insn >> 4) & 0xF;
        let s = (insn >> 8) & 0xF;
        let r = (insn >> 12) & 0xF;

        match op0 {
            8 => {
                // L32I.N at, as, imm4*4
                let addr = cpu.get_ar(s).wrapping_add(r * 4);
                let val = cpu.read32(addr);
                cpu.set_ar(t, val);
            }
            9 => {
                // S32I.N at, as, imm4*4
                let addr = cpu.get_ar(s).wrapping_add(r * 4);
                let val = cpu.get_ar(t);
                cpu.write32(addr, val);
            }
            10 => {
                // ADD.N ar, as, at
                let v = cpu.get_ar(s).wrapping_add(cpu.get_ar(t));
                cpu.set_ar(r, v);
            }
            11 => {
                // ADDI.N ar, as, imm (0 -> -1, 1..15 -> 1..15)
                let imm = if t == 0 { -1i32 } else { t as i32 };
                let v = (cpu.get_ar(s) as i32).wrapping_add(imm) as u32;
                cpu.set_ar(r, v);
            }
            12 => {
                // ST2: MOVI.N (t < 8) or BEQZ.N / BNEZ.N (t >= 8)
                if t < 8 {
                    // 7-bit imm = (r << 3) | t? In Xtensa ST2 MOVI.N:
                    // imm7 = ((t & 7) << 4) | r; if imm7[6:5] == 3 => negative (-32..-1)
                    let imm7 = ((t & 7) << 4) | r;
                    let val = if (imm7 & 0x60) == 0x60 {
                        (imm7 as i32) - 128
                    } else {
                        imm7 as i32
                    };
                    cpu.set_ar(s, val as u32);
                } else {
                    let imm6 = ((t & 3) << 4) | r;
                    let target = pc.wrapping_add(4).wrapping_add(imm6);
                    let src = cpu.get_ar(s);
                    let is_bnez = (t & 4) != 0;
                    if (!is_bnez && src == 0) || (is_bnez && src != 0) {
                        next_pc = target;
                    }
                }
            }
            13 => {
                // ST3
                if r == 0 {
                    // MOV.N at, as
                    let v = cpu.get_ar(s);
                    cpu.set_ar(t, v);
                } else if r == 15 {
                    match t {
                        0 => {
                            // RET.N
                            next_pc = cpu.get_ar(0);
                        }
                        1 => {
                            // RETW.N
                            let ret_pc = cpu.get_ar(0);
                            let inc = (ret_pc >> 30) & 3;
                            if inc == 0 {
                                cpu.halted = true;
                                return;
                            }
                            let cur_sp = cpu.get_ar(1);
                            let cur_wb = cpu.window_base;
                            cpu.window_start &= !(1 << cur_wb);
                            let prev_wb = (cur_wb + 16 - inc) & 15;
                            cpu.fill_window_for_retw(prev_wb, inc, cur_sp);
                            cpu.window_base = prev_wb;
                            next_pc = (pc & 0xC000_0000) | (ret_pc & 0x3FFF_FFFF);
                        }
                        3 => {
                            // NOP.N
                        }
                        6 => {
                            // Custom HALT / ILL.N sentinel for clean termination
                            cpu.halted = true;
                            return;
                        }
                        _ => {
                            cpu.halted = true;
                            return;
                        }
                    }
                }
            }
            _ => {
                cpu.halted = true;
                return;
            }
        }
    } else {
        let b2 = cpu.read8(pc.wrapping_add(2)) as u32;
        let insn = b0 | (b1 << 8) | (b2 << 16);
        let op0 = insn & 0xF;
        let t = (insn >> 4) & 0xF;
        let s = (insn >> 8) & 0xF;
        let r = (insn >> 12) & 0xF;
        let op1 = (insn >> 16) & 0xF;
        let op2 = (insn >> 20) & 0xF;

        match op0 {
            0 => {
                // QRST
                match op1 {
                    0 => {
                        match op2 {
                            0 => {
                                // SNM0
                                match r {
                                    0 => {
                                        if s == 0 && t == 0 {
                                            cpu.halted = true;
                                            return;
                                        }
                                    }
                                    2 => {
                                        // JR / JX
                                        if s == 0 && (t & 1) == 0 {
                                            // RET
                                            next_pc = cpu.get_ar(0);
                                        } else {
                                            next_pc = cpu.get_ar(s);
                                        }
                                    }
                                    3 => {
                                        // CALLX0/4/8/12
                                        let inc = t & 3;
                                        let target = cpu.get_ar(s);
                                        if inc == 0 {
                                            cpu.set_ar(0, next_pc);
                                        } else {
                                            cpu.set_callinc(inc);
                                            cpu.set_ar(inc * 4, (inc << 30) | (next_pc & 0x3FFF_FFFF));
                                        }
                                        cpu.calls += 1;
                                        next_pc = target;
                                    }
                                    _ => {}
                                }
                            }
                            1 => {
                                // SLLI ar, as, sa (sa = 32 - ((op2_lo? no, sa = 32 - ((r?)) wait: in Xtensa SLLI: sa = 32 - (((op2&1)<<4)|t) -> encoded in t + op2[0])
                                // Simpler: sa5 = 32 - (t | ((op2 & 1) << 4))
                                let sh = (32 - (t | ((op2 & 1) << 4))) & 31;
                                let v = cpu.get_ar(s).wrapping_shl(sh);
                                cpu.set_ar(r, v);
                            }
                            2 | 3 => {
                                // SRAI ar, at, sa (sa = s | ((op2 & 1) << 4))
                                let sh = s | ((op2 & 1) << 4);
                                let v = ((cpu.get_ar(t) as i32) >> sh) as u32;
                                cpu.set_ar(r, v);
                            }
                            4 => {
                                match r {
                                    0 => {
                                        if s == 0 && t == 0 {
                                            // NOP
                                        } else {
                                            // SSR as
                                            cpu.sar = cpu.get_ar(s) & 31;
                                        }
                                    }
                                    1 => {
                                        // SSL as
                                        cpu.sar = 32u32.wrapping_sub(cpu.get_ar(s) & 31);
                                    }
                                    2 => {
                                        // SSA8L as
                                        cpu.sar = (cpu.get_ar(s) & 3) * 8;
                                    }
                                    4 => {
                                        // SSAI imm5 = s | ((t & 1) << 4)
                                        cpu.sar = s | ((t & 1) << 4);
                                    }
                                    8 => {
                                        // ROTW imm4 (signed)
                                        let imm = sext(t, 4);
                                        cpu.window_base = ((cpu.window_base as i32) + imm).rem_euclid(16) as u32;
                                    }
                                    14 => {
                                        // NSA at, as (leading sign bits - 1)
                                        let v = cpu.get_ar(s) as i32;
                                        let cnt = if v < 0 { v.leading_ones() } else { v.leading_zeros() };
                                        cpu.set_ar(t, cnt.saturating_sub(1));
                                    }
                                    15 => {
                                        // NSAU at, as (leading zeros)
                                        cpu.set_ar(t, cpu.get_ar(s).leading_zeros());
                                    }
                                    _ => {}
                                }
                            }
                            5 => {
                                // SRLI ar, at, s
                                let v = cpu.get_ar(t) >> s;
                                cpu.set_ar(r, v);
                            }
                            8 => {
                                // SRC ar, as, at -> ((as << 32) | at) >> sar
                                let hi = cpu.get_ar(s) as u64;
                                let lo = cpu.get_ar(t) as u64;
                                let combined = (hi << 32) | lo;
                                let sh = cpu.sar & 63;
                                let res = if sh >= 32 {
                                    (hi >> (sh - 32)) as u32
                                } else {
                                    (combined >> sh) as u32
                                };
                                cpu.set_ar(r, res);
                            }
                            9 => {
                                // SRL ar, at (by SAR)
                                let sh = cpu.sar & 31;
                                cpu.set_ar(r, cpu.get_ar(t) >> sh);
                            }
                            10 => {
                                // SLL ar, as (by 32 - SAR)
                                let sh = 32u32.wrapping_sub(cpu.sar) & 31;
                                cpu.set_ar(r, cpu.get_ar(s) << sh);
                            }
                            11 => {
                                // SRA ar, at (by SAR)
                                let sh = cpu.sar & 31;
                                cpu.set_ar(r, ((cpu.get_ar(t) as i32) >> sh) as u32);
                            }
                            _ => {}
                        }
                    }
                    1 => {
                        let a = cpu.get_ar(s);
                        let b = cpu.get_ar(t);
                        let res = match op2 {
                            0 => {
                                // SLLI with op2_hi=1? Handle AND
                                a & b
                            }
                            1 => a & b,
                            2 => a | b,
                            3 => a ^ b,
                            _ => a,
                        };
                        cpu.set_ar(r, res);
                    }
                    2 => {
                        let a = cpu.get_ar(s) as i32;
                        let b = cpu.get_ar(t) as i32;
                        let res = match op2 {
                            8 => a.wrapping_add(b),
                            9 => a.wrapping_add(b.wrapping_mul(2)),  // ADDX2 (actually as*2 + at in Xtensa: a*2 + b)
                            10 => a.wrapping_mul(4).wrapping_add(b), // ADDX4
                            11 => a.wrapping_mul(8).wrapping_add(b), // ADDX8
                            12 => a.wrapping_sub(b),
                            13 => a.wrapping_mul(2).wrapping_sub(b), // SUBX2
                            14 => a.wrapping_mul(4).wrapping_sub(b), // SUBX4
                            15 => a.wrapping_mul(8).wrapping_sub(b), // SUBX8
                            _ => a,
                        };
                        // Note for ADDX2: fix op2==9 to a*2 + b
                        let fixed = if op2 == 9 { a.wrapping_mul(2).wrapping_add(b) } else { res };
                        cpu.set_ar(r, fixed as u32);
                    }
                    3 => {
                        match op2 {
                            2 => {
                                // SEXT ar, as, (t+7)
                                let bit = t + 7;
                                let v = cpu.get_ar(s);
                                cpu.set_ar(r, sext(v, bit + 1) as u32);
                            }
                            3 => {
                                // CLAMPS ar, as, (t+7)
                                let bits = t + 7;
                                let max_v = (1i32 << bits) - 1;
                                let min_v = -(1i32 << bits);
                                let v = (cpu.get_ar(s) as i32).clamp(min_v, max_v);
                                cpu.set_ar(r, v as u32);
                            }
                            4 => cpu.set_ar(r, (cpu.get_ar(s) as i32).min(cpu.get_ar(t) as i32) as u32), // MIN
                            5 => cpu.set_ar(r, (cpu.get_ar(s) as i32).max(cpu.get_ar(t) as i32) as u32), // MAX
                            6 => cpu.set_ar(r, cpu.get_ar(s).min(cpu.get_ar(t))), // MINU
                            7 => cpu.set_ar(r, cpu.get_ar(s).max(cpu.get_ar(t))), // MAXU
                            8 => if cpu.get_ar(t) == 0 { cpu.set_ar(r, cpu.get_ar(s)); }, // MOVEQZ
                            9 => if cpu.get_ar(t) != 0 { cpu.set_ar(r, cpu.get_ar(s)); }, // MOVNEZ
                            10 => if (cpu.get_ar(t) as i32) < 0 { cpu.set_ar(r, cpu.get_ar(s)); }, // MOVLTZ
                            11 => if (cpu.get_ar(t) as i32) >= 0 { cpu.set_ar(r, cpu.get_ar(s)); }, // MOVGEZ
                            _ => {}
                        }
                    }
                    4 | 5 => {
                        // EXTUI ar, at, shiftimm, maskimm
                        let shiftimm = s | ((op1 & 1) << 4);
                        let mask_bits = op2 + 1;
                        let mask = if mask_bits >= 32 { u32::MAX } else { (1u32 << mask_bits) - 1 };
                        let v = (cpu.get_ar(t) >> shiftimm) & mask;
                        cpu.set_ar(r, v);
                    }
                    6 => {
                        // ABS / NEG
                        let a = cpu.get_ar(t) as i32;
                        let res = match s {
                            1 => a.wrapping_neg(),
                            3 => a.wrapping_abs(),
                            _ => a,
                        };
                        cpu.set_ar(r, res as u32);
                    }
                    8 => {
                        // MULL / MULUH / MULSH
                        let a = cpu.get_ar(s);
                        let b = cpu.get_ar(t);
                        let res = match op2 {
                            8 => a.wrapping_mul(b),
                            10 => (((a as u64) * (b as u64)) >> 32) as u32,
                            11 => (((a as i32 as i64) * (b as i32 as i64)) >> 32) as u32,
                            _ => 0,
                        };
                        cpu.set_ar(r, res);
                    }
                    12 => {
                        // MUL16U (op2=12) / MUL16S (op2=13)
                        let a = cpu.get_ar(s) & 0xFFFF;
                        let b = cpu.get_ar(t) & 0xFFFF;
                        let res = if op2 == 13 {
                            ((a as i16 as i32).wrapping_mul(b as i16 as i32)) as u32
                        } else {
                            a.wrapping_mul(b)
                        };
                        cpu.set_ar(r, res);
                    }
                    _ => {}
                }
            }
            1 => {
                // L32R at, imm16 (PC-relative negative 16-bit word offset)
                let imm16 = (insn >> 8) & 0xFFFF;
                let off = (0xFFFF_0000u32 | imm16) << 2;
                let addr = ((pc.wrapping_add(3)) & !3).wrapping_add(off);
                let val = cpu.read32(addr);
                cpu.set_ar(t, val);
            }
            2 => {
                // LSAI: loads, stores, MOVI, ADDI, ADDMI
                let imm8 = (insn >> 16) & 0xFF;
                let base = cpu.get_ar(s);
                match r {
                    0 => cpu.set_ar(t, cpu.read8(base.wrapping_add(imm8)) as u32), // L8UI
                    1 => cpu.set_ar(t, cpu.read16(base.wrapping_add(imm8 * 2)) as u32), // L16UI
                    2 => cpu.set_ar(t, cpu.read32(base.wrapping_add(imm8 * 4))), // L32I
                    4 => cpu.write8(base.wrapping_add(imm8), cpu.get_ar(t) as u8), // S8I
                    5 => cpu.write16(base.wrapping_add(imm8 * 2), cpu.get_ar(t) as u16), // S16I
                    6 => cpu.write32(base.wrapping_add(imm8 * 4), cpu.get_ar(t)), // S32I
                    9 => cpu.set_ar(t, (cpu.read16(base.wrapping_add(imm8 * 2)) as i16 as i32) as u32), // L16SI
                    10 => {
                        // MOVI at, imm12 (imm12 = (s << 8) | imm8)
                        let imm12 = (s << 8) | imm8;
                        cpu.set_ar(t, sext(imm12, 12) as u32);
                    }
                    12 => {
                        // ADDI at, as, imm8 (signed)
                        let v = (cpu.get_ar(s) as i32).wrapping_add(sext(imm8, 8));
                        cpu.set_ar(t, v as u32);
                    }
                    13 => {
                        // ADDMI at, as, imm8*256
                        let v = (cpu.get_ar(s) as i32).wrapping_add(sext(imm8, 8) << 8);
                        cpu.set_ar(t, v as u32);
                    }
                    _ => {}
                }
            }
            5 => {
                // CALLN: CALL0 / CALL4 / CALL8 / CALL12
                let n = t & 3;
                let off18 = (insn >> 6) & 0x3FFFF;
                let target = ((pc & !3).wrapping_add(4)).wrapping_add((sext(off18, 18) << 2) as u32);
                if n == 0 {
                    cpu.set_ar(0, next_pc);
                } else {
                    cpu.set_callinc(n);
                    cpu.set_ar(n * 4, (n << 30) | (next_pc & 0x3FFF_FFFF));
                }
                cpu.calls += 1;
                next_pc = target;
            }
            6 => {
                // SI: J, BZ, BI0, BI1, ENTRY, LOOP
                let n = t & 3;
                match n {
                    0 => {
                        // J offset18
                        let off18 = (insn >> 6) & 0x3FFFF;
                        next_pc = pc.wrapping_add(4).wrapping_add(sext(off18, 18) as u32);
                    }
                    1 => {
                        // BZ: BEQZ, BNEZ, BLTZ, BGEZ (s = reg, imm12 in [23:12])
                        let m = (t >> 2) & 3;
                        let imm12 = (insn >> 12) & 0xFFF;
                        let v = cpu.get_ar(s) as i32;
                        let take = match m {
                            0 => v == 0,
                            1 => v != 0,
                            2 => v < 0,
                            _ => v >= 0,
                        };
                        if take {
                            next_pc = pc.wrapping_add(4).wrapping_add(sext(imm12, 12) as u32);
                        }
                    }
                    2 => {
                        // BI0: BEQI, BNEI, BLTI, BGEI (r = b4const index, imm8 = [23:16])
                        let m = (t >> 2) & 3;
                        let imm8 = (insn >> 16) & 0xFF;
                        let v = cpu.get_ar(s) as i32;
                        let c = b4const(r);
                        let take = match m {
                            0 => v == c,
                            1 => v != c,
                            2 => v < c,
                            _ => v >= c,
                        };
                        if take {
                            next_pc = pc.wrapping_add(4).wrapping_add(sext(imm8, 8) as u32);
                        }
                    }
                    3 => {
                        let m = (t >> 2) & 3;
                        let imm8 = (insn >> 16) & 0xFF;
                        match m {
                            0 => {
                                // ENTRY as, imm12*8 (r = [15:12], imm8 = [23:16] -> imm12 = (imm8 << 4) | r? In Xtensa ENTRY: imm12 = insn[23:12])
                                // Wait: ENTRY format has s=[11:8], imm12=[23:12], t=[7:4]=0b0011 (m=0, n=3)
                                let imm12 = (insn >> 12) & 0xFFF;
                                let frame_bytes = imm12 * 8;
                                let inc = cpu.callinc();
                                let old_sp = cpu.get_ar(s);
                                let new_wb = (cpu.window_base + inc) & 15;
                                cpu.spill_windows_for_entry(new_wb);
                                cpu.window_base = new_wb;
                                cpu.window_start |= 1 << new_wb;
                                cpu.set_ar(s, old_sp.wrapping_sub(frame_bytes));
                            }
                            1 => {
                                // B1: LOOP / LOOPNEZ / LOOPGTZ (r = 8/9/10)
                                let cnt = cpu.get_ar(s);
                                let target = pc.wrapping_add(4).wrapping_add(imm8);
                                let enter = match r {
                                    8 => true,                // LOOP
                                    9 => cnt != 0,            // LOOPNEZ
                                    10 => (cnt as i32) > 0,   // LOOPGTZ
                                    _ => false,
                                };
                                if enter {
                                    cpu.lbeg = next_pc;
                                    cpu.lend = target;
                                    cpu.lcount = cnt.wrapping_sub(1);
                                } else {
                                    next_pc = target;
                                }
                            }
                            2 | 3 => {
                                // BLTUI / BGEUI
                                let v = cpu.get_ar(s);
                                let c = b4constu(r);
                                let take = if m == 2 { v < c } else { v >= c };
                                if take {
                                    next_pc = pc.wrapping_add(4).wrapping_add(sext(imm8, 8) as u32);
                                }
                            }
                            _ => {}
                        }
                    }
                    _ => {}
                }
            }
            7 => {
                // B: BEQ, BNE, BLT, BGE, BLTU, BGEU, BBCI, BBSI
                let imm8 = (insn >> 16) & 0xFF;
                let vs = cpu.get_ar(s);
                let vt = cpu.get_ar(t);
                let take = match r {
                    1 => vs == vt,                               // BEQ
                    2 => (vs as i32) < (vt as i32),              // BLT
                    3 => vs < vt,                                // BLTU
                    6 => (vs >> (t & 31)) & 1 == 0,              // BBCI (low 5 bits)
                    9 => vs != vt,                               // BNE
                    10 => (vs as i32) >= (vt as i32),            // BGE
                    11 => vs >= vt,                              // BGEU
                    14 => (vs >> (t & 31)) & 1 != 0,             // BBSI
                    _ => false,
                };
                if take {
                    next_pc = pc.wrapping_add(4).wrapping_add(sext(imm8, 8) as u32);
                }
            }
            _ => {
                cpu.halted = true;
                return;
            }
        }
    }

    // Zero-overhead hardware loop check (if PC reached LEND and LCOUNT > 0)
    if next_pc == cpu.lend && cpu.lcount > 0 {
        cpu.lcount -= 1;
        cpu.loop_iters += 1;
        next_pc = cpu.lbeg;
    }

    cpu.pc = next_pc;
}
