const RAM_WORDS: usize = 4096; // 16 KiB scratch RAM

var ram: [RAM_WORDS]u32 = undefined;
var ram_snap: [RAM_WORDS]u32 = undefined;
var xreg: [32]u32 = undefined;

fn encodeR(funct7: u32, rs2: u32, rs1: u32, funct3: u32, rd: u32, opcode: u32) u32 {
    return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode;
}

fn encodeI(imm: i32, rs1: u32, funct3: u32, rd: u32, opcode: u32) u32 {
    const uimm: u32 = @bitCast(imm);
    return ((uimm & 0xfff) << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode;
}

fn encodeS(imm: i32, rs2: u32, rs1: u32, funct3: u32, opcode: u32) u32 {
    const uimm: u32 = @bitCast(imm);
    return (((uimm >> 5) & 0x7f) << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | ((uimm & 0x1f) << 7) | opcode;
}

fn encodeB(imm: i32, rs2: u32, rs1: u32, funct3: u32, opcode: u32) u32 {
    const uimm: u32 = @bitCast(imm);
    const b12 = (uimm >> 12) & 1;
    const b11 = (uimm >> 11) & 1;
    const b10_5 = (uimm >> 5) & 0x3f;
    const b4_1 = (uimm >> 1) & 0xf;
    return (b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (b4_1 << 8) | (b11 << 7) | opcode;
}

export fn benchmark() u32 {
    for (0..RAM_WORDS) |i| ram[i] = @as(u32, @intCast(i)) *% 2654435761;
    for (0..32) |i| xreg[i] = 0;

    // Compact RV32I loop at byte address 0 (word 0..10):
    // x1 = ptr (byte offset 256), x2 = end (byte offset 256 + 512*4 = 2304), x3 = acc, x4 = val, x5 = tmp
    ram[0] = encodeI(256, 0, 0, 1, 0x13); // ADDI x1, x0, 256
    ram[1] = encodeI(2044, 1, 0, 2, 0x13); // ADDI x2, x1, 2044
    ram[2] = encodeI(7, 0, 0, 3, 0x13); // ADDI x3, x0, 7
    // Loop at byte 12 (word 3):
    ram[3] = encodeI(0, 1, 2, 4, 0x03); // LW x4, 0(x1)
    ram[4] = encodeR(0x00, 4, 3, 0, 3, 0x33); // ADD x3, x3, x4
    ram[5] = encodeR(0x00, 3, 4, 4, 5, 0x33); // XOR x5, x4, x3
    ram[6] = encodeI(3, 5, 5, 5, 0x13); // SRLI x5, x5, 3
    ram[7] = encodeR(0x00, 5, 3, 0, 3, 0x33); // ADD x3, x3, x5
    ram[8] = encodeS(0, 3, 1, 2, 0x23); // SW x3, 0(x1)
    ram[9] = encodeI(4, 1, 0, 1, 0x13); // ADDI x1, x1, 4
    ram[10] = encodeB(-28, 2, 1, 1, 0x63); // BNE x1, x2, -28 (back to byte 12)
    ram[11] = 0x00000073; // ECALL (halt)

    var pc: u32 = 0;
    var steps: u32 = 0;

    while (steps < 8000) : (steps += 1) {
        const inst = ram[(pc >> 2) & (RAM_WORDS - 1)];
        const op = inst & 0x7f;
        if (op == 0x73) break;
        const rd: usize = @intCast((inst >> 7) & 31);
        const funct3 = (inst >> 12) & 7;
        const rs1: usize = @intCast((inst >> 15) & 31);
        const rs2: usize = @intCast((inst >> 20) & 31);
        var next_pc = pc +% 4;

        if (op == 0x13) {
            const imm: u32 = @bitCast(@as(i32, @bitCast(inst)) >> 20);
            if (funct3 == 0) xreg[rd] = xreg[rs1] +% imm else if (funct3 == 5) xreg[rd] = xreg[rs1] >> @as(u5, @intCast(imm & 31));
        } else if (op == 0x33) {
            if (funct3 == 0) xreg[rd] = xreg[rs1] +% xreg[rs2] else if (funct3 == 4) xreg[rd] = xreg[rs1] ^ xreg[rs2];
        } else if (op == 0x03) {
            const imm: u32 = @bitCast(@as(i32, @bitCast(inst)) >> 20);
            const addr = (xreg[rs1] +% imm) >> 2;
            xreg[rd] = ram[addr & (RAM_WORDS - 1)];
        } else if (op == 0x23) {
            const imm_s: i32 = (@as(i32, @bitCast(inst & 0xfe000000)) >> 20) | @as(i32, @intCast((inst >> 7) & 0x1f));
            const addr = (xreg[rs1] +% @as(u32, @bitCast(imm_s))) >> 2;
            ram[addr & (RAM_WORDS - 1)] = xreg[rs2];
        } else if (op == 0x63) {
            const b12 = (inst >> 31) & 1;
            const b11 = (inst >> 7) & 1;
            const b10_5 = (inst >> 25) & 0x3f;
            const b4_1 = (inst >> 8) & 0xf;
            var off: u32 = (b12 << 12) | (b11 << 11) | (b10_5 << 5) | (b4_1 << 1);
            if (b12 != 0) off |= 0xffffe000;
            if (funct3 == 1 and xreg[rs1] != xreg[rs2]) next_pc = pc +% off;
        }
        xreg[0] = 0;
        pc = next_pc;
    }

    @memcpy(ram_snap[0..RAM_WORDS], ram[0..RAM_WORDS]);
    var h: u32 = xreg[3] ^ steps;
    for (64..576) |i| {
        h = (h *% 16777619) ^ ram_snap[i];
    }
    return h;
}
