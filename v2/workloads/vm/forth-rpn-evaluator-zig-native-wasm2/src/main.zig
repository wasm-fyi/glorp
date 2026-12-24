// Minimal Forth-like data/return stack interpreter executing colon-word definitions.

const W_LIT: u8 = 1;
const W_DUP: u8 = 2;
const W_SWAP: u8 = 3;
const W_OVER: u8 = 4;
const W_ADD: u8 = 5;
const W_SUB: u8 = 6;
const W_MUL: u8 = 7;
const W_XOR: u8 = 8;
const W_CALL: u8 = 9;
const W_RET: u8 = 10;
const W_HALT: u8 = 11;

// Colon-word dictionary laid out in bytecode:
// 0..7:  : SQUARE  DUP * RET ;
// 4..13: : MIX     OVER SQUARE + SWAP 13 * XOR RET ;
// 14..:  MAIN      calls MIX repeatedly on pushed literals
const PROG = [_]u8{
    // 0: SQUARE (x -- x*x)
    W_DUP, W_MUL, W_RET,
    // 3: MIX (a b -- res)
    W_OVER, W_CALL, 0, W_ADD, W_SWAP, W_LIT, 13, W_MUL, W_XOR, W_RET,
    // 16: DOUBLE_MIX (a b -- res)
    W_OVER, W_OVER, W_CALL, 3, W_SWAP, W_CALL, 3, W_ADD, W_RET,
    // 25: MAIN
    W_CALL, 16, W_CALL, 0, W_CALL, 3, W_HALT,
};

fn execForth(code: []const u8, a: u32, b: u32, c: u32) u32 {
    var dstack: [64]u32 = undefined;
    var rstack: [32]usize = undefined;
    var dsp: usize = 3;
    var rsp: usize = 0;
    dstack[0] = a;
    dstack[1] = b;
    dstack[2] = c;

    var ip: usize = 25;
    while (ip < code.len) {
        const op = code[ip];
        ip += 1;
        switch (op) {
            W_LIT => {
                dstack[dsp] = code[ip];
                dsp += 1;
                ip += 1;
            },
            W_DUP => {
                dstack[dsp] = dstack[dsp - 1];
                dsp += 1;
            },
            W_SWAP => {
                const t = dstack[dsp - 1];
                dstack[dsp - 1] = dstack[dsp - 2];
                dstack[dsp - 2] = t;
            },
            W_OVER => {
                dstack[dsp] = dstack[dsp - 2];
                dsp += 1;
            },
            W_ADD => {
                dsp -= 1;
                dstack[dsp - 1] +%= dstack[dsp];
            },
            W_SUB => {
                dsp -= 1;
                dstack[dsp - 1] -%= dstack[dsp];
            },
            W_MUL => {
                dsp -= 1;
                dstack[dsp - 1] *%= dstack[dsp];
            },
            W_XOR => {
                dsp -= 1;
                dstack[dsp - 1] ^= dstack[dsp];
            },
            W_CALL => {
                const target = code[ip];
                ip += 1;
                rstack[rsp] = ip;
                rsp += 1;
                ip = target;
            },
            W_RET => {
                rsp -= 1;
                ip = rstack[rsp];
            },
            W_HALT => return dstack[dsp - 1],
            else => break,
        }
    }
    return 0;
}

export fn benchmark() u32 {
    var code: [PROG.len]u8 = undefined;
    @memcpy(code[0..PROG.len], PROG[0..PROG.len]);

    var seed: u32 = 0xF047_4000;
    var hash: u32 = 0x811C_9DC5;
    for (0..256) |_| {
        seed = seed *% 1664525 +% 1013904223;
        const a = (seed >> 16) & 255;
        const b = (seed >> 8) & 255;
        const c = seed & 255;
        const r = execForth(&code, a, b, c);
        hash = (hash *% 31) ^ r;
    }
    return hash;
}
