const std = @import("std");
const bounds = @import("bounds.zig");

pub const BnbResult = struct {
    optimal_bins: usize,
    proven_optimal: bool,
    nodes_explored: u64,
    assign: []usize,
};

const Context = struct {
    items: []const u32,
    cap: u32,
    suffix_sum: []u64,
    bin_rem: []u32,
    cur_assign: []usize,
    best_assign: []usize,
    best_bins: usize,
    l2_bound: usize,
    nodes: u64,
    max_nodes: u64,
    aborted: bool,

    fn dfs(self: *Context, idx: usize, open_bins: usize, min_start_bin: usize) void {
        if (self.aborted or self.best_bins <= self.l2_bound) return;
        self.nodes += 1;
        if (self.nodes >= self.max_nodes) {
            self.aborted = true;
            return;
        }

        if (idx == self.items.len) {
            if (open_bins < self.best_bins) {
                self.best_bins = open_bins;
                @memcpy(self.best_assign, self.cur_assign);
            }
            return;
        }

        // Fast lower bound at current DFS state:
        // Total remaining weight must fit in existing slack + new bins
        const rem_weight = self.suffix_sum[idx];
        var usable_slack: u64 = 0;
        for (0..open_bins) |b| {
            if (self.bin_rem[b] >= self.items[self.items.len - 1]) {
                usable_slack += self.bin_rem[b];
            }
        }
        const extra_bins: usize = if (rem_weight > usable_slack)
            @as(usize, @intCast((rem_weight - usable_slack + self.cap - 1) / self.cap))
        else
            0;
        if (open_bins + extra_bins >= self.best_bins) return;

        const w = self.items[idx];
        const next_min_start: usize = if (idx + 1 < self.items.len and self.items[idx + 1] == w) 1 else 0;

        // Deduplicate open bins with identical remaining capacity
        var seen_count: usize = 0;
        var seen_rems: [64]u32 = undefined;

        for (min_start_bin..open_bins) |b| {
            const rem = self.bin_rem[b];
            if (rem < w) continue;

            var dup = false;
            const check_lim = @min(seen_count, 64);
            for (0..check_lim) |s| {
                if (seen_rems[s] == rem) {
                    dup = true;
                    break;
                }
            }
            if (dup) continue;
            if (seen_count < 64) {
                seen_rems[seen_count] = rem;
                seen_count += 1;
            }

            self.bin_rem[b] -= w;
            self.cur_assign[idx] = b;
            const child_start = if (next_min_start == 1) b else 0;
            self.dfs(idx + 1, open_bins, child_start);
            self.bin_rem[b] += w;
            if (self.aborted or self.best_bins <= self.l2_bound) return;
        }

        // Branch opening a new bin (only if strictly better than best_bins)
        if (open_bins + 1 < self.best_bins) {
            self.bin_rem[open_bins] = self.cap - w;
            self.cur_assign[idx] = open_bins;
            const child_start = if (next_min_start == 1) open_bins else 0;
            self.dfs(idx + 1, open_bins + 1, child_start);
            self.bin_rem[open_bins] = 0;
        }
    }
};

pub fn solveBranchAndBound(
    alloc: std.mem.Allocator,
    sorted_items: []const u32,
    cap: u32,
    init_bins: usize,
    init_assign: []const usize,
    max_nodes: u64,
) !BnbResult {
    const n = sorted_items.len;
    const l2 = bounds.lowerBoundL2(sorted_items, cap);
    const best_assign = try alloc.alloc(usize, n);
    @memcpy(best_assign, init_assign);

    if (init_bins <= l2) {
        return .{
            .optimal_bins = init_bins,
            .proven_optimal = true,
            .nodes_explored = 1,
            .assign = best_assign,
        };
    }

    const suffix_sum = try alloc.alloc(u64, n + 1);
    suffix_sum[n] = 0;
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        suffix_sum[i] = suffix_sum[i + 1] + sorted_items[i];
    }

    const bin_rem = try alloc.alloc(u32, init_bins);
    @memset(bin_rem, 0);
    const cur_assign = try alloc.alloc(usize, n);
    @memset(cur_assign, 0);

    var ctx = Context{
        .items = sorted_items,
        .cap = cap,
        .suffix_sum = suffix_sum,
        .bin_rem = bin_rem,
        .cur_assign = cur_assign,
        .best_assign = best_assign,
        .best_bins = init_bins,
        .l2_bound = l2,
        .nodes = 0,
        .max_nodes = max_nodes,
        .aborted = false,
    };

    ctx.dfs(0, 0, 0);

    return .{
        .optimal_bins = ctx.best_bins,
        .proven_optimal = !ctx.aborted,
        .nodes_explored = ctx.nodes,
        .assign = best_assign,
    };
}
