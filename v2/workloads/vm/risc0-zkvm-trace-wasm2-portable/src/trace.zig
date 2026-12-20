const std = @import("std");
const rv = @import("rv32im.zig");
const mem_mod = @import("merkle_mem.zig");

// BabyBear prime field used by RISC Zero STARKs: p = 2^31 - 2^27 + 1 = 2013265921
pub const BABYBEAR_P: u64 = 2013265921;

pub inline fn bbAdd(a: u32, b: u32) u32 {
    const s = @as(u64, a) + @as(u64, b);
    return @intCast(if (s >= BABYBEAR_P) s - BABYBEAR_P else s);
}

pub inline fn bbSub(a: u32, b: u32) u32 {
    return if (a >= b) a - b else @intCast(@as(u64, a) + BABYBEAR_P - @as(u64, b));
}

pub inline fn bbMul(a: u32, b: u32) u32 {
    return @intCast((@as(u64, a) * @as(u64, b)) % BABYBEAR_P);
}

// 64-byte aligned algebraic execution trace row in memory64
pub const TraceRow = extern struct {
    cycle: u64,
    pc: u32,
    next_pc: u32,
    insn: u32,
    rd_idx: u8,
    rs1_idx: u8,
    rs2_idx: u8,
    mem_op: u8, // 0=none, 1=load, 2=store, 3=ecall
    rs1_val: u32,
    rs2_val: u32,
    rd_val: u32,
    mem_addr: u32,
    mem_val: u32,
    bb_digest: u32,
    _pad: [16]u8 = @splat(0),
};

pub const MAX_TRACE_ROWS: usize = 8192;

pub const ZkvmCore = struct {
    regs: [32]u32 = @splat(0),
    pc: u32 = 0,
    cycle: u64 = 0,
    halted: bool = false,
    journal_acc: u64 = 0,
    trace_len: usize = 0,
    trace: [MAX_TRACE_ROWS]TraceRow align(64) = undefined,

    pub fn reset(self: *ZkvmCore, entry_pc: u32) void {
        @memset(&self.regs, 0);
        self.regs[2] = 0x1E000; // sp
        self.pc = entry_pc;
        self.cycle = 0;
        self.halted = false;
        self.journal_acc = 0;
        self.trace_len = 0;
    }

    pub fn run(self: *ZkvmCore, ram: *mem_mod.PagedMemory, max_cycles: u64) void {
        while (!self.halted and self.cycle < max_cycles and self.trace_len < MAX_TRACE_ROWS) {
            const pc = self.pc;
            const insn = ram.readU32(pc);
            const opcode: u7 = @truncate(insn & 0x7F);
            const rd: u5 = @truncate((insn >> 7) & 0x1F);
            const funct3: u3 = @truncate((insn >> 12) & 0x7);
            const rs1: u5 = @truncate((insn >> 15) & 0x1F);
            const rs2: u5 = @truncate((insn >> 20) & 0x1F);
            const funct7: u7 = @truncate((insn >> 25) & 0x7F);

            const v1 = self.regs[rs1];
            const v2 = self.regs[rs2];
            const s1: i32 = @bitCast(v1);
            const s2: i32 = @bitCast(v2);

            var next_pc: u32 = pc +% 4;
            var rd_val: u32 = 0;
            var write_rd = false;
            var mem_op: u8 = 0;
            var mem_addr: u32 = 0;
            var mem_val: u32 = 0;

            switch (opcode) {
                rv.OP_LUI => {
                    rd_val = insn & 0xFFFFF000;
                    write_rd = true;
                },
                rv.OP_AUIPC => {
                    rd_val = pc +% (insn & 0xFFFFF000);
                    write_rd = true;
                },
                rv.OP_JAL => {
                    const off: u32 = @bitCast(rv.immJ(insn));
                    rd_val = next_pc;
                    next_pc = pc +% off;
                    write_rd = true;
                },
                rv.OP_JALR => {
                    const off: u32 = @bitCast(rv.immI(insn));
                    rd_val = next_pc;
                    next_pc = (v1 +% off) & ~@as(u32, 1);
                    write_rd = true;
                },
                rv.OP_BRANCH => {
                    const off: u32 = @bitCast(rv.immB(insn));
                    const take = switch (funct3) {
                        0 => v1 == v2,
                        1 => v1 != v2,
                        4 => s1 < s2,
                        5 => s1 >= s2,
                        6 => v1 < v2,
                        7 => v1 >= v2,
                        else => false,
                    };
                    if (take) next_pc = pc +% off;
                },
                rv.OP_LOAD => {
                    const off: u32 = @bitCast(rv.immI(insn));
                    mem_addr = v1 +% off;
                    mem_op = 1;
                    mem_val = switch (funct3) {
                        0 => @bitCast(@as(i32, @as(i8, @bitCast(ram.readU8(mem_addr))))),
                        4 => @as(u32, ram.readU8(mem_addr)),
                        else => ram.readU32(mem_addr),
                    };
                    rd_val = mem_val;
                    write_rd = true;
                },
                rv.OP_STORE => {
                    const off: u32 = @bitCast(rv.immS(insn));
                    mem_addr = v1 +% off;
                    mem_op = 2;
                    mem_val = v2;
                    if (funct3 == 0) {
                        ram.writeU8(mem_addr, @truncate(v2));
                    } else {
                        ram.writeU32(mem_addr, v2);
                    }
                },
                rv.OP_IMM => {
                    const imm: i32 = rv.immI(insn);
                    const uimm: u32 = @bitCast(imm);
                    const sh: u5 = @truncate(uimm & 0x1F);
                    rd_val = switch (funct3) {
                        0 => v1 +% uimm,
                        2 => @intFromBool(s1 < imm),
                        3 => @intFromBool(v1 < uimm),
                        4 => v1 ^ uimm,
                        6 => v1 | uimm,
                        7 => v1 & uimm,
                        1 => v1 << sh,
                        5 => if ((insn >> 30) & 1 != 0) @bitCast(s1 >> sh) else v1 >> sh,
                    };
                    write_rd = true;
                },
                rv.OP_REG => {
                    if (funct7 == 0x01) {
                        // RV32M
                        rd_val = switch (funct3) {
                            0 => v1 *% v2,
                            1 => @truncate(@as(u64, @bitCast(@as(i64, s1) *% @as(i64, s2))) >> 32),
                            3 => @truncate((@as(u64, v1) *% @as(u64, v2)) >> 32),
                            4 => if (s2 == 0) 0xFFFFFFFF else if (s1 == std.math.minInt(i32) and s2 == -1) @bitCast(s1) else @bitCast(@divTrunc(s1, s2)),
                            5 => if (v2 == 0) 0xFFFFFFFF else v1 / v2,
                            6 => if (s2 == 0) v1 else if (s1 == std.math.minInt(i32) and s2 == -1) 0 else @bitCast(@rem(s1, s2)),
                            7 => if (v2 == 0) v1 else v1 % v2,
                            2 => @truncate(@as(u64, @bitCast(@as(i64, s1) *% @as(i64, v2))) >> 32),
                        };
                    } else {
                        const sh: u5 = @truncate(v2 & 0x1F);
                        rd_val = switch (funct3) {
                            0 => if (funct7 == 0x20) v1 -% v2 else v1 +% v2,
                            1 => v1 << sh,
                            2 => @intFromBool(s1 < s2),
                            3 => @intFromBool(v1 < v2),
                            4 => v1 ^ v2,
                            5 => if (funct7 == 0x20) @bitCast(s1 >> sh) else v1 >> sh,
                            6 => v1 | v2,
                            7 => v1 & v2,
                        };
                    }
                    write_rd = true;
                },
                rv.OP_SYSTEM => {
                    mem_op = 3;
                    const sys_id = self.regs[17]; // a7
                    if (sys_id == 0) {
                        self.halted = true;
                    } else {
                        self.journal_acc = (self.journal_acc *% 16777619) ^ self.regs[10];
                    }
                },
                else => {
                    self.halted = true;
                },
            }

            if (write_rd and rd != 0) {
                self.regs[rd] = rd_val;
            }
            self.regs[0] = 0;

            const prev_bb: u32 = if (self.trace_len > 0) self.trace[self.trace_len - 1].bb_digest else 1;
            const col_mix: u32 = @intCast((@as(u64, pc) ^ @as(u64, insn) ^ @as(u64, rd_val) ^ @as(u64, mem_val)) % BABYBEAR_P);
            const bb = bbAdd(bbMul(prev_bb, 131071), col_mix);

            self.trace[self.trace_len] = .{
                .cycle = self.cycle,
                .pc = pc,
                .next_pc = next_pc,
                .insn = insn,
                .rd_idx = rd,
                .rs1_idx = rs1,
                .rs2_idx = rs2,
                .mem_op = mem_op,
                .rs1_val = v1,
                .rs2_val = v2,
                .rd_val = rd_val,
                .mem_addr = mem_addr,
                .mem_val = mem_val,
                .bb_digest = bb,
            };
            self.trace_len += 1;
            self.pc = next_pc;
            self.cycle += 1;
        }
    }

    // Verifies algebraic transition & boundary invariants over the recorded memory64 trace
    pub fn verifyTraceAndCommit(self: *const ZkvmCore) u64 {
        var constraint_acc: u32 = 1;
        var hasher = std.crypto.hash.Blake3.init(.{});

        for (0..self.trace_len) |i| {
            const row = &self.trace[i];
            // Check PC continuity across consecutive cycles
            if (i + 1 < self.trace_len) {
                const ok_pc: u32 = @intFromBool(row.next_pc == self.trace[i + 1].pc);
                constraint_acc = bbAdd(bbMul(constraint_acc, 31), ok_pc);
            }
            // Check BabyBear transition equation
            const prev_bb: u32 = if (i > 0) self.trace[i - 1].bb_digest else 1;
            const col_mix: u32 = @intCast((@as(u64, row.pc) ^ @as(u64, row.insn) ^ @as(u64, row.rd_val) ^ @as(u64, row.mem_val)) % BABYBEAR_P);
            const expected_bb = bbAdd(bbMul(prev_bb, 131071), col_mix);
            const ok_bb: u32 = @intFromBool(expected_bb == row.bb_digest);
            constraint_acc = bbAdd(bbMul(constraint_acc, 17), ok_bb);

            hasher.update(std.mem.asBytes(row));
        }

        var out: [32]u8 = undefined;
        hasher.final(&out);
        const h64 = std.mem.readInt(u64, out[0..8], .little);
        return h64 ^ (@as(u64, constraint_acc) << 32) ^ self.journal_acc;
    }
};
