const std = @import("std");
const telemetry = @import("telemetry.zig");

pub const NUM_TREES: usize = 32;
pub const MAX_DEPTH: usize = 6;
pub const MAX_NODES: usize = 127; // 2^(MAX_DEPTH+1) - 1
pub const M_TRY: usize = 4; // sqrt(16) random feature subset per split
pub const MIN_SAMPLES_SPLIT: usize = 4;

pub const Node = struct {
    is_leaf: bool = true,
    feature_idx: u8 = 0,
    left: u16 = 0,
    right: u16 = 0,
    threshold: f32 = 0.0,
    tree_weight: f32 = 1.0,
    probs: @Vector(4, f32) = @splat(0.0),
};

pub const CartTree = struct {
    nodes: [MAX_NODES]Node = @splat(.{}),
    node_count: u16 = 0,
    oob_accuracy: f32 = 0.0,

    pub fn predictProbs(self: *const CartTree, features: *const [telemetry.NUM_FEATURES]f32) @Vector(4, f32) {
        var cur: u16 = 0;
        while (true) {
            const node = &self.nodes[cur];
            if (node.is_leaf) {
                return node.probs * @as(@Vector(4, f32), @splat(node.tree_weight));
            }
            if (features[node.feature_idx] <= node.threshold) {
                cur = node.left;
            } else {
                cur = node.right;
            }
        }
    }
};

pub const RandomForest = struct {
    trees: [NUM_TREES]CartTree,
    oob_votes: [telemetry.TRAIN_SAMPLES]@Vector(4, f32),
    oob_counts: [telemetry.TRAIN_SAMPLES]u16,

    pub fn initInPlace(self: *RandomForest) void {
        for (&self.trees) |*t| {
            t.* = .{};
        }
        @memset(&self.oob_votes, @as(@Vector(4, f32), @splat(0.0)));
        @memset(&self.oob_counts, 0);
    }

    pub fn train(
        self: *RandomForest,
        train_set: *const [telemetry.TRAIN_SAMPLES]telemetry.Sample,
        scratch: []u16,
        seed: u64,
    ) void {
        var prng = std.Random.SplitMix64.init(seed);
        const boot_indices = scratch[0..telemetry.TRAIN_SAMPLES];
        const work_indices = scratch[telemetry.TRAIN_SAMPLES .. telemetry.TRAIN_SAMPLES * 2];

        for (&self.trees) |*tree| {
            var in_bag: [telemetry.TRAIN_SAMPLES]bool = @splat(false);
            for (0..telemetry.TRAIN_SAMPLES) |i| {
                const pick: usize = @intCast(prng.next() % telemetry.TRAIN_SAMPLES);
                boot_indices[i] = @intCast(pick);
                work_indices[i] = @intCast(pick);
                in_bag[pick] = true;
            }

            tree.node_count = 1;
            _ = buildNode(
                tree,
                0,
                0,
                train_set,
                work_indices,
                &prng,
            );

            // Evaluate out-of-bag accuracy for this tree and weight leaves by OOB reliability
            var oob_total: u32 = 0;
            var oob_correct: u32 = 0;
            for (0..telemetry.TRAIN_SAMPLES) |i| {
                if (!in_bag[i]) {
                    const p = tree.predictProbs(&train_set[i].features);
                    const pred = argmax4(p);
                    if (pred == train_set[i].label) oob_correct += 1;
                    oob_total += 1;
                }
            }
            const oob_acc: f32 = if (oob_total > 0)
                @as(f32, @floatFromInt(oob_correct)) / @as(f32, @floatFromInt(oob_total))
            else
                0.75;
            tree.oob_accuracy = oob_acc;

            // Update leaf weights & accumulate OOB vote tally
            const weight: f32 = 0.5 + oob_acc;
            for (0..tree.node_count) |ni| {
                if (tree.nodes[ni].is_leaf) {
                    tree.nodes[ni].tree_weight = weight;
                }
            }
            for (0..telemetry.TRAIN_SAMPLES) |i| {
                if (!in_bag[i]) {
                    self.oob_votes[i] += tree.predictProbs(&train_set[i].features);
                    self.oob_counts[i] += 1;
                }
            }
        }
    }

    pub fn predictSample(self: *const RandomForest, features: *const [telemetry.NUM_FEATURES]f32) @Vector(4, f32) {
        var sum: @Vector(4, f32) = @splat(0.0);
        var w_sum: f32 = 0.0;
        for (&self.trees) |*tree| {
            sum += tree.predictProbs(features);
            w_sum += 0.5 + tree.oob_accuracy;
        }
        const inv = @as(@Vector(4, f32), @splat(1.0 / w_sum));
        return sum * inv;
    }
};

fn buildNode(
    tree: *CartTree,
    node_idx: u16,
    depth: usize,
    train_set: *const [telemetry.TRAIN_SAMPLES]telemetry.Sample,
    indices: []u16,
    prng: *std.Random.SplitMix64,
) u16 {
    var counts = [4]u32{ 0, 0, 0, 0 };
    for (indices) |idx| {
        counts[train_set[idx].label] += 1;
    }
    const n_total: f32 = @floatFromInt(indices.len);
    const inv_n: f32 = 1.0 / n_total;
    const probs = @Vector(4, f32){
        @as(f32, @floatFromInt(counts[0])) * inv_n,
        @as(f32, @floatFromInt(counts[1])) * inv_n,
        @as(f32, @floatFromInt(counts[2])) * inv_n,
        @as(f32, @floatFromInt(counts[3])) * inv_n,
    };

    const parent_gini = giniFromCounts(&counts, indices.len);
    if (depth >= MAX_DEPTH or indices.len < MIN_SAMPLES_SPLIT or parent_gini <= 1e-6 or tree.node_count + 2 > MAX_NODES) {
        tree.nodes[node_idx] = .{
            .is_leaf = true,
            .probs = probs,
        };
        return node_idx;
    }

    // Select M_TRY distinct candidate features
    var feat_pool: [telemetry.NUM_FEATURES]u8 = undefined;
    for (0..telemetry.NUM_FEATURES) |f| feat_pool[f] = @intCast(f);
    for (0..M_TRY) |i| {
        const j = i + @as(usize, @intCast(prng.next() % (telemetry.NUM_FEATURES - i)));
        const tmp = feat_pool[i];
        feat_pool[i] = feat_pool[j];
        feat_pool[j] = tmp;
    }

    var best_gain: f32 = 0.0;
    var best_feat: u8 = 0;
    var best_thresh: f32 = 0.0;
    var found = false;

    for (0..M_TRY) |fi| {
        const feat = feat_pool[fi];
        var min_v: f32 = 1e9;
        var max_v: f32 = -1e9;
        for (indices) |idx| {
            const v = train_set[idx].features[feat];
            if (v < min_v) min_v = v;
            if (v > max_v) max_v = v;
        }
        if (max_v - min_v < 1e-5) continue;

        // Evaluate 7 quantile-spaced split thresholds
        for (1..8) |step| {
            const frac = @as(f32, @floatFromInt(step)) / 8.0;
            const thresh = min_v + frac * (max_v - min_v);
            var l_counts = [4]u32{ 0, 0, 0, 0 };
            var r_counts = [4]u32{ 0, 0, 0, 0 };
            var l_n: usize = 0;
            var r_n: usize = 0;
            for (indices) |idx| {
                const lbl = train_set[idx].label;
                if (train_set[idx].features[feat] <= thresh) {
                    l_counts[lbl] += 1;
                    l_n += 1;
                } else {
                    r_counts[lbl] += 1;
                    r_n += 1;
                }
            }
            if (l_n == 0 or r_n == 0) continue;

            const l_gini = giniFromCounts(&l_counts, l_n);
            const r_gini = giniFromCounts(&r_counts, r_n);
            const weighted_gini = (@as(f32, @floatFromInt(l_n)) * l_gini + @as(f32, @floatFromInt(r_n)) * r_gini) * inv_n;
            const gain = parent_gini - weighted_gini;
            if (gain > best_gain) {
                best_gain = gain;
                best_feat = feat;
                best_thresh = thresh;
                found = true;
            }
        }
    }

    if (!found or best_gain <= 1e-5) {
        tree.nodes[node_idx] = .{
            .is_leaf = true,
            .probs = probs,
        };
        return node_idx;
    }

    // In-place Lomuto partition of indices around best_thresh
    var split_pos: usize = 0;
    for (0..indices.len) |i| {
        if (train_set[indices[i]].features[best_feat] <= best_thresh) {
            const tmp = indices[split_pos];
            indices[split_pos] = indices[i];
            indices[i] = tmp;
            split_pos += 1;
        }
    }

    const left_idx = tree.node_count;
    const right_idx = tree.node_count + 1;
    tree.node_count += 2;

    tree.nodes[node_idx] = .{
        .is_leaf = false,
        .feature_idx = best_feat,
        .left = left_idx,
        .right = right_idx,
        .threshold = best_thresh,
        .probs = probs,
    };

    _ = buildNode(tree, left_idx, depth + 1, train_set, indices[0..split_pos], prng);
    _ = buildNode(tree, right_idx, depth + 1, train_set, indices[split_pos..], prng);
    return node_idx;
}

inline fn giniFromCounts(counts: *const [4]u32, total: usize) f32 {
    const inv: f32 = 1.0 / @as(f32, @floatFromInt(total));
    const v = @Vector(4, f32){
        @as(f32, @floatFromInt(counts[0])) * inv,
        @as(f32, @floatFromInt(counts[1])) * inv,
        @as(f32, @floatFromInt(counts[2])) * inv,
        @as(f32, @floatFromInt(counts[3])) * inv,
    };
    const sq = v * v;
    const sum_sq = sq[0] + sq[1] + sq[2] + sq[3];
    return 1.0 - sum_sq;
}

pub inline fn argmax4(v: @Vector(4, f32)) u8 {
    var best_idx: u8 = 0;
    var best_val: f32 = v[0];
    inline for (1..4) |k| {
        if (v[k] > best_val) {
            best_val = v[k];
            best_idx = @intCast(k);
        }
    }
    return best_idx;
}
