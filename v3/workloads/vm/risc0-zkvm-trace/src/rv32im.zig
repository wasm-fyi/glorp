const std = @import("std");

// RV32IM Instruction Encoder & Decoder
pub const Reg = u5;

pub const OP_LUI: u7 = 0b0110111;
pub const OP_AUIPC: u7 = 0b0010111;
pub const OP_JAL: u7 = 0b1101111;
pub const OP_JALR: u7 = 0b1100111;
pub const OP_BRANCH: u7 = 0b1100011;
pub const OP_LOAD: u7 = 0b0000011;
pub const OP_STORE: u7 = 0b0100011;
pub const OP_IMM: u7 = 0b0010011;
pub const OP_REG: u7 = 0b0110011;
pub const OP_SYSTEM: u7 = 0b1110011;

pub fn encR(funct7: u7, rs2: Reg, rs1: Reg, funct3: u3, rd: Reg, opcode: u7) u32 {
    return (@as(u32, funct7) << 25) |
        (@as(u32, rs2) << 20) |
        (@as(u32, rs1) << 15) |
        (@as(u32, funct3) << 12) |
        (@as(u32, rd) << 7) |
        @as(u32, opcode);
}

pub fn encI(imm12: i32, rs1: Reg, funct3: u3, rd: Reg, opcode: u7) u32 {
    const uimm: u32 = @bitCast(imm12);
    return ((uimm & 0xFFF) << 20) |
        (@as(u32, rs1) << 15) |
        (@as(u32, funct3) << 12) |
        (@as(u32, rd) << 7) |
        @as(u32, opcode);
}

pub fn encS(imm12: i32, rs2: Reg, rs1: Reg, funct3: u3, opcode: u7) u32 {
    const uimm: u32 = @bitCast(imm12);
    return (((uimm >> 5) & 0x7F) << 25) |
        (@as(u32, rs2) << 20) |
        (@as(u32, rs1) << 15) |
        (@as(u32, funct3) << 12) |
        ((uimm & 0x1F) << 7) |
        @as(u32, opcode);
}

pub fn encB(imm13: i32, rs2: Reg, rs1: Reg, funct3: u3) u32 {
    const uimm: u32 = @bitCast(imm13);
    const b12 = (uimm >> 12) & 1;
    const b11 = (uimm >> 11) & 1;
    const b10_5 = (uimm >> 5) & 0x3F;
    const b4_1 = (uimm >> 1) & 0xF;
    return (b12 << 31) |
        (b10_5 << 25) |
        (@as(u32, rs2) << 20) |
        (@as(u32, rs1) << 15) |
        (@as(u32, funct3) << 12) |
        (b4_1 << 8) |
        (b11 << 7) |
        @as(u32, OP_BRANCH);
}

pub fn encU(imm20: i32, rd: Reg, opcode: u7) u32 {
    const uimm: u32 = @bitCast(imm20);
    return (uimm & 0xFFFFF000) | (@as(u32, rd) << 7) | @as(u32, opcode);
}

pub fn encJ(imm21: i32, rd: Reg) u32 {
    const uimm: u32 = @bitCast(imm21);
    const b20 = (uimm >> 20) & 1;
    const b10_1 = (uimm >> 1) & 0x3FF;
    const b11 = (uimm >> 11) & 1;
    const b19_12 = (uimm >> 12) & 0xFF;
    return (b20 << 31) |
        (b10_1 << 21) |
        (b11 << 20) |
        (b19_12 << 12) |
        (@as(u32, rd) << 7) |
        @as(u32, OP_JAL);
}

pub fn immI(insn: u32) i32 {
    const s: i32 = @bitCast(insn);
    return s >> 20;
}

pub fn immS(insn: u32) i32 {
    const top: i32 = @as(i32, @bitCast(insn)) >> 20;
    const lo: i32 = @intCast((insn >> 7) & 0x1F);
    return (top & ~@as(i32, 0x1F)) | lo;
}

pub fn immB(insn: u32) i32 {
    const s: i32 = @bitCast(insn);
    const b12 = (s >> 19) & ~@as(i32, 0xFFF);
    const b11 = @as(i32, @intCast((insn >> 7) & 1)) << 11;
    const b10_5 = @as(i32, @intCast((insn >> 25) & 0x3F)) << 5;
    const b4_1 = @as(i32, @intCast((insn >> 8) & 0xF)) << 1;
    return b12 | b11 | b10_5 | b4_1;
}

pub fn immJ(insn: u32) i32 {
    const s: i32 = @bitCast(insn);
    const b20 = (s >> 11) & ~@as(i32, 0xFFFFF);
    const b19_12 = @as(i32, @intCast(insn & 0xFF000));
    const b11 = @as(i32, @intCast((insn >> 20) & 1)) << 11;
    const b10_1 = @as(i32, @intCast((insn >> 21) & 0x3FF)) << 1;
    return b20 | b19_12 | b11 | b10_1;
}

pub inline fn add(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 0, rd, OP_REG); }
pub inline fn sub(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x20, rs2, rs1, 0, rd, OP_REG); }
pub inline fn xorR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 4, rd, OP_REG); }
pub inline fn orR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 6, rd, OP_REG); }
pub inline fn andR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 7, rd, OP_REG); }
pub inline fn sllR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 1, rd, OP_REG); }
pub inline fn srlR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 5, rd, OP_REG); }
pub inline fn sltR(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x00, rs2, rs1, 2, rd, OP_REG); }
pub inline fn mul(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x01, rs2, rs1, 0, rd, OP_REG); }
pub inline fn mulh(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x01, rs2, rs1, 1, rd, OP_REG); }
pub inline fn mulhu(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x01, rs2, rs1, 3, rd, OP_REG); }
pub inline fn divu(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x01, rs2, rs1, 5, rd, OP_REG); }
pub inline fn remu(rd: Reg, rs1: Reg, rs2: Reg) u32 { return encR(0x01, rs2, rs1, 7, rd, OP_REG); }
pub inline fn addi(rd: Reg, rs1: Reg, imm: i32) u32 { return encI(imm, rs1, 0, rd, OP_IMM); }
pub inline fn xori(rd: Reg, rs1: Reg, imm: i32) u32 { return encI(imm, rs1, 4, rd, OP_IMM); }
pub inline fn andi(rd: Reg, rs1: Reg, imm: i32) u32 { return encI(imm, rs1, 7, rd, OP_IMM); }
pub inline fn slli(rd: Reg, rs1: Reg, sh: u5) u32 { return encI(@as(i32, sh), rs1, 1, rd, OP_IMM); }
pub inline fn srli(rd: Reg, rs1: Reg, sh: u5) u32 { return encI(@as(i32, sh), rs1, 5, rd, OP_IMM); }
pub inline fn lw(rd: Reg, rs1: Reg, off: i32) u32 { return encI(off, rs1, 2, rd, OP_LOAD); }
pub inline fn sw(rs2: Reg, rs1: Reg, off: i32) u32 { return encS(off, rs2, rs1, 2, OP_STORE); }
pub inline fn beq(rs1: Reg, rs2: Reg, off: i32) u32 { return encB(off, rs2, rs1, 0); }
pub inline fn bne(rs1: Reg, rs2: Reg, off: i32) u32 { return encB(off, rs2, rs1, 1); }
pub inline fn blt(rs1: Reg, rs2: Reg, off: i32) u32 { return encB(off, rs2, rs1, 4); }
pub inline fn bge(rs1: Reg, rs2: Reg, off: i32) u32 { return encB(off, rs2, rs1, 5); }
pub inline fn lui(rd: Reg, imm20: i32) u32 { return encU(imm20, rd, OP_LUI); }
pub inline fn jal(rd: Reg, off: i32) u32 { return encJ(off, rd); }
pub inline fn jalr(rd: Reg, rs1: Reg, off: i32) u32 { return encI(off, rs1, 0, rd, OP_JALR); }
pub inline fn ecall() u32 { return encI(0, 0, 0, 0, OP_SYSTEM); }
