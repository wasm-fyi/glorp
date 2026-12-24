// Thompson NFA bytecode simulator with alternation (SPLIT) and Kleene star over ASCII strings.

const OP_CHAR: u8 = 1;
const OP_ANY: u8 = 2;
const OP_SPLIT: u8 = 3;
const OP_JMP: u8 = 4;
const OP_MATCH: u8 = 5;

const Inst = struct { op: u8, ch: u8, x: u8, y: u8 };

// Pattern: (a|b)*c(d|e)+f
const NFA = [_]Inst{
    .{ .op = OP_SPLIT, .ch = 0, .x = 1, .y = 5 }, // 0: loop (a|b)* or exit to 5
    .{ .op = OP_SPLIT, .ch = 0, .x = 2, .y = 3 }, // 1: a | b
    .{ .op = OP_CHAR, .ch = 'a', .x = 4, .y = 0 }, // 2: 'a' -> 4
    .{ .op = OP_CHAR, .ch = 'b', .x = 4, .y = 0 }, // 3: 'b' -> 4
    .{ .op = OP_JMP, .ch = 0, .x = 0, .y = 0 }, // 4: back to 0
    .{ .op = OP_CHAR, .ch = 'c', .x = 6, .y = 0 }, // 5: 'c' -> 6
    .{ .op = OP_SPLIT, .ch = 0, .x = 7, .y = 8 }, // 6: d | e
    .{ .op = OP_CHAR, .ch = 'd', .x = 9, .y = 0 }, // 7: 'd' -> 9
    .{ .op = OP_CHAR, .ch = 'e', .x = 9, .y = 0 }, // 8: 'e' -> 9
    .{ .op = OP_SPLIT, .ch = 0, .x = 6, .y = 10 }, // 9: (d|e)+ repeat or continue
    .{ .op = OP_CHAR, .ch = 'f', .x = 11, .y = 0 }, // 10: 'f' -> 11
    .{ .op = OP_MATCH, .ch = 0, .x = 0, .y = 0 }, // 11: match
};

fn addState(prog: []const Inst, mask: *u32, pc: usize) void {
    const bit: u32 = @as(u32, 1) << @as(u5, @intCast(pc));
    if ((mask.* & bit) != 0) return;
    mask.* |= bit;
    const ins = prog[pc];
    if (ins.op == OP_SPLIT) {
        addState(prog, mask, ins.x);
        addState(prog, mask, ins.y);
    } else if (ins.op == OP_JMP) {
        addState(prog, mask, ins.x);
    }
}

fn matchNfa(prog: []const Inst, text: []const u8) bool {
    var cur: u32 = 0;
    addState(prog, &cur, 0);
    for (text) |c| {
        var nxt: u32 = 0;
        for (0..prog.len) |pc| {
            const bit: u32 = @as(u32, 1) << @as(u5, @intCast(pc));
            if ((cur & bit) == 0) continue;
            const ins = prog[pc];
            if ((ins.op == OP_CHAR and ins.ch == c) or ins.op == OP_ANY) {
                addState(prog, &nxt, ins.x);
            }
        }
        cur = nxt;
        if (cur == 0) return false;
    }
    return (cur & (@as(u32, 1) << 11)) != 0;
}

export fn benchmark() u32 {
    var prog: [NFA.len]Inst = undefined;
    @memcpy(prog[0..NFA.len], NFA[0..NFA.len]);

    var buf: [32]u8 = undefined;
    var seed: u32 = 0x740A_950A;
    var matches: u32 = 0;
    var hash: u32 = 0x811C_9DC5;

    for (0..256) |t| {
        var len: usize = 0;
        const ab_len: usize = 4 + (t & 7);
        for (0..ab_len) |_| {
            seed = seed *% 1664525 +% 1013904223;
            buf[len] = if (((seed >> 16) & 1) == 0) 'a' else 'b';
            len += 1;
        }
        buf[len] = if ((t % 5) == 0) 'x' else 'c';
        len += 1;
        const de_len: usize = 1 + ((t >> 3) & 5);
        for (0..de_len) |_| {
            seed = seed *% 1664525 +% 1013904223;
            buf[len] = if (((seed >> 16) & 1) == 0) 'd' else 'e';
            len += 1;
        }
        buf[len] = 'f';
        len += 1;

        const ok = matchNfa(&prog, buf[0..len]);
        if (ok) matches +%= 1;
        hash = (hash *% 31) ^ (if (ok) @as(u32, @intCast(t + 1)) else 0);
    }
    return hash ^ (matches << 16);
}
