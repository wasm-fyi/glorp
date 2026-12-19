const std = @import("std");
const CsrGraph = @import("csr.zig").CsrGraph;

pub const RankedNode = struct {
    id: u32,
    score: f64,
};

pub const PageRankResult = struct {
    ranks: []f64,
    iterations: u32,
    final_l1_residual: f64,
    dangling_mass: f64,
    mass_sum: f64,
    verified: bool,
};

pub fn computePageRank(
    alloc: std.mem.Allocator,
    g: *const CsrGraph,
    alpha: f64,
    tol: f64,
    max_iters: u32,
) !PageRankResult {
    const n: usize = g.n;
    const inv_n: f64 = 1.0 / @as(f64, @floatFromInt(n));

    var r_curr = try alloc.alloc(f64, n);
    var r_next = try alloc.alloc(f64, n);
    const inv_out = try alloc.alloc(f64, n);

    for (0..n) |i| {
        r_curr[i] = inv_n;
        inv_out[i] = if (g.out_deg[i] > 0) 1.0 / @as(f64, @floatFromInt(g.out_deg[i])) else 0.0;
    }

    var iters: u32 = 0;
    var residual: f64 = 1.0;
    var last_dangling: f64 = 0.0;
    var prev_residual: f64 = std.math.inf(f64);
    var contraction_ok = true;

    while (iters < max_iters) : (iters += 1) {
        var dangling_sum: f64 = 0.0;
        for (g.dangling_nodes) |u| {
            dangling_sum += r_curr[u];
        }
        last_dangling = dangling_sum;

        const teleport_base = ((1.0 - alpha) + alpha * dangling_sum) * inv_n;
        @memset(r_next, teleport_base);

        for (0..n) |u| {
            if (g.out_deg[u] == 0) continue;
            const contrib = alpha * r_curr[u] * inv_out[u];
            const start = g.row_ptr[u];
            const end = g.row_ptr[u + 1];
            for (g.col_idx[start..end]) |v| {
                r_next[v] += contrib;
            }
        }

        // Normalize to prevent floating-point drift on the probability simplex
        var sum_next: f64 = 0.0;
        for (r_next) |val| {
            sum_next += val;
        }
        const norm = 1.0 / sum_next;
        var l1: f64 = 0.0;
        for (0..n) |i| {
            r_next[i] *= norm;
            l1 += @abs(r_next[i] - r_curr[i]);
        }

        // Swap slices
        const tmp = r_curr;
        r_curr = r_next;
        r_next = tmp;

        // Verify contraction (L1 norm of Markov operator P_alpha is <= alpha)
        if (iters > 1 and l1 > prev_residual * (alpha + 1e-6) + 1e-13) {
            contraction_ok = false;
        }
        prev_residual = l1;
        residual = l1;

        if (residual < tol) {
            iters += 1;
            break;
        }
    }

    // Verify stationary simplex and positivity bounds
    var final_sum: f64 = 0.0;
    const min_bound = (1.0 - alpha) * inv_n * (1.0 - 1e-9);
    var bounds_ok = true;
    for (r_curr) |val| {
        final_sum += val;
        if (val < min_bound or std.math.isNan(val)) {
            bounds_ok = false;
        }
    }

    const simplex_ok = @abs(final_sum - 1.0) < 1e-9;
    const converged = residual < tol;

    return PageRankResult{
        .ranks = r_curr,
        .iterations = iters,
        .final_l1_residual = residual,
        .dangling_mass = last_dangling,
        .mass_sum = final_sum,
        .verified = contraction_ok and bounds_ok and simplex_ok and converged,
    };
}

pub fn topKHashes(alloc: std.mem.Allocator, ranks: []const f64, k: usize, hasher: *std.hash.XxHash64) !void {
    const items = try alloc.alloc(RankedNode, ranks.len);
    for (ranks, 0..) |score, idx| {
        items[idx] = .{ .id = @intCast(idx), .score = score };
    }
    const cmp = struct {
        fn less(_: void, a: RankedNode, b: RankedNode) bool {
            if (a.score != b.score) return a.score > b.score;
            return a.id < b.id;
        }
    }.less;
    std.sort.pdq(RankedNode, items, {}, cmp);

    const limit = @min(k, items.len);
    for (items[0..limit]) |item| {
        hasher.update(std.mem.asBytes(&item.id));
        const q: u64 = @intFromFloat(item.score * 1_000_000_000.0);
        hasher.update(std.mem.asBytes(&q));
    }
}
