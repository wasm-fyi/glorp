// Peephole bytecode optimizer rewriting push-pop, identity-add, and strength-reduction sequences.

const Op = struct {
    kind: u8, // 0=NOP, 1=PUSH, 2=POP, 3=ADD, 4=MUL, 5=SHL, 6=DUP
    arg: i32,
};

export fn benchmark() u32 {
    const n: usize = 256;
    var buf_a: [n]Op = undefined;
    var buf_b: [n]Op = undefined;

    // Synthesize a bytecode stream rich in peephole opportunities
    var rng: u32 = 0x7654_3210;
    for (0..n) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const r = (rng >> 24) & 7;
        buf_a[i] = switch (r) {
            0, 1 => .{ .kind = 1, .arg = @as(i32, @intCast((rng >> 16) & 3)) }, // PUSH 0..3
            2 => .{ .kind = 2, .arg = 0 }, // POP
            3 => .{ .kind = 3, .arg = 0 }, // ADD
            4 => .{ .kind = 4, .arg = 0 }, // MUL
            5 => .{ .kind = 6, .arg = 0 }, // DUP
            else => .{ .kind = 1, .arg = @as(i32, @intCast((rng >> 12) & 15)) },
        };
    }

    var len: usize = n;
    var rewrites: u32 = 0;

    // Run 3 peephole passes over the instruction buffer
    for (0..3) |_| {
        var out_len: usize = 0;
        var i: usize = 0;
        while (i < len) {
            if (i + 1 < len) {
                const a = buf_a[i];
                const b = buf_a[i + 1];
                // PUSH x; POP -> eliminate both
                if (a.kind == 1 and b.kind == 2) {
                    rewrites +%= 1;
                    i += 2;
                    continue;
                }
                // PUSH 0; ADD -> identity eliminate
                if (a.kind == 1 and a.arg == 0 and b.kind == 3) {
                    rewrites +%= 1;
                    i += 2;
                    continue;
                }
                // PUSH 1; MUL -> identity eliminate
                if (a.kind == 1 and a.arg == 1 and b.kind == 4) {
                    rewrites +%= 1;
                    i += 2;
                    continue;
                }
                // PUSH 2; MUL -> strength reduce to SHL 1
                if (a.kind == 1 and a.arg == 2 and b.kind == 4) {
                    buf_b[out_len] = .{ .kind = 5, .arg = 1 };
                    out_len += 1;
                    rewrites +%= 1;
                    i += 2;
                    continue;
                }
                // PUSH x; PUSH y; ADD -> constant fold PUSH (x+y)
                if (i + 2 < len and a.kind == 1 and b.kind == 1 and buf_a[i + 2].kind == 3) {
                    buf_b[out_len] = .{ .kind = 1, .arg = a.arg +% b.arg };
                    out_len += 1;
                    rewrites +%= 1;
                    i += 3;
                    continue;
                }
            }
            buf_b[out_len] = buf_a[i];
            out_len += 1;
            i += 1;
        }
        @memcpy(buf_a[0..out_len], buf_b[0..out_len]);
        len = out_len;
    }

    var hash: u32 = (rewrites << 16) ^ @as(u32, @intCast(len));
    for (0..len) |i| {
        hash ^= (@as(u32, buf_a[i].kind) << 24) ^ @as(u32, @bitCast(buf_a[i].arg));
        hash *%= 0x0100_0193;
    }
    return hash;
}
