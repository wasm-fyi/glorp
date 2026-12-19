const std = @import("std");
const ir = @import("ir.zig");
const peephole = @import("peephole.zig");
const Instr = ir.Instr;

var heap_buf: [1024 * 1024]u8 = undefined;

fn nextRand(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn hashU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn verifyGoldenPeepholes(alloc: std.mem.Allocator) ?u64 {
    var out_buf: [512]Instr = undefined;

    // 1. Constant folding tree: ((17 + 25) * 3 - 6) ^ 0x15 == (126 - 6) ^ 21 == 120 ^ 21 == 109
    const p1 = [_]Instr{
        .{ .i32_const = 17 },
        .{ .i32_const = 25 },
        .i32_add,
        .{ .i32_const = 3 },
        .i32_mul,
        .{ .i32_const = 6 },
        .i32_sub,
        .{ .i32_const = 0x15 },
        .i32_xor,
    };
    const r1 = peephole.optimizePeephole(alloc, &p1, &out_buf) catch return null;
    if (r1.len != 1 or out_buf[0] != .i32_const or out_buf[0].i32_const != 109) return null;

    // 2. Redundant local.set/local.get + algebraic identity + eqz chain
    const p2 = [_]Instr{
        .{ .local_get = 0 },
        .{ .i32_const = 0 },
        .i32_add,
        .{ .i32_const = 1 },
        .i32_mul,
        .{ .local_set = 1 },
        .{ .local_get = 1 },
        .{ .i32_const = 8 },
        .i32_mul, // strength-reduced to shl 3
        .{ .local_set = 2 },
        .{ .local_get = 2 },
        .{ .i32_const = 0 },
        .i32_eq,
        .i32_eqz,
        .i32_eqz, // -> single i32_eqz!
        .{ .i32_const = 4 },
        .i32_add,
    };
    const r2 = peephole.optimizePeephole(alloc, &p2, &out_buf) catch return null;
    if (r2.len >= p2.len or r2.stats.local_elims == 0 or r2.stats.eqz_elims == 0) return null;

    // Verify exact semantic equivalence for multiple inputs
    const inputs = [_]i64{ 0, 1, -5, 42, 0x1234567 };
    var h: u64 = 14695981039346656037;
    for (inputs) |inp| {
        const e_orig = ir.evalIr(&p2, &[_]i64{inp});
        const e_opt = ir.evalIr(out_buf[0..r2.len], &[_]i64{inp});
        if (e_orig.trapped != e_opt.trapped or e_orig.value != e_opt.value) return null;
        h = hashU64(h, @bitCast(e_opt.value));
    }

    // 3. Safe division check: division by zero MUST NOT be folded!
    const p3 = [_]Instr{
        .{ .i32_const = 100 },
        .{ .i32_const = 0 },
        .i32_div_s,
    };
    const r3 = peephole.optimizePeephole(alloc, &p3, &out_buf) catch return null;
    if (r3.len != 3) return null;
    const e3 = ir.evalIr(out_buf[0..r3.len], &.{});
    if (!e3.trapped) return null;

    return h;
}

fn buildSynthesizedProgram(rng: *u64, buf: []Instr, num_blocks: usize) usize {
    var pos: usize = 0;

    // Initialize accumulator local 2 from param 0
    buf[pos] = .{ .local_get = 0 };
    pos += 1;
    buf[pos] = .{ .local_set = 2 };
    pos += 1;
    buf[pos] = .{ .i32_const = 0 };
    pos += 1;
    buf[pos] = .{ .local_set = 3 };
    pos += 1;

    // Loop over param 1 iterations
    buf[pos] = .block_start;
    pos += 1;
    buf[pos] = .loop_start;
    pos += 1;
    buf[pos] = .{ .local_get = 3 };
    pos += 1;
    buf[pos] = .{ .local_get = 1 };
    pos += 1;
    buf[pos] = .i32_ge_s;
    pos += 1;
    buf[pos] = .{ .br_if = 1 };
    pos += 1;

    for (0..num_blocks) |_| {
        const pattern = nextRand(rng) % 5;
        const c1: i32 = @truncate(@as(i64, @bitCast(nextRand(rng))) & 0xfff);
        const c2: i32 = @truncate(@as(i64, @bitCast(nextRand(rng))) & 0xfff);

        switch (pattern) {
            0 => {
                // Constant-foldable arithmetic subtree added to local 2
                buf[pos] = .{ .local_get = 2 };
                buf[pos + 1] = .{ .i32_const = c1 };
                buf[pos + 2] = .{ .i32_const = c2 };
                buf[pos + 3] = .i32_add;
                buf[pos + 4] = .{ .i32_const = 3 };
                buf[pos + 5] = .i32_mul;
                buf[pos + 6] = .i32_xor;
                buf[pos + 7] = .{ .local_set = 2 };
                buf[pos + 8] = .{ .local_get = 2 }; // redundant set/get!
                buf[pos + 9] = .drop; // tee+drop!
                pos += 10;
            },
            1 => {
                // Algebraic identities & power-of-2 mul
                buf[pos] = .{ .local_get = 2 };
                buf[pos + 1] = .{ .i32_const = 0 };
                buf[pos + 2] = .i32_or;
                buf[pos + 3] = .{ .i32_const = 1 };
                buf[pos + 4] = .i32_mul;
                buf[pos + 5] = .{ .i32_const = 16 };
                buf[pos + 6] = .i32_mul; // -> shl 4
                buf[pos + 7] = .{ .i32_const = -1 };
                buf[pos + 8] = .i32_and;
                buf[pos + 9] = .{ .local_set = 2 };
                pos += 10;
            },
            2 => {
                // i64 constant subtree wrapped to i32
                buf[pos] = .{ .local_get = 2 };
                buf[pos + 1] = .{ .i64_const = @as(i64, c1) * 1000003 };
                buf[pos + 2] = .{ .i64_const = @as(i64, c2) + 7 };
                buf[pos + 3] = .i64_xor;
                buf[pos + 4] = .{ .i64_const = 3 };
                buf[pos + 5] = .i64_shl;
                buf[pos + 6] = .i32_wrap_i64;
                buf[pos + 7] = .i32_add;
                buf[pos + 8] = .{ .local_set = 2 };
                pos += 9;
            },
            3 => {
                // eqz simplification + conditional select
                buf[pos] = .{ .local_get = 2 };
                buf[pos + 1] = .{ .i32_const = 1 };
                buf[pos + 2] = .i32_add;
                buf[pos + 3] = .{ .local_get = 2 };
                buf[pos + 4] = .{ .i32_const = 5 };
                buf[pos + 5] = .i32_xor;
                buf[pos + 6] = .{ .local_get = 3 };
                buf[pos + 7] = .{ .i32_const = 0 };
                buf[pos + 8] = .i32_eq;
                buf[pos + 9] = .i32_eqz;
                buf[pos + 10] = .i32_eqz;
                buf[pos + 11] = .select;
                buf[pos + 12] = .{ .local_set = 2 };
                pos += 13;
            },
            else => {
                // Pure dead constant + clz/popcnt fold
                buf[pos] = .{ .i32_const = c1 | 1 };
                buf[pos + 1] = .i32_popcnt;
                buf[pos + 2] = .{ .i32_const = c2 };
                buf[pos + 3] = .i32_clz;
                buf[pos + 4] = .i32_add;
                buf[pos + 5] = .{ .local_get = 2 };
                buf[pos + 6] = .i32_xor;
                buf[pos + 7] = .{ .local_set = 2 };
                pos += 8;
            },
        }
    }

    // Increment loop index & branch
    buf[pos] = .{ .local_get = 3 };
    buf[pos + 1] = .{ .i32_const = 1 };
    buf[pos + 2] = .i32_add;
    buf[pos + 3] = .{ .local_set = 3 };
    buf[pos + 4] = .{ .br = 0 };
    buf[pos + 5] = .end_blk;
    buf[pos + 6] = .end_blk;

    // Return local 2
    buf[pos + 7] = .{ .local_get = 2 };
    pos += 8;
    return pos;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var checksum = verifyGoldenPeepholes(alloc) orelse return 0xDEAD0001;

    var rng: u64 = 0x3141592653589793;
    var src_buf: [512]Instr = undefined;
    var opt_buf: [512]Instr = undefined;

    for (0..40) |round| {
        const n_blocks: usize = @intCast(4 + (nextRand(&rng) % 10));
        const src_len = buildSynthesizedProgram(&rng, &src_buf, n_blocks);
        const res = peephole.optimizePeephole(alloc, src_buf[0..src_len], &opt_buf) catch return 0xDEAD0002;

        if (res.len >= src_len) return 0xDEAD0003;

        const arg0: i64 = @as(i64, @intCast(round * 37 + 11));
        const arg1: i64 = 6;
        const orig_eval = ir.evalIr(src_buf[0..src_len], &[_]i64{ arg0, arg1 });
        const opt_eval = ir.evalIr(opt_buf[0..res.len], &[_]i64{ arg0, arg1 });

        if (orig_eval.trapped != opt_eval.trapped or orig_eval.value != opt_eval.value) {
            return 0xDEAD0004;
        }

        checksum = hashU64(checksum, @bitCast(opt_eval.value));
        checksum = hashU64(checksum, res.stats.folds);
        checksum = hashU64(checksum, res.stats.algebraic);
        checksum = hashU64(checksum, res.stats.local_elims);
        checksum = hashU64(checksum, res.stats.eqz_elims);
        checksum = hashU64(checksum, res.len);
        for (opt_buf[0..res.len]) |ins| {
            checksum = ins.hashBytes(checksum);
        }
    }

    return checksum;
}
