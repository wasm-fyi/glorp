//! Hi-C Knight-Ruiz Doubly-Stochastic Matrix Balancing & TAD Caller in Memory64
const std = @import("std");
const hic = @import("hic_matrix.zig");
const kr = @import("knight_ruiz.zig");
const tad = @import("tad_caller.zig");

/// 10 MiB deterministic arena in Memory64 linear memory, reset every call
var g_arena_buf: [10 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeI32(v: f64, scale: f64) i32 {
    if (!std.math.isFinite(v)) return 0;
    const clamped = std.math.clamp(v * scale, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var rng: u64 = 0x41C0_2026_7AD5_9E37;
    var hasher = std.crypto.hash.Blake3.init(.{});

    const n_chroms = 2;
    const bins_per_chrom = 640;
    const max_diag = 96;

    var total_boundaries: u32 = 0;
    var total_kr_iters: u32 = 0;

    for (0..n_chroms) |c| {
        var csr = hic.buildSyntheticHiCMatrix(alloc, c, bins_per_chrom, max_diag, &rng) catch unreachable;
        const kr_res = kr.knightRuizBalance(alloc, &csr) catch unreachable;
        const tad_res = tad.analyzeTadsAndCompartments(alloc, &csr, max_diag) catch unreachable;

        // Verify KR balancing converged & boundaries were called
        if (kr_res.final_residual > 1.0e-3 or tad_res.n_boundaries_w10 < 5) {
            unreachable;
        }

        total_boundaries += tad_res.n_boundaries_w10;
        total_kr_iters += kr_res.outer_iters;

        const meta_words = [_]u32{
            @intCast(c),
            @intCast(csr.n_bins),
            @intCast(csr.raw_vals.len),
            kr_res.active_bins,
            kr_res.outer_iters,
            kr_res.inner_cg_steps,
            @bitCast(quantizeI32(kr_res.final_residual, 1_000_000_000.0)),
            tad_res.n_boundaries_w10,
            tad_res.n_boundaries_w16,
            @bitCast(tad_res.mean_insulation_q),
            tad_res.comp_accuracy_pct,
            tad_res.boundary_f1_pct,
        };
        hasher.update(std.mem.asBytes(&meta_words));

        for (kr_res.x) |xi| {
            const qx = quantizeI32(xi, 100_000.0);
            hasher.update(std.mem.asBytes(&qx));
        }
        for (tad_res.boundary_positions, tad_res.boundary_strengths) |bp, bs| {
            const pair = [_]i32{ @intCast(bp), quantizeI32(bs, 100_000.0) };
            hasher.update(std.mem.asBytes(&pair));
        }
        for (tad_res.di_scores, tad_res.comp_calls) |d_val, cc| {
            const pair = [_]i32{ quantizeI32(d_val, 1000.0), @as(i32, cc) };
            hasher.update(std.mem.asBytes(&pair));
        }
    }

    if (total_boundaries == 0 or total_kr_iters == 0) unreachable;

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
