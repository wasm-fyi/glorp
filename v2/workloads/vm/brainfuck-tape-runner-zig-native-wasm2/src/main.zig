// Pre-bracketed Brainfuck-style tape machine executing arithmetic and copy-loop programs.

const TAPE_LEN = 128;

// Computes: cell[1] += cell[0] * 3, cell[2] += cell[0] * 2, then copies cell[1] into cell[3] & cell[4]
const BF_SRC = "[- >+++ >++ <<] > [- >+ >>+ >+ <<<<] >>> [- <+ >] <<<";

export fn benchmark() u32 {
    var prog: [BF_SRC.len]u8 = undefined;
    var jump: [BF_SRC.len]usize = undefined;
    @memcpy(prog[0..BF_SRC.len], BF_SRC[0..BF_SRC.len]);

    // Precompute matching bracket jump table
    var bstack: [32]usize = undefined;
    var bsp: usize = 0;
    for (0..BF_SRC.len) |i| {
        jump[i] = 0;
        if (prog[i] == '[') {
            bstack[bsp] = i;
            bsp += 1;
        } else if (prog[i] == ']') {
            bsp -= 1;
            const open = bstack[bsp];
            jump[open] = i;
            jump[i] = open;
        }
    }

    var tape: [TAPE_LEN]u8 = undefined;
    var hash: u32 = 0xBF00_1234;

    for (0..64) |run| {
        for (0..TAPE_LEN) |i| tape[i] = 0;
        tape[0] = @intCast(12 + (run & 31));
        tape[5] = @intCast((run * 7) & 0xFF);

        var dp: usize = 0;
        var pc: usize = 0;
        while (pc < prog.len) : (pc += 1) {
            switch (prog[pc]) {
                '>' => dp = (dp + 1) & (TAPE_LEN - 1),
                '<' => dp = (dp + TAPE_LEN - 1) & (TAPE_LEN - 1),
                '+' => tape[dp] +%= 1,
                '-' => tape[dp] -%= 1,
                '[' => {
                    if (tape[dp] == 0) pc = jump[pc];
                },
                ']' => {
                    if (tape[dp] != 0) pc = jump[pc];
                },
                else => {},
            }
        }

        for (0..8) |k| {
            hash = (hash *% 31) ^ tape[k];
        }
    }
    return hash;
}
