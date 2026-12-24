// Compact stack bytecode VM with arithmetic, local slots, and conditional jumps.

const OP_PUSH: u8 = 1;
const OP_LOAD: u8 = 2;
const OP_STORE: u8 = 3;
const OP_ADD: u8 = 4;
const OP_SUB: u8 = 5;
const OP_MUL: u8 = 6;
const OP_XOR: u8 = 7;
const OP_JNZ: u8 = 8;
const OP_HALT: u8 = 9;

// Bytecode: iterative Fibonacci-like recurrence + mixing over local[2] iterations
// local[0] = a, local[1] = b, local[2] = counter, local[3] = acc
const PROG = [_]u8{
    OP_LOAD, 0,     OP_LOAD, 1,     OP_ADD,         OP_STORE, 4, // t = a + b
    OP_LOAD, 1,     OP_STORE, 0, // a = b
    OP_LOAD, 4,     OP_STORE, 1, // b = t
    OP_LOAD, 3,     OP_PUSH, 31,    OP_MUL,         OP_LOAD, 4, OP_XOR, OP_STORE, 3,
    OP_LOAD, 2,     OP_PUSH, 1,     OP_SUB,         OP_STORE, 2,
    OP_LOAD, 2,     OP_JNZ, 0, // loop back to PC 0 while counter != 0
    OP_LOAD, 3,     OP_HALT,
};

fn runVm(code: []const u8, init_a: u32, init_b: u32, iters: u32) u32 {
    var stack: [64]u32 = undefined;
    var locals: [8]u32 = .{ init_a, init_b, iters, 0x811C_9DC5, 0, 0, 0, 0 };
    var sp: usize = 0;
    var pc: usize = 0;

    while (pc < code.len) {
        const op = code[pc];
        pc += 1;
        switch (op) {
            OP_PUSH => {
                stack[sp] = code[pc];
                sp += 1;
                pc += 1;
            },
            OP_LOAD => {
                stack[sp] = locals[code[pc]];
                sp += 1;
                pc += 1;
            },
            OP_STORE => {
                sp -= 1;
                locals[code[pc]] = stack[sp];
                pc += 1;
            },
            OP_ADD => {
                sp -= 1;
                stack[sp - 1] +%= stack[sp];
            },
            OP_SUB => {
                sp -= 1;
                stack[sp - 1] -%= stack[sp];
            },
            OP_MUL => {
                sp -= 1;
                stack[sp - 1] *%= stack[sp];
            },
            OP_XOR => {
                sp -= 1;
                stack[sp - 1] ^= stack[sp];
            },
            OP_JNZ => {
                const target = code[pc];
                pc += 1;
                sp -= 1;
                if (stack[sp] != 0) pc = target;
            },
            OP_HALT => return stack[sp - 1],
            else => break,
        }
    }
    return 0;
}

export fn benchmark() u32 {
    var code_buf: [PROG.len]u8 = undefined;
    @memcpy(code_buf[0..PROG.len], PROG[0..PROG.len]);

    var hash: u32 = 0x57AC_4001;
    for (0..32) |i| {
        const a: u32 = @intCast(i + 1);
        const b: u32 = @intCast(i * 3 + 2);
        const res = runVm(&code_buf, a, b, 60);
        hash = (hash *% 16777619) ^ res;
    }
    return hash;
}
