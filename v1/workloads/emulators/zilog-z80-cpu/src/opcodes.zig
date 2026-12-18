const cpu_mod = @import("cpu.zig");
const alu = @import("alu.zig");
const Z80 = cpu_mod.Z80;
const FLAG_C = cpu_mod.FLAG_C;
const FLAG_N = cpu_mod.FLAG_N;
const FLAG_PV = cpu_mod.FLAG_PV;
const FLAG_X = cpu_mod.FLAG_X;
const FLAG_H = cpu_mod.FLAG_H;
const FLAG_Y = cpu_mod.FLAG_Y;
const FLAG_Z = cpu_mod.FLAG_Z;
const FLAG_S = cpu_mod.FLAG_S;
const SZXY_TABLE = cpu_mod.SZXY_TABLE;
const SZXYP_TABLE = cpu_mod.SZXYP_TABLE;

const IndexMode = enum { none, ix, iy };

inline fn getReg8(z: *Z80, idx: u3) u8 {
    return switch (idx) {
        0 => z.b,
        1 => z.c,
        2 => z.d,
        3 => z.e,
        4 => z.h,
        5 => z.l,
        6 => z.read8(z.hl()),
        7 => z.a,
    };
}

inline fn setReg8(z: *Z80, idx: u3, val: u8) void {
    switch (idx) {
        0 => z.b = val,
        1 => z.c = val,
        2 => z.d = val,
        3 => z.e = val,
        4 => z.h = val,
        5 => z.l = val,
        6 => z.write8(z.hl(), val),
        7 => z.a = val,
    }
}

inline fn getIdxReg16(z: *const Z80, mode: IndexMode) u16 {
    return switch (mode) {
        .none => z.hl(),
        .ix => z.ix,
        .iy => z.iy,
    };
}

inline fn setIdxReg16(z: *Z80, mode: IndexMode, val: u16) void {
    switch (mode) {
        .none => z.setHL(val),
        .ix => z.ix = val,
        .iy => z.iy = val,
    }
}

inline fn getIdxHi(z: *const Z80, mode: IndexMode) u8 {
    return switch (mode) {
        .none => z.h,
        .ix => @truncate(z.ix >> 8),
        .iy => @truncate(z.iy >> 8),
    };
}

inline fn setIdxHi(z: *Z80, mode: IndexMode, val: u8) void {
    switch (mode) {
        .none => z.h = val,
        .ix => z.ix = (z.ix & 0x00FF) | (@as(u16, val) << 8),
        .iy => z.iy = (z.iy & 0x00FF) | (@as(u16, val) << 8),
    }
}

inline fn getIdxLo(z: *const Z80, mode: IndexMode) u8 {
    return switch (mode) {
        .none => z.l,
        .ix => @truncate(z.ix),
        .iy => @truncate(z.iy),
    };
}

inline fn setIdxLo(z: *Z80, mode: IndexMode, val: u8) void {
    switch (mode) {
        .none => z.l = val,
        .ix => z.ix = (z.ix & 0xFF00) | val,
        .iy => z.iy = (z.iy & 0xFF00) | val,
    }
}

inline fn getReg8Indexed(z: *Z80, idx: u3, mode: IndexMode, ea: u16) u8 {
    return switch (idx) {
        0 => z.b,
        1 => z.c,
        2 => z.d,
        3 => z.e,
        4 => getIdxHi(z, mode),
        5 => getIdxLo(z, mode),
        6 => z.read8(ea),
        7 => z.a,
    };
}

inline fn setReg8Indexed(z: *Z80, idx: u3, mode: IndexMode, ea: u16, val: u8) void {
    switch (idx) {
        0 => z.b = val,
        1 => z.c = val,
        2 => z.d = val,
        3 => z.e = val,
        4 => setIdxHi(z, mode, val),
        5 => setIdxLo(z, mode, val),
        6 => z.write8(ea, val),
        7 => z.a = val,
    }
}

inline fn getRP(z: *const Z80, rp: u2, mode: IndexMode) u16 {
    return switch (rp) {
        0 => z.bc(),
        1 => z.de(),
        2 => getIdxReg16(z, mode),
        3 => z.sp,
    };
}

inline fn setRP(z: *Z80, rp: u2, mode: IndexMode, val: u16) void {
    switch (rp) {
        0 => z.setBC(val),
        1 => z.setDE(val),
        2 => setIdxReg16(z, mode, val),
        3 => z.sp = val,
    }
}

inline fn getRP2(z: *const Z80, rp: u2, mode: IndexMode) u16 {
    return switch (rp) {
        0 => z.bc(),
        1 => z.de(),
        2 => getIdxReg16(z, mode),
        3 => z.af(),
    };
}

inline fn setRP2(z: *Z80, rp: u2, mode: IndexMode, val: u16) void {
    switch (rp) {
        0 => z.setBC(val),
        1 => z.setDE(val),
        2 => setIdxReg16(z, mode, val),
        3 => z.setAF(val),
    }
}

inline fn execAluOp(z: *Z80, op: u3, val: u8) void {
    switch (op) {
        0 => alu.add8(z, val, 0),
        1 => alu.add8(z, val, z.f & FLAG_C),
        2 => alu.sub8(z, val, 0),
        3 => alu.sub8(z, val, z.f & FLAG_C),
        4 => alu.and8(z, val),
        5 => alu.xor8(z, val),
        6 => alu.or8(z, val),
        7 => alu.cp8(z, val),
    }
}

inline fn execRotOp(z: *Z80, op: u3, val: u8) u8 {
    return switch (op) {
        0 => alu.rlc(z, val),
        1 => alu.rrc(z, val),
        2 => alu.rl(z, val),
        3 => alu.rr(z, val),
        4 => alu.sla(z, val),
        5 => alu.sra(z, val),
        6 => alu.sll(z, val),
        7 => alu.srl(z, val),
    };
}

/// Execute CB-prefixed opcode (unindexed)
fn execCB(z: *Z80) u32 {
    z.incR();
    const op = z.fetch8();
    const x: u2 = @truncate(op >> 6);
    const y: u3 = @truncate(op >> 3);
    const r: u3 = @truncate(op);

    const val = getReg8(z, r);
    const is_mem = (r == 6);

    switch (x) {
        0 => {
            const res = execRotOp(z, y, val);
            setReg8(z, r, res);
            return if (is_mem) 15 else 8;
        },
        1 => {
            const xy_src: u8 = if (is_mem) @truncate(z.wz >> 8) else val;
            alu.bitTest(z, y, val, xy_src);
            return if (is_mem) 12 else 8;
        },
        2 => {
            const res = val & ~(@as(u8, 1) << y);
            setReg8(z, r, res);
            return if (is_mem) 15 else 8;
        },
        3 => {
            const res = val | (@as(u8, 1) << y);
            setReg8(z, r, res);
            return if (is_mem) 15 else 8;
        },
    }
}

/// Execute DDCB / FDCB double-prefixed opcode (displacement precedes opcode!)
fn execIndexedCB(z: *Z80, mode: IndexMode) u32 {
    const disp = z.fetch8();
    const op = z.fetch8();
    const ea = z.indexAddr(getIdxReg16(z, mode), disp);

    const x: u2 = @truncate(op >> 6);
    const y: u3 = @truncate(op >> 3);
    const r: u3 = @truncate(op);

    const val = z.read8(ea);
    switch (x) {
        0 => {
            const res = execRotOp(z, y, val);
            z.write8(ea, res);
            // Undocumented Z80 behavior: when r != 6, also copy result to register r
            if (r != 6) setReg8(z, r, res);
            return 23;
        },
        1 => {
            alu.bitTest(z, y, val, @truncate(ea >> 8));
            return 20;
        },
        2 => {
            const res = val & ~(@as(u8, 1) << y);
            z.write8(ea, res);
            if (r != 6) setReg8(z, r, res);
            return 23;
        },
        3 => {
            const res = val | (@as(u8, 1) << y);
            z.write8(ea, res);
            if (r != 6) setReg8(z, r, res);
            return 23;
        },
    }
}

/// Block transfer helper: LDI, LDD, LDIR, LDDR
fn execBlockLD(z: *Z80, dec: bool, repeat: bool) u32 {
    const hl = z.hl();
    const de = z.de();
    const val = z.read8(hl);
    z.write8(de, val);

    if (dec) {
        z.setHL(hl -% 1);
        z.setDE(de -% 1);
    } else {
        z.setHL(hl +% 1);
        z.setDE(de +% 1);
    }
    const bc = z.bc() -% 1;
    z.setBC(bc);

    const n = val +% z.a;
    var f: u8 = z.f & (FLAG_S | FLAG_Z | FLAG_C);
    if ((n & 0x02) != 0) f |= FLAG_Y;
    if ((n & 0x08) != 0) f |= FLAG_X;
    if (bc != 0) f |= FLAG_PV;
    z.f = f;

    if (repeat and bc != 0) {
        z.pc -%= 2;
        z.wz = z.pc +% 1;
        return 21;
    }
    return 16;
}

/// Block search helper: CPI, CPD, CPIR, CPDR
fn execBlockCP(z: *Z80, dec: bool, repeat: bool) u32 {
    const hl = z.hl();
    const val = z.read8(hl);
    const res = z.a -% val;
    const half_borrow = (((@as(u16, z.a) ^ @as(u16, val) ^ @as(u16, res)) & 0x10) != 0);

    if (dec) {
        z.setHL(hl -% 1);
    } else {
        z.setHL(hl +% 1);
    }
    const bc = z.bc() -% 1;
    z.setBC(bc);

    const n = res -% @as(u8, if (half_borrow) 1 else 0);
    var f: u8 = (z.f & FLAG_C) | (res & FLAG_S) | FLAG_N;
    if (res == 0) f |= FLAG_Z;
    if (half_borrow) f |= FLAG_H;
    if (bc != 0) f |= FLAG_PV;
    if ((n & 0x02) != 0) f |= FLAG_Y;
    if ((n & 0x08) != 0) f |= FLAG_X;
    z.f = f;

    if (repeat and bc != 0 and res != 0) {
        z.pc -%= 2;
        z.wz = z.pc +% 1;
        return 21;
    }
    z.wz = if (dec) z.wz -% 1 else z.wz +% 1;
    return 16;
}

/// Block input helper: INI, IND, INIR, INDR
fn execBlockIN(z: *Z80, dec: bool, repeat: bool) u32 {
    const port = z.bc();
    const val = z.io.readPort(port);
    const hl = z.hl();
    z.write8(hl, val);
    z.wz = if (dec) port -% 1 else port +% 1;

    z.b -%= 1;
    if (dec) {
        z.setHL(hl -% 1);
    } else {
        z.setHL(hl +% 1);
    }

    const c_adj: u16 = if (dec) (@as(u16, z.c -% 1)) else (@as(u16, z.c +% 1));
    const k: u16 = @as(u16, val) + (c_adj & 0xFF);
    var f: u8 = SZXY_TABLE[z.b];
    if ((val & 0x80) != 0) f |= FLAG_N;
    if (k > 0xFF) f |= FLAG_H | FLAG_C;
    if ((@popCount((@as(u8, @truncate(k)) & 7) ^ z.b) & 1) == 0) f |= FLAG_PV;
    z.f = f;

    if (repeat and z.b != 0) {
        z.pc -%= 2;
        return 21;
    }
    return 16;
}

/// Block output helper: OUTI, OUTD, OTIR, OTDR
fn execBlockOUT(z: *Z80, dec: bool, repeat: bool) u32 {
    const hl = z.hl();
    const val = z.read8(hl);
    z.b -%= 1;
    const port = z.bc();
    z.io.writePort(port, val);
    z.wz = if (dec) port -% 1 else port +% 1;

    if (dec) {
        z.setHL(hl -% 1);
    } else {
        z.setHL(hl +% 1);
    }

    const k: u16 = @as(u16, val) + @as(u16, z.l);
    var f: u8 = SZXY_TABLE[z.b];
    if ((val & 0x80) != 0) f |= FLAG_N;
    if (k > 0xFF) f |= FLAG_H | FLAG_C;
    if ((@popCount((@as(u8, @truncate(k)) & 7) ^ z.b) & 1) == 0) f |= FLAG_PV;
    z.f = f;

    if (repeat and z.b != 0) {
        z.pc -%= 2;
        return 21;
    }
    return 16;
}

/// Execute ED-prefixed opcode
fn execED(z: *Z80) u32 {
    z.incR();
    const op = z.fetch8();

    switch (op) {
        // IN r, (C)
        0x40, 0x48, 0x50, 0x58, 0x60, 0x68, 0x70, 0x78 => {
            const y: u3 = @truncate(op >> 3);
            const port = z.bc();
            z.wz = port +% 1;
            const val = z.io.readPort(port);
            if (y != 6) setReg8(z, y, val);
            z.f = (z.f & FLAG_C) | SZXYP_TABLE[val];
            return 12;
        },
        // OUT (C), r
        0x41, 0x49, 0x51, 0x59, 0x61, 0x69, 0x71, 0x79 => {
            const y: u3 = @truncate(op >> 3);
            const port = z.bc();
            z.wz = port +% 1;
            const val: u8 = if (y == 6) 0 else getReg8(z, y);
            z.io.writePort(port, val);
            return 12;
        },
        // SBC HL, rr
        0x42, 0x52, 0x62, 0x72 => {
            const rp: u2 = @truncate(op >> 4);
            const rhs = getRP(z, rp, .none);
            z.setHL(alu.sbc16(z, z.hl(), rhs));
            return 15;
        },
        // ADC HL, rr
        0x4A, 0x5A, 0x6A, 0x7A => {
            const rp: u2 = @truncate(op >> 4);
            const rhs = getRP(z, rp, .none);
            z.setHL(alu.adc16(z, z.hl(), rhs));
            return 15;
        },
        // LD (nn), rr
        0x43, 0x53, 0x63, 0x73 => {
            const rp: u2 = @truncate(op >> 4);
            const addr = z.fetch16();
            z.wz = addr +% 1;
            z.write16(addr, getRP(z, rp, .none));
            return 20;
        },
        // LD rr, (nn)
        0x4B, 0x5B, 0x6B, 0x7B => {
            const rp: u2 = @truncate(op >> 4);
            const addr = z.fetch16();
            z.wz = addr +% 1;
            setRP(z, rp, .none, z.read16(addr));
            return 20;
        },
        // NEG (and undocumented aliases)
        0x44, 0x4C, 0x54, 0x5C, 0x64, 0x6C, 0x74, 0x7C => {
            alu.neg(z);
            return 8;
        },
        // RETN (and undocumented aliases)
        0x45, 0x55, 0x5D, 0x65, 0x6D, 0x75, 0x7D => {
            z.iff1 = z.iff2;
            z.pc = z.pop16();
            z.wz = z.pc;
            return 14;
        },
        // RETI
        0x4D => {
            z.iff1 = z.iff2;
            z.pc = z.pop16();
            z.wz = z.pc;
            return 14;
        },
        // IM 0
        0x46, 0x4E, 0x66, 0x6E => {
            z.im = 0;
            return 8;
        },
        // IM 1
        0x56, 0x76 => {
            z.im = 1;
            return 8;
        },
        // IM 2
        0x5E, 0x7E => {
            z.im = 2;
            return 8;
        },
        // LD I, A
        0x47 => {
            z.i = z.a;
            return 9;
        },
        // LD R, A
        0x4F => {
            z.r = z.a;
            return 9;
        },
        // LD A, I
        0x57 => {
            z.a = z.i;
            var f: u8 = (z.f & FLAG_C) | SZXY_TABLE[z.a];
            if (z.iff2) f |= FLAG_PV;
            z.f = f;
            return 9;
        },
        // LD A, R
        0x5F => {
            z.a = z.r;
            var f: u8 = (z.f & FLAG_C) | SZXY_TABLE[z.a];
            if (z.iff2) f |= FLAG_PV;
            z.f = f;
            return 9;
        },
        // RRD / RLD
        0x67 => {
            alu.rrd(z);
            return 18;
        },
        0x6F => {
            alu.rld(z);
            return 18;
        },
        // Block instructions
        0xA0 => return execBlockLD(z, false, false), // LDI
        0xA8 => return execBlockLD(z, true, false), // LDD
        0xB0 => return execBlockLD(z, false, true), // LDIR
        0xB8 => return execBlockLD(z, true, true), // LDDR
        0xA1 => return execBlockCP(z, false, false), // CPI
        0xA9 => return execBlockCP(z, true, false), // CPD
        0xB1 => return execBlockCP(z, false, true), // CPIR
        0xB9 => return execBlockCP(z, true, true), // CPDR
        0xA2 => return execBlockIN(z, false, false), // INI
        0xAA => return execBlockIN(z, true, false), // IND
        0xB2 => return execBlockIN(z, false, true), // INIR
        0xBA => return execBlockIN(z, true, true), // INDR
        0xA3 => return execBlockOUT(z, false, false), // OUTI
        0xAB => return execBlockOUT(z, true, false), // OUTD
        0xB3 => return execBlockOUT(z, false, true), // OTIR
        0xBB => return execBlockOUT(z, true, true), // OTDR
        else => return 8, // Undocumented ED NOP
    }
}

/// Core unprefixed / DD / FD opcode dispatcher
fn execMain(z: *Z80, opcode: u8, mode: IndexMode) u32 {
    // Handle nested prefixes cleanly (chain of DD/FD prefixes uses last one; ED cancels DD/FD)
    if (opcode == 0xDD) {
        z.incR();
        return 4 + execMain(z, z.fetch8(), .ix);
    }
    if (opcode == 0xFD) {
        z.incR();
        return 4 + execMain(z, z.fetch8(), .iy);
    }
    if (opcode == 0xED) {
        return execED(z);
    }
    if (opcode == 0xCB) {
        if (mode == .none) {
            return execCB(z);
        } else {
            return execIndexedCB(z, mode);
        }
    }

    const x: u2 = @truncate(opcode >> 6);
    const y: u3 = @truncate(opcode >> 3);
    const r: u3 = @truncate(opcode);

    // Quadrant 1: 0x40..0x7F -> LD r, r' and HALT
    if (x == 1) {
        if (opcode == 0x76) {
            z.halted = true;
            return 4;
        }
        if (mode != .none and (y == 6 or r == 6)) {
            const disp = z.fetch8();
            const ea = z.indexAddr(getIdxReg16(z, mode), disp);
            // When (IX+d)/(IY+d) is used, the OTHER operand uses standard H/L (not IXH/IXL)!
            if (y == 6) {
                z.write8(ea, getReg8(z, r));
            } else {
                setReg8(z, y, z.read8(ea));
            }
            return 19;
        }
        const val = getReg8Indexed(z, r, mode, z.hl());
        setReg8Indexed(z, y, mode, z.hl(), val);
        return if (y == 6 or r == 6) 7 else 4;
    }

    // Quadrant 2: 0x80..0xBF -> ALU A, r
    if (x == 2) {
        if (r == 6) {
            const ea = if (mode == .none) z.hl() else z.indexAddr(getIdxReg16(z, mode), z.fetch8());
            execAluOp(z, y, z.read8(ea));
            return if (mode == .none) 7 else 19;
        }
        execAluOp(z, y, getReg8Indexed(z, r, mode, z.hl()));
        return 4;
    }

    // Quadrant 0: 0x00..0x3F
    if (x == 0) {
        switch (r) {
            0 => switch (y) {
                0 => return 4, // NOP
                1 => {
                    // EX AF, AF'
                    const ta = z.a;
                    const tf = z.f;
                    z.a = z.a_;
                    z.f = z.f_;
                    z.a_ = ta;
                    z.f_ = tf;
                    return 4;
                },
                2 => {
                    // DJNZ d
                    const disp: i8 = @bitCast(z.fetch8());
                    z.b -%= 1;
                    if (z.b != 0) {
                        z.pc +%= @bitCast(@as(i16, disp));
                        z.wz = z.pc;
                        return 13;
                    }
                    return 8;
                },
                3 => {
                    // JR d
                    const disp: i8 = @bitCast(z.fetch8());
                    z.pc +%= @bitCast(@as(i16, disp));
                    z.wz = z.pc;
                    return 12;
                },
                4, 5, 6, 7 => {
                    // JR cc, d
                    const disp: i8 = @bitCast(z.fetch8());
                    const cc: u3 = y - 4;
                    if (z.cond(cc)) {
                        z.pc +%= @bitCast(@as(i16, disp));
                        z.wz = z.pc;
                        return 12;
                    }
                    return 7;
                },
            },
            1 => {
                const rp: u2 = @truncate(y >> 1);
                if ((y & 1) == 0) {
                    // LD rp, nn
                    setRP(z, rp, mode, z.fetch16());
                    return 10;
                } else {
                    // ADD HL/IX/IY, rp
                    const lhs = getIdxReg16(z, mode);
                    const rhs = getRP(z, rp, mode);
                    setIdxReg16(z, mode, alu.add16(z, lhs, rhs));
                    return 11;
                }
            },
            2 => switch (y) {
                0 => {
                    // LD (BC), A
                    const addr = z.bc();
                    z.write8(addr, z.a);
                    z.wz = (@as(u16, z.a) << 8) | ((addr +% 1) & 0xFF);
                    return 7;
                },
                1 => {
                    // LD A, (BC)
                    const addr = z.bc();
                    z.a = z.read8(addr);
                    z.wz = addr +% 1;
                    return 7;
                },
                2 => {
                    // LD (DE), A
                    const addr = z.de();
                    z.write8(addr, z.a);
                    z.wz = (@as(u16, z.a) << 8) | ((addr +% 1) & 0xFF);
                    return 7;
                },
                3 => {
                    // LD A, (DE)
                    const addr = z.de();
                    z.a = z.read8(addr);
                    z.wz = addr +% 1;
                    return 7;
                },
                4 => {
                    // LD (nn), HL/IX/IY
                    const addr = z.fetch16();
                    z.wz = addr +% 1;
                    z.write16(addr, getIdxReg16(z, mode));
                    return 16;
                },
                5 => {
                    // LD HL/IX/IY, (nn)
                    const addr = z.fetch16();
                    z.wz = addr +% 1;
                    setIdxReg16(z, mode, z.read16(addr));
                    return 16;
                },
                6 => {
                    // LD (nn), A
                    const addr = z.fetch16();
                    z.write8(addr, z.a);
                    z.wz = (@as(u16, z.a) << 8) | ((addr +% 1) & 0xFF);
                    return 13;
                },
                7 => {
                    // LD A, (nn)
                    const addr = z.fetch16();
                    z.a = z.read8(addr);
                    z.wz = addr +% 1;
                    return 13;
                },
            },
            3 => {
                const rp: u2 = @truncate(y >> 1);
                if ((y & 1) == 0) {
                    setRP(z, rp, mode, getRP(z, rp, mode) +% 1); // INC rp
                } else {
                    setRP(z, rp, mode, getRP(z, rp, mode) -% 1); // DEC rp
                }
                return 6;
            },
            4 => {
                // INC r / INC (HL)/(IX+d)/(IY+d)
                if (y == 6) {
                    const ea = if (mode == .none) z.hl() else z.indexAddr(getIdxReg16(z, mode), z.fetch8());
                    z.write8(ea, alu.inc8(z, z.read8(ea)));
                    return if (mode == .none) 11 else 23;
                }
                const v = getReg8Indexed(z, y, mode, z.hl());
                setReg8Indexed(z, y, mode, z.hl(), alu.inc8(z, v));
                return 4;
            },
            5 => {
                // DEC r / DEC (HL)/(IX+d)/(IY+d)
                if (y == 6) {
                    const ea = if (mode == .none) z.hl() else z.indexAddr(getIdxReg16(z, mode), z.fetch8());
                    z.write8(ea, alu.dec8(z, z.read8(ea)));
                    return if (mode == .none) 11 else 23;
                }
                const v = getReg8Indexed(z, y, mode, z.hl());
                setReg8Indexed(z, y, mode, z.hl(), alu.dec8(z, v));
                return 4;
            },
            6 => {
                // LD r, n / LD (HL)/(IX+d)/(IY+d), n
                if (y == 6) {
                    const ea = if (mode == .none) z.hl() else z.indexAddr(getIdxReg16(z, mode), z.fetch8());
                    const imm = z.fetch8();
                    z.write8(ea, imm);
                    return if (mode == .none) 10 else 19;
                }
                const imm = z.fetch8();
                setReg8Indexed(z, y, mode, z.hl(), imm);
                return 7;
            },
            7 => {
                switch (y) {
                    0 => alu.rlca(z),
                    1 => alu.rrca(z),
                    2 => alu.rla(z),
                    3 => alu.rra(z),
                    4 => alu.daa(z),
                    5 => alu.cpl(z),
                    6 => alu.scf(z),
                    7 => alu.ccf(z),
                }
                return 4;
            },
        }
    }

    // Quadrant 3: 0xC0..0xFF
    switch (r) {
        0 => {
            // RET cc
            if (z.cond(y)) {
                z.pc = z.pop16();
                z.wz = z.pc;
                return 11;
            }
            return 5;
        },
        1 => {
            const rp: u2 = @truncate(y >> 1);
            if ((y & 1) == 0) {
                // POP rp2
                setRP2(z, rp, mode, z.pop16());
                return 10;
            }
            switch (rp) {
                0 => {
                    // RET
                    z.pc = z.pop16();
                    z.wz = z.pc;
                    return 10;
                },
                1 => {
                    // EXX (swap BC, DE, HL with BC', DE', HL')
                    const tb = z.b;
                    const tc = z.c;
                    const td = z.d;
                    const te = z.e;
                    const th = z.h;
                    const tl = z.l;
                    z.b = z.b_;
                    z.c = z.c_;
                    z.d = z.d_;
                    z.e = z.e_;
                    z.h = z.h_;
                    z.l = z.l_;
                    z.b_ = tb;
                    z.c_ = tc;
                    z.d_ = td;
                    z.e_ = te;
                    z.h_ = th;
                    z.l_ = tl;
                    return 4;
                },
                2 => {
                    // JP (HL/IX/IY)
                    z.pc = getIdxReg16(z, mode);
                    return 4;
                },
                3 => {
                    // LD SP, HL/IX/IY
                    z.sp = getIdxReg16(z, mode);
                    return 6;
                },
            }
        },
        2 => {
            // JP cc, nn
            const addr = z.fetch16();
            z.wz = addr;
            if (z.cond(y)) {
                z.pc = addr;
            }
            return 10;
        },
        3 => switch (y) {
            0 => {
                // JP nn
                const addr = z.fetch16();
                z.pc = addr;
                z.wz = addr;
                return 10;
            },
            1 => unreachable, // 0xCB handled above
            2 => {
                // OUT (n), A
                const n = z.fetch8();
                const port = (@as(u16, z.a) << 8) | n;
                z.io.writePort(port, z.a);
                z.wz = (@as(u16, z.a) << 8) | ((n +% 1) & 0xFF);
                return 11;
            },
            3 => {
                // IN A, (n)
                const n = z.fetch8();
                const port = (@as(u16, z.a) << 8) | n;
                z.wz = port +% 1;
                z.a = z.io.readPort(port);
                return 11;
            },
            4 => {
                // EX (SP), HL/IX/IY
                const sp_val = z.read16(z.sp);
                const cur = getIdxReg16(z, mode);
                z.write16(z.sp, cur);
                setIdxReg16(z, mode, sp_val);
                z.wz = sp_val;
                return 19;
            },
            5 => {
                // EX DE, HL (never affected by DD/FD prefix!)
                const td = z.d;
                const te = z.e;
                z.d = z.h;
                z.e = z.l;
                z.h = td;
                z.l = te;
                return 4;
            },
            6 => {
                // DI
                z.iff1 = false;
                z.iff2 = false;
                return 4;
            },
            7 => {
                // EI (takes effect AFTER the following instruction!)
                z.iff1 = true;
                z.iff2 = true;
                z.ei_delay = true;
                return 4;
            },
        },
        4 => {
            // CALL cc, nn
            const addr = z.fetch16();
            z.wz = addr;
            if (z.cond(y)) {
                z.push16(z.pc);
                z.pc = addr;
                return 17;
            }
            return 10;
        },
        5 => {
            const rp: u2 = @truncate(y >> 1);
            if ((y & 1) == 0) {
                // PUSH rp2
                z.push16(getRP2(z, rp, mode));
                return 11;
            }
            // y == 1 is CALL nn; y == 3/5/7 are DD/ED/FD handled above
            const addr = z.fetch16();
            z.wz = addr;
            z.push16(z.pc);
            z.pc = addr;
            return 17;
        },
        6 => {
            // ALU A, n
            execAluOp(z, y, z.fetch8());
            return 7;
        },
        7 => {
            // RST y*8
            const target: u16 = @as(u16, y) * 8;
            z.push16(z.pc);
            z.pc = target;
            z.wz = target;
            return 11;
        },
    }
}

/// Service pending NMI or maskable INT (IM 0, IM 1, IM 2)
fn serviceInterrupts(z: *Z80) u32 {
    if (z.io.nmi_pending) {
        z.io.nmi_pending = false;
        z.io.nmi_count += 1;
        z.halted = false;
        z.incR();
        z.iff2 = z.iff1;
        z.iff1 = false;
        z.push16(z.pc);
        z.pc = 0x0066;
        z.wz = 0x0066;
        z.cycles += 11;
        z.io.tick(11);
        return 11;
    }

    if (z.io.irq_pending and z.iff1 and !z.ei_delay) {
        z.io.irq_pending = false;
        z.io.irq_count += 1;
        z.halted = false;
        z.iff1 = false;
        z.iff2 = false;
        z.incR();

        const dt: u32 = switch (z.im) {
            0 => blk: {
                // IM 0: execute single-byte opcode from data bus (typically RST p)
                const bus_op = z.io.irq_bus_byte;
                const op_cycles = execMain(z, bus_op, .none);
                break :blk op_cycles + 2;
            },
            1 => blk: {
                // IM 1: vector directly to 0x0038
                z.push16(z.pc);
                z.pc = 0x0038;
                z.wz = 0x0038;
                break :blk 13;
            },
            2 => blk: {
                // IM 2: indirect vector table at (I << 8) | bus_byte
                const table_addr: u16 = (@as(u16, z.i) << 8) | z.io.irq_bus_byte;
                const isr_addr = z.read16(table_addr);
                z.push16(z.pc);
                z.pc = isr_addr;
                z.wz = isr_addr;
                break :blk 19;
            },
            3 => 13,
        };
        z.cycles += dt;
        z.io.tick(dt);
        return dt;
    }

    return 0;
}

/// Execute one Z80 instruction (including interrupt handling and timer ticks)
pub fn step(z: *Z80) u32 {
    // Check interrupts before next fetch (respecting EI one-instruction delay)
    const int_cycles = serviceInterrupts(z);
    if (int_cycles != 0) return int_cycles;

    const was_ei_delay = z.ei_delay;
    z.ei_delay = false;

    const dt: u32 = if (z.halted) blk: {
        z.incR();
        break :blk 4;
    } else blk: {
        z.incR();
        const op = z.fetch8();
        break :blk execMain(z, op, .none);
    };

    // If EI was just executed, keep ei_delay set so interrupts trigger after the NEXT instruction
    _ = was_ei_delay;
    z.cycles += dt;
    z.instructions += 1;
    z.io.tick(dt);
    return dt;
}

/// Run until the CPU executes HALT with interrupts disabled (or hits max_steps)
pub fn runUntilDone(z: *Z80, max_steps: u64) u64 {
    var count: u64 = 0;
    while (count < max_steps) : (count += 1) {
        if (z.halted and !z.iff1 and !z.io.nmi_pending) break;
        _ = step(z);
    }
    return count;
}
