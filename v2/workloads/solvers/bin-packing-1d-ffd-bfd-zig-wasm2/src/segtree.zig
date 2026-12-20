const std = @import("std");

/// Max-segment tree over bin indices for O(log B) First-Fit Decreasing (FFD).
pub const FirstFitSegTree = struct {
    n_pow2: usize,
    tree: []u32,

    pub fn init(alloc: std.mem.Allocator, max_bins: usize, cap: u32) !FirstFitSegTree {
        var p: usize = 1;
        while (p < max_bins) p <<= 1;
        const tree = try alloc.alloc(u32, 2 * p);
        @memset(tree, 0);
        for (0..max_bins) |i| {
            tree[p + i] = cap;
        }
        var idx: usize = p;
        while (idx > 1) {
            idx -= 1;
            tree[idx] = @max(tree[2 * idx], tree[2 * idx + 1]);
        }
        return .{ .n_pow2 = p, .tree = tree };
    }

    /// Finds the smallest bin index with remaining space >= `need` and subtracts `need`.
    pub fn place(self: *FirstFitSegTree, need: u32) usize {
        var node: usize = 1;
        while (node < self.n_pow2) {
            const left = 2 * node;
            if (self.tree[left] >= need) {
                node = left;
            } else {
                node = left + 1;
            }
        }
        const bin_idx = node - self.n_pow2;
        self.tree[node] -= need;
        var cur = node >> 1;
        while (cur >= 1) {
            self.tree[cur] = @max(self.tree[2 * cur], self.tree[2 * cur + 1]);
            cur >>= 1;
        }
        return bin_idx;
    }
};

/// Capacity-indexed segment tree + intrusive free-list buckets for O(log C) Best-Fit Decreasing (BFD).
pub const BestFitSegTree = struct {
    cap: usize,
    n_pow2: usize,
    tree: []u32, // count of currently open bins at each remaining capacity
    head: []i32,
    next_bin: []i32,
    bin_rem: []u32,
    num_open: usize,

    pub fn init(alloc: std.mem.Allocator, max_bins: usize, cap: u32) !BestFitSegTree {
        const c_len = @as(usize, cap) + 1;
        var p: usize = 1;
        while (p < c_len) p <<= 1;
        const tree = try alloc.alloc(u32, 2 * p);
        @memset(tree, 0);
        const head = try alloc.alloc(i32, c_len);
        @memset(head, -1);
        const next_bin = try alloc.alloc(i32, max_bins);
        @memset(next_bin, -1);
        const bin_rem = try alloc.alloc(u32, max_bins);
        @memset(bin_rem, 0);
        return .{
            .cap = @as(usize, cap),
            .n_pow2 = p,
            .tree = tree,
            .head = head,
            .next_bin = next_bin,
            .bin_rem = bin_rem,
            .num_open = 0,
        };
    }

    fn addDelta(self: *BestFitSegTree, rem: usize, delta: i32) void {
        var node = self.n_pow2 + rem;
        if (delta > 0) {
            self.tree[node] += 1;
        } else {
            self.tree[node] -= 1;
        }
        node >>= 1;
        while (node >= 1) {
            self.tree[node] = self.tree[2 * node] + self.tree[2 * node + 1];
            node >>= 1;
        }
    }

    fn pushBin(self: *BestFitSegTree, bin_idx: usize, rem: usize) void {
        self.bin_rem[bin_idx] = @as(u32, @intCast(rem));
        self.next_bin[bin_idx] = self.head[rem];
        self.head[rem] = @as(i32, @intCast(bin_idx));
        self.addDelta(rem, 1);
    }

    fn popBin(self: *BestFitSegTree, rem: usize) usize {
        const b = @as(usize, @intCast(self.head[rem]));
        self.head[rem] = self.next_bin[b];
        self.next_bin[b] = -1;
        self.addDelta(rem, -1);
        return b;
    }

    /// Finds the smallest open bin capacity >= `need`; if none exists, opens a new bin.
    pub fn place(self: *BestFitSegTree, need: u32) usize {
        const best_rem = self.findMinGe(@as(usize, need));
        if (best_rem) |rem| {
            const b = self.popBin(rem);
            const new_rem = rem - @as(usize, need);
            if (new_rem > 0) {
                self.pushBin(b, new_rem);
            }
            return b;
        } else {
            const b = self.num_open;
            self.num_open += 1;
            const new_rem = self.cap - @as(usize, need);
            if (new_rem > 0) {
                self.pushBin(b, new_rem);
            }
            return b;
        }
    }

    fn findMinGe(self: *const BestFitSegTree, min_rem: usize) ?usize {
        if (min_rem > self.cap) return null;
        return self.queryMinGe(1, 0, self.n_pow2 - 1, min_rem);
    }

    fn queryMinGe(self: *const BestFitSegTree, node: usize, lo: usize, hi: usize, min_rem: usize) ?usize {
        if (hi < min_rem or self.tree[node] == 0) return null;
        if (lo == hi) return lo;
        const mid = (lo + hi) >> 1;
        if (self.queryMinGe(2 * node, lo, mid, min_rem)) |found| {
            return found;
        }
        return self.queryMinGe(2 * node + 1, mid + 1, hi, min_rem);
    }
};

pub const HeuristicResult = struct {
    num_bins: usize,
    assign: []usize,
};

pub fn runFfd(alloc: std.mem.Allocator, sorted_items: []const u32, cap: u32) !HeuristicResult {
    const n = sorted_items.len;
    var st = try FirstFitSegTree.init(alloc, n, cap);
    const assign = try alloc.alloc(usize, n);
    var max_bin: usize = 0;
    for (sorted_items, 0..) |w, i| {
        const b = st.place(w);
        assign[i] = b;
        if (b + 1 > max_bin) max_bin = b + 1;
    }
    return .{ .num_bins = max_bin, .assign = assign };
}

pub fn runBfd(alloc: std.mem.Allocator, sorted_items: []const u32, cap: u32) !HeuristicResult {
    const n = sorted_items.len;
    var st = try BestFitSegTree.init(alloc, n, cap);
    const assign = try alloc.alloc(usize, n);
    for (sorted_items, 0..) |w, i| {
        assign[i] = st.place(w);
    }
    return .{ .num_bins = st.num_open, .assign = assign };
}
