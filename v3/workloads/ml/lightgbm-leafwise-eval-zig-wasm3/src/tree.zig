const std = @import("std");

pub const DECISION_CATEGORICAL: u8 = 0x01;
pub const DECISION_DEFAULT_LEFT: u8 = 0x02;
pub const DECISION_MISSING_ZERO: u8 = 0x04;
pub const DECISION_MISSING_NAN: u8 = 0x08;

/// Internal split node in a LightGBM leaf-wise tree.
/// Child indices >= 0 refer to internal nodes; < 0 encode leaf index via `~child`.
pub const SplitNode = struct {
    feature_idx: u16,
    decision_type: u8,
    bitset_len: u8, // number of u32 words for categorical splits
    bitset_offset: u32, // offset in tree's u32 bitset pool
    threshold: f64, // numerical threshold
    left_child: i32,
    right_child: i32,
};

pub const LeafwiseTree = struct {
    nodes: []const SplitNode,
    leaf_values: []const f64,
    bitsets: []const u32,
    shrinkage: f64,

    pub fn eval(self: *const LeafwiseTree, sample: []const f64, leaf_idx_out: ?*usize) f64 {
        if (self.nodes.len == 0) {
            if (leaf_idx_out) |p| p.* = 0;
            return self.leaf_values[0] * self.shrinkage;
        }

        var node_idx: i32 = 0;
        while (node_idx >= 0) {
            const node = &self.nodes[@intCast(node_idx)];
            const val = sample[node.feature_idx];

            const go_left = if ((node.decision_type & DECISION_CATEGORICAL) != 0)
                evalCategoricalSplit(node, self.bitsets, val)
            else
                evalNumericSplit(node, val);

            node_idx = if (go_left) node.left_child else node.right_child;
        }

        const leaf_idx: usize = @intCast(~node_idx);
        if (leaf_idx_out) |p| p.* = leaf_idx;
        return self.leaf_values[leaf_idx] * self.shrinkage;
    }
};

inline fn findInBitset(bitset: []const u32, pos: u32) bool {
    const word_idx: usize = pos >> 5;
    if (word_idx >= bitset.len) return false;
    const bit_idx: u5 = @intCast(pos & 31);
    return ((bitset[word_idx] >> bit_idx) & 1) != 0;
}

inline fn evalCategoricalSplit(node: *const SplitNode, pool: []const u32, val: f64) bool {
    if (std.math.isNan(val) or val < 0.0 or val >= 65536.0) {
        return false; // LightGBM routes out-of-range / NaN categories to default (right)
    }
    const cat_id: u32 = @intFromFloat(val);
    const start: usize = node.bitset_offset;
    const end: usize = start + node.bitset_len;
    return findInBitset(pool[start..end], cat_id);
}

inline fn evalNumericSplit(node: *const SplitNode, val: f64) bool {
    const is_nan = std.math.isNan(val);
    if ((node.decision_type & DECISION_MISSING_NAN) != 0 and is_nan) {
        return (node.decision_type & DECISION_DEFAULT_LEFT) != 0;
    }
    if ((node.decision_type & DECISION_MISSING_ZERO) != 0 and (is_nan or val == 0.0)) {
        return (node.decision_type & DECISION_DEFAULT_LEFT) != 0;
    }
    if (is_nan) {
        return (node.decision_type & DECISION_DEFAULT_LEFT) != 0;
    }
    return val <= node.threshold;
}
