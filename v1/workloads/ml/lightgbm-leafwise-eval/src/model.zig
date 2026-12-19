const std = @import("std");
const tree = @import("tree.zig");

pub const NUM_CLASSES: usize = 4;
pub const TREES_PER_CLASS: usize = 12;
pub const NUM_TREES: usize = NUM_CLASSES * TREES_PER_CLASS;
pub const NUM_FEATURES: usize = 16; // 0..9 numeric, 10..15 categorical (cardinalities up to 128)
pub const LEAVES_PER_TREE: usize = 25; // 24 internal split nodes -> 25 leaves (asymmetric leaf-wise)

pub const GbdtModel = struct {
    trees: [NUM_TREES]tree.LeafwiseTree,

    pub fn predictClassProbs(
        self: *const GbdtModel,
        sample: []const f64,
        probs_out: *[NUM_CLASSES]f64,
        leaf_hist: []u32,
    ) usize {
        var raw: [NUM_CLASSES]f64 = .{ 0.0, 0.0, 0.0, 0.0 };
        var leaf_idx: usize = 0;

        for (0..TREES_PER_CLASS) |round| {
            for (0..NUM_CLASSES) |cls| {
                const t_idx = round * NUM_CLASSES + cls;
                raw[cls] += self.trees[t_idx].eval(sample, &leaf_idx);
                if (leaf_idx < leaf_hist.len) {
                    leaf_hist[leaf_idx] += 1;
                }
            }
        }

        // Numerically stable softmax
        var max_v: f64 = raw[0];
        var best_c: usize = 0;
        for (1..NUM_CLASSES) |c| {
            if (raw[c] > max_v) {
                max_v = raw[c];
                best_c = c;
            }
        }
        var sum_exp: f64 = 0.0;
        for (0..NUM_CLASSES) |c| {
            const e = @exp(raw[c] - max_v);
            probs_out[c] = e;
            sum_exp += e;
        }
        const inv = 1.0 / sum_exp;
        for (0..NUM_CLASSES) |c| {
            probs_out[c] *= inv;
        }
        return best_c;
    }
};

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn randUnit(state: *u64) f64 {
    const r = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(r)) * (1.0 / 9007199254740992.0);
}

/// Builds a realistic asymmetric leaf-wise LightGBM tree ensemble using `alloc`.
/// Mimics LightGBM best-first (leaf-wise) growth by expanding the deepest/highest-gain
/// frontier leaf preferentially, creating unbalanced depths (2..9) and multi-word
/// 32-bit categorical membership bitsets.
pub fn buildSyntheticModel(alloc: std.mem.Allocator, seed: u64) !GbdtModel {
    var rng = seed;
    var model: GbdtModel = undefined;
    const internal_cnt = LEAVES_PER_TREE - 1;

    for (0..NUM_TREES) |ti| {
        const nodes = try alloc.alloc(tree.SplitNode, internal_cnt);
        const leaves = try alloc.alloc(f64, LEAVES_PER_TREE);
        var bitset_list = try std.ArrayList(u32).initCapacity(alloc, 32);

        // Grow asymmetric leaf-wise tree: track open leaf slots as parent_idx + side
        var active_parent: [LEAVES_PER_TREE]usize = undefined;
        var active_side: [LEAVES_PER_TREE]u8 = undefined; // 0 = left, 1 = right
        var active_gain: [LEAVES_PER_TREE]f64 = undefined;
        var active_depth: [LEAVES_PER_TREE]u8 = undefined;
        var num_active: usize = 0;

        for (0..internal_cnt) |ni| {
            const is_cat = (splitmix64(&rng) % 5) < 2; // 40% categorical bitset splits
            var dtype: u8 = 0;
            var feat: u16 = 0;
            var thresh: f64 = 0.0;
            var bs_off: u32 = 0;
            var bs_len: u8 = 0;

            if (is_cat) {
                dtype = tree.DECISION_CATEGORICAL;
                feat = @intCast(10 + (splitmix64(&rng) % 6));
                const n_words: u8 = @intCast(1 + (splitmix64(&rng) % 4)); // 32..128 categories
                bs_off = @intCast(bitset_list.items.len);
                bs_len = n_words;
                for (0..n_words) |_| {
                    // Sparse-to-medium subset membership
                    const w = @as(u32, @truncate(splitmix64(&rng))) & @as(u32, @truncate(splitmix64(&rng)));
                    try bitset_list.append(alloc, w | 1);
                }
            } else {
                feat = @intCast(splitmix64(&rng) % 10);
                dtype = tree.DECISION_MISSING_NAN;
                if ((splitmix64(&rng) & 1) != 0) dtype |= tree.DECISION_DEFAULT_LEFT;
                if ((splitmix64(&rng) & 2) != 0) dtype |= tree.DECISION_MISSING_ZERO;
                thresh = (randUnit(&rng) * 4.0) - 2.0;
            }

            nodes[ni] = .{
                .feature_idx = feat,
                .decision_type = dtype,
                .bitset_len = bs_len,
                .bitset_offset = bs_off,
                .threshold = thresh,
                .left_child = -1,
                .right_child = -1,
            };

            var new_depth: u8 = 1;
            if (ni > 0) {
                // Pick highest-gain frontier slot (characteristic of LightGBM leaf-wise growth!)
                var best_slot: usize = 0;
                for (1..num_active) |s| {
                    if (active_gain[s] > active_gain[best_slot]) {
                        best_slot = s;
                    }
                }
                const p_idx = active_parent[best_slot];
                const p_side = active_side[best_slot];
                new_depth = active_depth[best_slot] + 1;

                if (p_side == 0) {
                    nodes[p_idx].left_child = @intCast(ni);
                } else {
                    nodes[p_idx].right_child = @intCast(ni);
                }

                // Replace popped leaf slot with one of the two new child slots
                active_parent[best_slot] = ni;
                active_side[best_slot] = 0;
                active_depth[best_slot] = new_depth;
                active_gain[best_slot] = randUnit(&rng) * (1.0 + 0.15 * @as(f64, @floatFromInt(new_depth)));
            } else {
                active_parent[0] = 0;
                active_side[0] = 0;
                active_depth[0] = 1;
                active_gain[0] = randUnit(&rng);
                num_active = 1;
            }

            // Append right child slot to active frontier (if ni == 0, left is at 0, right at 1)
            active_parent[num_active] = ni;
            active_side[num_active] = 1;
            active_depth[num_active] = new_depth;
            active_gain[num_active] = randUnit(&rng);
            num_active += 1;
        }

        // Assign leaf indices (~0 .. ~(LEAVES_PER_TREE-1)) to remaining frontier slots
        const target_class = ti % NUM_CLASSES;
        for (0..num_active) |li| {
            const p_idx = active_parent[li];
            const encoded_leaf: i32 = ~@as(i32, @intCast(li));
            if (active_side[li] == 0) {
                nodes[p_idx].left_child = encoded_leaf;
            } else {
                nodes[p_idx].right_child = encoded_leaf;
            }
            const sign: f64 = if ((li & 1) == (target_class & 1)) 1.0 else -1.0;
            leaves[li] = sign * (0.25 + 0.9 * randUnit(&rng));
        }

        model.trees[ti] = .{
            .nodes = nodes,
            .leaf_values = leaves,
            .bitsets = try bitset_list.toOwnedSlice(alloc),
            .shrinkage = 0.08,
        };
    }

    return model;
}
