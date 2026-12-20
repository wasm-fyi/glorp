/// RISC-V 16-bit Compressed (RVC) to 32-bit RV64I canonical instruction expander.

fn encI(imm: i32, rs1: u32, funct3: u32, rd: u32, opcode: u32) u32 {
    const uimm: u32 = @bitCast(imm);
    return ((uimm & 0xFFF) << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode;
}

fn encS(imm: i32, rs2: u32, rs1: u32, funct3: u32, opcode: u32) u32 {
    const uimm: u32 = @bitCast(imm);
    const hi = (uimm >> 5) & 0x7F;
    const lo = uimm & 0x1F;
    return (hi << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (lo << 7) | opcode;
}

fn encR(funct7: u32, rs2: u32, rs1: u32, funct3: u32, rd: u32, opcode: u32) u32 {
    return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode;
}

fn encU(imm20: u32, rd: u32, opcode: u32) u32 {
    return (imm20 & 0xFFFF_F000) | (rd << 7) | opcode;
}

fn encB(imm: i32, rs2: u32, rs1: u32, funct3: u32) u32 {
    const u: u32 = @bitCast(imm);
    const b12 = (u >> 12) & 1;
    const b10_5 = (u >> 5) & 0x3F;
    const b4_1 = (u >> 1) & 0xF;
    const b11 = (u >> 11) & 1;
    return (b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (b4_1 << 8) | (b11 << 7) | 0x63;
}

fn encJ(imm: i32, rd: u32) u32 {
    const u: u32 = @bitCast(imm);
    const b20 = (u >> 20) & 1;
    const b10_1 = (u >> 1) & 0x3FF;
    const b11 = (u >> 11) & 1;
    const b19_12 = (u >> 12) & 0xFF;
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | (rd << 7) | 0x6F;
}

fn signExt(val: u32, bits: u5) i32 {
    const shift: u5 = @intCast(32 - @as(u6, bits));
    const s: i32 = @bitCast(val << shift);
    return s >> shift;
}

pub fn expandRvc(c: u16) ?u32 {
    const insn: u32 = c;
    const op = insn & 3;
    const funct3 = (insn >> 13) & 7;

    switch (op) {
        0 => {
            // Quadrant 0
            const rd_p = 8 + ((insn >> 2) & 7);
            const rs1_p = 8 + ((insn >> 7) & 7);
            switch (funct3) {
                0 => {
                    // C.ADDI4SPN: addi rd', x2, nzuimm
                    const nzuimm = (((insn >> 11) & 3) << 4) |
                        (((insn >> 7) & 0xF) << 6) |
                        (((insn >> 6) & 1) << 2) |
                        (((insn >> 5) & 1) << 3);
                    if (nzuimm == 0) return null;
                    return encI(@intCast(nzuimm), 2, 0, rd_p, 0x13);
                },
                2 => {
                    // C.LW: lw rd', offset(rs1')
                    const off = (((insn >> 10) & 7) << 3) |
                        (((insn >> 6) & 1) << 2) |
                        (((insn >> 5) & 1) << 6);
                    return encI(@intCast(off), rs1_p, 2, rd_p, 0x03);
                },
                3 => {
                    // C.LD (RV64C): ld rd', offset(rs1')
                    const off = (((insn >> 10) & 7) << 3) | (((insn >> 5) & 3) << 6);
                    return encI(@intCast(off), rs1_p, 3, rd_p, 0x03);
                },
                6 => {
                    // C.SW: sw rs2', offset(rs1')
                    const off = (((insn >> 10) & 7) << 3) |
                        (((insn >> 6) & 1) << 2) |
                        (((insn >> 5) & 1) << 6);
                    return encS(@intCast(off), rd_p, rs1_p, 2, 0x23);
                },
                7 => {
                    // C.SD (RV64C): sd rs2', offset(rs1')
                    const off = (((insn >> 10) & 7) << 3) | (((insn >> 5) & 3) << 6);
                    return encS(@intCast(off), rd_p, rs1_p, 3, 0x23);
                },
                else => return null,
            }
        },
        1 => {
            // Quadrant 1
            const rd = (insn >> 7) & 0x1F;
            const rd_p = 8 + ((insn >> 7) & 7);
            const rs2_p = 8 + ((insn >> 2) & 7);
            const imm6_raw = (((insn >> 12) & 1) << 5) | ((insn >> 2) & 0x1F);
            const imm6 = signExt(imm6_raw, 6);

            switch (funct3) {
                0 => {
                    // C.NOP / C.ADDI
                    return encI(imm6, rd, 0, rd, 0x13);
                },
                1 => {
                    // C.ADDIW (RV64C)
                    if (rd == 0) return null;
                    return encI(imm6, rd, 0, rd, 0x1B);
                },
                2 => {
                    // C.LI: addi rd, x0, imm6
                    return encI(imm6, 0, 0, rd, 0x13);
                },
                3 => {
                    if (rd == 2) {
                        // C.ADDI16SP
                        const nz = (((insn >> 12) & 1) << 9) |
                            (((insn >> 6) & 1) << 4) |
                            (((insn >> 5) & 1) << 6) |
                            (((insn >> 3) & 3) << 7) |
                            (((insn >> 2) & 1) << 5);
                        if (nz == 0) return null;
                        return encI(signExt(nz, 10), 2, 0, 2, 0x13);
                    } else {
                        // C.LUI
                        if (imm6_raw == 0) return null;
                        const uimm: u32 = @bitCast(imm6 << 12);
                        return encU(uimm, rd, 0x37);
                    }
                },
                4 => {
                    const sub = (insn >> 10) & 3;
                    const shamt = imm6_raw;
                    switch (sub) {
                        0 => return encI(@intCast(shamt), rd_p, 5, rd_p, 0x13), // C.SRLI
                        1 => return encI(@intCast(0x400 | shamt), rd_p, 5, rd_p, 0x13), // C.SRAI
                        2 => return encI(imm6, rd_p, 7, rd_p, 0x13), // C.ANDI
                        3 => {
                            const bit12 = (insn >> 12) & 1;
                            const sub2 = (insn >> 5) & 3;
                            if (bit12 == 0) {
                                return switch (sub2) {
                                    0 => encR(0x20, rs2_p, rd_p, 0, rd_p, 0x33), // C.SUB
                                    1 => encR(0x00, rs2_p, rd_p, 4, rd_p, 0x33), // C.XOR
                                    2 => encR(0x00, rs2_p, rd_p, 6, rd_p, 0x33), // C.OR
                                    else => encR(0x00, rs2_p, rd_p, 7, rd_p, 0x33), // C.AND
                                };
                            } else {
                                return switch (sub2) {
                                    0 => encR(0x20, rs2_p, rd_p, 0, rd_p, 0x3B), // C.SUBW
                                    1 => encR(0x00, rs2_p, rd_p, 0, rd_p, 0x3B), // C.ADDW
                                    else => null,
                                };
                            }
                        },
                        else => return null,
                    }
                },
                5 => {
                    // C.J: jal x0, offset
                    const raw = (((insn >> 12) & 1) << 11) |
                        (((insn >> 11) & 1) << 4) |
                        (((insn >> 9) & 3) << 8) |
                        (((insn >> 8) & 1) << 10) |
                        (((insn >> 7) & 1) << 6) |
                        (((insn >> 6) & 1) << 7) |
                        (((insn >> 3) & 7) << 1) |
                        (((insn >> 2) & 1) << 5);
                    return encJ(signExt(raw, 12), 0);
                },
                6, 7 => {
                    // C.BEQZ / C.BNEZ
                    const raw = (((insn >> 12) & 1) << 8) |
                        (((insn >> 10) & 3) << 3) |
                        (((insn >> 5) & 3) << 6) |
                        (((insn >> 3) & 3) << 1) |
                        (((insn >> 2) & 1) << 5);
                    const f3: u32 = if (funct3 == 6) 0 else 1;
                    return encB(signExt(raw, 9), 0, rd_p, f3);
                },
                else => return null,
            }
        },
        2 => {
            // Quadrant 2
            const rd = (insn >> 7) & 0x1F;
            const rs2 = (insn >> 2) & 0x1F;
            const shamt = (((insn >> 12) & 1) << 5) | rs2;
            switch (funct3) {
                0 => return encI(@intCast(shamt), rd, 1, rd, 0x13), // C.SLLI
                2 => {
                    // C.LWSP
                    if (rd == 0) return null;
                    const off = (((insn >> 12) & 1) << 5) |
                        (((insn >> 4) & 7) << 2) |
                        (((insn >> 2) & 3) << 6);
                    return encI(@intCast(off), 2, 2, rd, 0x03);
                },
                3 => {
                    // C.LDSP
                    if (rd == 0) return null;
                    const off = (((insn >> 12) & 1) << 5) |
                        (((insn >> 5) & 3) << 3) |
                        (((insn >> 2) & 7) << 6);
                    return encI(@intCast(off), 2, 3, rd, 0x03);
                },
                4 => {
                    const bit12 = (insn >> 12) & 1;
                    if (bit12 == 0) {
                        if (rs2 == 0) {
                            // C.JR
                            if (rd == 0) return null;
                            return encI(0, rd, 0, 0, 0x67);
                        } else {
                            // C.MV: add rd, x0, rs2
                            return encR(0, rs2, 0, 0, rd, 0x33);
                        }
                    } else {
                        if (rd == 0 and rs2 == 0) {
                            // C.EBREAK
                            return 0x0010_0073;
                        } else if (rs2 == 0) {
                            // C.JALR
                            return encI(0, rd, 0, 1, 0x67);
                        } else {
                            // C.ADD
                            return encR(0, rs2, rd, 0, rd, 0x33);
                        }
                    }
                },
                6 => {
                    // C.SWSP
                    const off = (((insn >> 9) & 0xF) << 2) | (((insn >> 7) & 3) << 6);
                    return encS(@intCast(off), rs2, 2, 2, 0x23);
                },
                7 => {
                    // C.SDSP
                    const off = (((insn >> 10) & 7) << 3) | (((insn >> 7) & 7) << 6);
                    return encS(@intCast(off), rs2, 2, 3, 0x23);
                },
                else => return null,
            }
        },
        else => return null,
    }
}
