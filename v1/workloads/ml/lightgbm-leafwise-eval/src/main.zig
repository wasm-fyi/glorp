const std = @import("std");
const tree = @import("tree.zig");
const model = @import("model.zig");

var heap_buf: [512 * 1024]u8 = undefined;

fn hashU32(h: *std.hash.XxHash64, v: u32) void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    h.update(&b);
}

fn hashF64Quant(h: *std.hash.XxHash64, v: f64) void {
    const q: i64 = @intFromFloat(v * 1048576.0 + (if (v >= 0.0) @as(f64, 0.5) else @as(f64, -0.5)));
    var b: [8]u8 = undefined;
    std.mem.writeInt(i64, &b, q, .little);
    h.update(&b);
}

fn verifyKat() bool {
    // Hand-crafted asymmetric LightGBM tree:
    // Node 0: categorical feature 1 in 3-word bitset {3, 33, 71} -> left=Node 1, right=Leaf 0 (1.5)
    // Node 1: numeric feature 0 <= 2.5 (missing NaN -> default left) -> left=Node 2, right=Leaf 1 (-0.5)
    // Node 2: numeric feature 2 <= 0.0 (missing zero -> default right) -> left=Leaf 2 (2.25), right=Leaf 3 (-1.25)
    const bitsets = [_]u32{
        1 << 3,        // bit 3
        1 << (33 - 32), // bit 33
        1 << (71 - 64), // bit 71
    };
    const nodes = [_]tree.SplitNode{
        .{
            .feature_idx = 1,
            .decision_type = tree.DECISION_CATEGORICAL,
            .bitset_len = 3,
            .bitset_offset = 0,
            .threshold = 0.0,
            .left_child = 1,
            .right_child = ~@as(i32, 0),
        },
        .{
            .feature_idx = 0,
            .decision_type = tree.DECISION_MISSING_NAN | tree.DECISION_DEFAULT_LEFT,
            .bitset_len = 0,
            .bitset_offset = 0,
            .threshold = 2.5,
            .left_child = 2,
            .right_child = ~@as(i32, 1),
        },
        .{
            .feature_idx = 2,
            .decision_type = tree.DECISION_MISSING_ZERO,
            .bitset_len = 0,
            .bitset_offset = 0,
            .threshold = 0.0,
            .left_child = ~@as(i32, 2),
            .right_child = ~@as(i32, 3),
        },
    };
    const leaves = [_]f64{ 1.5, -0.5, 2.25, -1.25 };
    const t = tree.LeafwiseTree{
        .nodes = &nodes,
        .leaf_values = &leaves,
        .bitsets = &bitsets,
        .shrinkage = 1.0,
    };

    var leaf_idx: usize = 0;
    // Cat 71 (in bitset) -> Node 1 (f0 = NaN -> default left) -> Node 2 (f2 = -1.0 <= 0) -> Leaf 2 (2.25)
    const s1 = [_]f64{ std.math.nan(f64), 71.0, -1.0 };
    if (@abs(t.eval(&s1, &leaf_idx) - 2.25) > 1e-12 or leaf_idx != 2) return false;

    // Cat 33 (in bitset) -> Node 1 (f0 = 1.0 <= 2.5) -> Node 2 (f2 = 0.0 missing_zero -> default right) -> Leaf 3 (-1.25)
    const s2 = [_]f64{ 1.0, 33.0, 0.0 };
    if (@abs(t.eval(&s2, &leaf_idx) - (-1.25)) > 1e-12 or leaf_idx != 3) return false;

    // Cat 72 (not in bitset) -> Leaf 0 (1.5)
    const s3 = [_]f64{ 1.0, 72.0, -1.0 };
    if (@abs(t.eval(&s3, &leaf_idx) - 1.5) > 1e-12 or leaf_idx != 0) return false;

    // Cat 200 (out-of-range > 96 bits) -> Leaf 0 (1.5)
    const s4 = [_]f64{ 1.0, 200.0, -1.0 };
    if (@abs(t.eval(&s4, &leaf_idx) - 1.5) > 1e-12 or leaf_idx != 0) return false;

    // Cat 3 (in bitset) -> Node 1 (f0 = 3.0 > 2.5) -> Leaf 1 (-0.5)
    const s5 = [_]f64{ 3.0, 3.0, -1.0 };
    if (@abs(t.eval(&s5, &leaf_idx) - (-0.5)) > 1e-12 or leaf_idx != 1) return false;

    return true;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub export fn benchmark() u64 {
    if (!verifyKat()) return 0xDEAD0007;

    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const gbdt = model.buildSyntheticModel(alloc, 0x16B3_2026_CAFE_0001) catch return 0xDEAD0008;

    const num_samples: usize = 512;
    var sample: [model.NUM_FEATURES]f64 = undefined;
    var probs: [model.NUM_CLASSES]f64 = undefined;
    var class_counts: [model.NUM_CLASSES]u32 = .{ 0, 0, 0, 0 };
    var leaf_hist: [model.LEAVES_PER_TREE]u32 = @splat(0);

    var hasher = std.hash.XxHash64.init(0x16B3_74EE_EA7A_1001);
    var rng: u64 = 0x7AB0_1A40_DA7A_5EED;

    for (0..num_samples) |si| {
        // 10 numeric features with occasional NaN or exact zero
        for (0..10) |f| {
            const r = splitmix64(&rng);
            if ((r % 23) == 0) {
                sample[f] = std.math.nan(f64);
            } else if ((r % 19) == 0) {
                sample[f] = 0.0;
            } else {
                const u = @as(f64, @floatFromInt(r >> 11)) * (1.0 / 9007199254740992.0);
                sample[f] = (u * 4.5) - 2.25 + 0.25 * @as(f64, @floatFromInt((si + f) % 5));
            }
        }
        // 6 categorical features with cardinalities up to 128
        for (10..model.NUM_FEATURES) |f| {
            const r = splitmix64(&rng);
            const cat: u32 = if ((r % 31) == 0) 140 else @intCast(r % 128);
            sample[f] = @floatFromInt(cat);
        }

        const pred = gbdt.predictClassProbs(&sample, &probs, &leaf_hist);
        class_counts[pred] += 1;
        hashU32(&hasher, @intCast(pred));
        for (probs) |p| {
            hashF64Quant(&hasher, p);
        }
    }

    for (class_counts) |c| hashU32(&hasher, c);
    for (leaf_hist) |lh| hashU32(&hasher, lh);

    return hasher.final();
}
