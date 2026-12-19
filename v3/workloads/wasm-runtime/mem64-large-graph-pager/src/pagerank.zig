const std = @import("std");
const csr = @import("csr_graph.zig");
const policies = @import("table64_policies.zig");

pub const TOTAL_MASS_Q32: u64 = 1 << 32;

pub const RankEntry = struct {
    vertex: u32,
    rank_q32: u64,
};

pub const PageRankResult = struct {
    iters: u32,
    final_l1_residual: u64,
    total_mass: u64,
    top_k: [16]RankEntry,
    checksum: u64,
};

fn rankDesc(_: void, a: RankEntry, b: RankEntry) bool {
    if (a.rank_q32 != b.rank_q32) return a.rank_q32 > b.rank_q32;
    return a.vertex < b.vertex;
}

/// Exact Q32 fixed-point pull-based Weighted PageRank & Personalized PageRank
/// over 64-bit CSR transpose graph using `table64` rank blend policies.
pub fn runPageRank(
    alloc: std.mem.Allocator,
    g: *const csr.CsrGraph,
    g_t: *const csr.CsrGraph,
    damp_q16: u32,
    blend_policy_idx: usize,
    personalized_seeds: []const u32,
    max_iters: u32,
) !PageRankResult {
    const n: usize = @intCast(g.num_vertices);
    const n_u64: u64 = g.num_vertices;

    var rank_curr = try alloc.alloc(u64, n);
    var rank_next = try alloc.alloc(u64, n);
    var teleport_vec = try alloc.alloc(u64, n);

    const init_val: u64 = TOTAL_MASS_Q32 / n_u64;
    @memset(rank_curr, init_val);

    // Build teleport distribution scaled by (1 - d)
    const one_minus_d: u64 = 65536 - @as(u64, damp_q16);
    const tele_total: u64 = (TOTAL_MASS_Q32 * one_minus_d) >> 16;

    if (personalized_seeds.len == 0) {
        const per_node = tele_total / n_u64;
        @memset(teleport_vec, per_node);
        const rem = tele_total - per_node * n_u64;
        if (rem > 0) teleport_vec[0] += rem;
    } else {
        @memset(teleport_vec, 0);
        const per_seed = tele_total / personalized_seeds.len;
        for (personalized_seeds) |s| {
            teleport_vec[s % n] += per_seed;
        }
        const rem = tele_total - per_seed * personalized_seeds.len;
        if (rem > 0) teleport_vec[personalized_seeds[0] % n] += rem;
    }

    const blend_fn = policies.RANK_BLENDS[blend_policy_idx % policies.RANK_BLENDS.len];

    var iters: u32 = 0;
    var l1_diff: u64 = 0;

    while (iters < max_iters) : (iters += 1) {
        // Compute dangling node mass
        var dangling_mass: u64 = 0;
        var u: usize = 0;
        while (u < n) : (u += 1) {
            if (g.out_weight_sum[u] == 0) {
                dangling_mass += rank_curr[u];
            }
        }
        const dangling_share: u64 = dangling_mass / n_u64;

        // Pull incoming weighted contributions via transpose CSR
        l1_diff = 0;
        var v: usize = 0;
        while (v < n) : (v += 1) {
            const start: usize = @intCast(g_t.row_ptr[v]);
            const end: usize = @intCast(g_t.row_ptr[v + 1]);
            var incoming: u128 = 0;
            var e: usize = start;
            while (e < end) : (e += 1) {
                const src: usize = g_t.col_idx[e];
                const w: u128 = g_t.weights[e];
                const denom: u128 = g.out_weight_sum[src];
                if (denom > 0) {
                    incoming += (@as(u128, rank_curr[src]) * w) / denom;
                }
            }
            const total_in: u64 = @as(u64, @intCast(incoming)) + dangling_share;
            const next_r = blend_fn(rank_curr[v], total_in, teleport_vec[v], damp_q16);
            rank_next[v] = next_r;
            l1_diff += if (next_r >= rank_curr[v]) next_r - rank_curr[v] else rank_curr[v] - next_r;
        }

        // Swap slices
        const tmp = rank_curr;
        rank_curr = rank_next;
        rank_next = tmp;

        if (l1_diff <= n_u64 * 4) {
            iters += 1;
            break;
        }
    }

    // Collect total mass and top-16 ranked vertices
    var total_mass: u64 = 0;
    const entries = try alloc.alloc(RankEntry, n);
    var hash_acc: u64 = 0x517cc1b727220a95;

    for (rank_curr, 0..) |r, idx| {
        total_mass += r;
        entries[idx] = .{ .vertex = @intCast(idx), .rank_q32 = r };
        hash_acc = hash_acc *% 1099511628211 +% (r ^ @as(u64, idx));
    }

    std.sort.pdq(RankEntry, entries, {}, rankDesc);

    var top_k: [16]RankEntry = undefined;
    for (0..16) |k| {
        top_k[k] = if (k < entries.len) entries[k] else .{ .vertex = 0, .rank_q32 = 0 };
    }

    return PageRankResult{
        .iters = iters,
        .final_l1_residual = l1_diff,
        .total_mass = total_mass,
        .top_k = top_k,
        .checksum = hash_acc,
    };
}
