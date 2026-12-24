// 3-address register-machine bytecode interpreter computing iterative math and array reductions.

const OP_LOADI: u8 = 1; // r[a] = imm(b,c)
const OP_ADD: u8 = 2; // r[a] = r[b] + r[c]
const OP_MUL: u8 = 3; // r[a] = r[b] * r[c]
const OP_XOR: u8 = 4; // r[a] = r[b] ^ r[c]
const OP_LDM: u8 = 5; // r[a] = mem[r[b] & 127]
const OP_STM: u8 = 6; // mem[r[a] & 127] = r[b]
const OP_JLT: u8 = 7; // if (r[a] < r[b]) pc = c
const OP_HALT: u8 = 8;

const Instr = struct { op: u8, a: u8, b: u8, c: u8 };

const PROG = [_]Instr{
    .{ .op = OP_LOADI, .a = 0, .b = 0, .c = 0 }, // r0 = idx = 0
    .{ .op = OP_LOADI, .a = 1, .b = 128, .c = 0 }, // r1 = limit = 128
    .{ .op = OP_LOADI, .a = 2, .b = 1, .c = 0 }, // r2 = 1
    .{ .op = OP_LOADI, .a = 3, .b = 31, .c = 0 }, // r3 = 31 (multiplier)
    .{ .op = OP_LOADI, .a = 4, .b = 7, .c = 0 }, // r4 = accumulator
    // Loop at pc = 5:
    .{ .op = OP_LDM, .a = 5, .b = 0, .c = 0 }, // r5 = mem[r0]
    .{ .op = OP_MUL, .a = 6, .b = 5, .c = 3 }, // r6 = r5 * 31
    .{ .op = OP_ADD, .a = 6, .b = 6, .c = 0 }, // r6 += r0
    .{ .op = OP_STM, .a = 0, .b = 6, .c = 0 }, // mem[r0] = r6
    .{ .op = OP_XOR, .a = 4, .b = 4, .c = 6 }, // r4 ^= r6
    .{ .op = OP_MUL, .a = 4, .b = 4, .c = 3 }, // r4 *= 31
    .{ .op = OP_ADD, .a = 0, .b = 0, .c = 2 }, // r0 += 1
    .{ .op = OP_JLT, .a = 0, .b = 1, .c = 5 }, // if r0 < 128 goto 5
    .{ .op = OP_HALT, .a = 4, .b = 0, .c = 0 },
};

export fn benchmark() u32 {
    var init_mem: [128]u32 = undefined;
    var mem: [128]u32 = undefined;
    var code: [PROG.len]Instr = undefined;

    var seed: u32 = 0x3ADD_9E60;
    for (0..128) |i| {
        seed = seed *% 1664525 +% 1013904223;
        init_mem[i] = (seed >> 16) & 0xFFFF;
    }
    @memcpy(mem[0..128], init_mem[0..128]);
    @memcpy(code[0..PROG.len], PROG[0..PROG.len]);

    var hash: u32 = 0x9E37_79B9;
    var regs: [16]u32 = undefined;

    for (0..16) |_| {
        for (0..16) |r| regs[r] = 0;
        var pc: usize = 0;
        while (pc < code.len) {
            const ins = code[pc];
            pc += 1;
            switch (ins.op) {
                OP_LOADI => regs[ins.a] = @as(u32, ins.b) | (@as(u32, ins.c) << 8),
                OP_ADD => regs[ins.a] = regs[ins.b] +% regs[ins.c],
                OP_MUL => regs[ins.a] = regs[ins.b] *% regs[ins.c],
                OP_XOR => regs[ins.a] = regs[ins.b] ^ regs[ins.c],
                OP_LDM => regs[ins.a] = mem[regs[ins.b] & 127],
                OP_STM => mem[regs[ins.a] & 127] = regs[ins.b],
                OP_JLT => {
                    if (regs[ins.a] < regs[ins.b]) pc = ins.c;
                },
                OP_HALT => {
                    hash = (hash *% 16777619) ^ regs[ins.a];
                    break;
                },
                else => break,
            }
        }
    }
    return hash;
}
