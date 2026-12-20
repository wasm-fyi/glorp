const std = @import("std");
const lp_model = @import("lp_model.zig");
const dual_simplex = @import("dual_simplex.zig");

/// 16 MiB static scratch arena reset on every benchmark() call for pure idempotency.
var arena_buf: [16 * 1024 * 1024]u8 align(16) = undefined;

fn quantize1e3(v: f64) i64 {
    return @intFromFloat(@round(v * 1000.0));
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.Wyhash.init(0x51A91E5D0A194A5E);

    // 1. Multi-dimensional knapsack relaxations (heavy bound-flipping Dual Phase II)
    const knap_seeds = [_]u64{ 0x1111222233334444, 0x5555666677778888 };
    for (knap_seeds, 0..) |seed, idx| {
        const lp = lp_model.buildKnapsackLp(alloc, 24 + idx * 8, 40 + idx * 12, seed) catch @trap();
        const res = dual_simplex.solveTwoPhaseDualSimplex(alloc, &lp) catch @trap();
        if (res.status != .optimal) @trap();
        if (!lp.verifyFeasible(res.x, 1.0e-5)) @trap();
        if (@abs(res.primal_obj - res.dual_obj) > 1.0e-4) @trap();

        const q_obj = quantize1e3(res.primal_obj);
        hasher.update(std.mem.asBytes(&q_obj));
        hasher.update(std.mem.asBytes(&res.phase2_pivots));
        hasher.update(std.mem.asBytes(&res.bound_flips));
    }

    // 2. Production & inventory planning LPs (requires Two-Phase Dual Phase I -> Phase II)
    for (0..2) |idx| {
        const lp = lp_model.buildProductionPhase1Lp(alloc, 5 + idx, 5, 0xCAFEBABE00001000 + idx) catch @trap();
        const res = dual_simplex.solveTwoPhaseDualSimplex(alloc, &lp) catch @trap();
        if (res.status != .optimal) @trap();
        if (!lp.verifyFeasible(res.x, 1.0e-5)) @trap();
        if (@abs(res.primal_obj - res.dual_obj) > 1.0e-4) @trap();

        const q_obj = quantize1e3(res.primal_obj);
        hasher.update(std.mem.asBytes(&q_obj));
        hasher.update(std.mem.asBytes(&res.phase1_pivots));
        hasher.update(std.mem.asBytes(&res.phase2_pivots));
    }

    // 3. Capacitated Min-Cost Network Flow LPs
    for (0..2) |idx| {
        const lp = lp_model.buildNetworkFlowLp(alloc, 24 + idx * 8, 0xDEADBEEF12340000 + idx) catch @trap();
        const res = dual_simplex.solveTwoPhaseDualSimplex(alloc, &lp) catch @trap();
        if (res.status != .optimal) @trap();
        if (!lp.verifyFeasible(res.x, 1.0e-5)) @trap();
        if (@abs(res.primal_obj - res.dual_obj) > 1.0e-4) @trap();

        const q_obj = quantize1e3(res.primal_obj);
        hasher.update(std.mem.asBytes(&q_obj));
        hasher.update(std.mem.asBytes(&res.bound_flips));
    }

    // 4. Verify Dual Phase I catches an unbounded / dual-infeasible LP cleanly
    const unb_lp = lp_model.buildDualInfeasibleLp(alloc) catch @trap();
    const unb_res = dual_simplex.solveTwoPhaseDualSimplex(alloc, &unb_lp) catch @trap();
    if (unb_res.status != .dual_infeasible) @trap();
    const tag: u64 = @intFromEnum(unb_res.status);
    hasher.update(std.mem.asBytes(&tag));

    return hasher.final();
}
