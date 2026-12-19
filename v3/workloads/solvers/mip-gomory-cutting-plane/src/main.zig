const std = @import("std");
const model = @import("model.zig");
const bnc = @import("branch_and_cut.zig");

/// Static 16 MiB scratch arena reset on every benchmark() call for 100% idempotence
/// and zero host imports under wasm64-freestanding!
var arena_buf: [16 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeObj(v: f64) i64 {
    return @intFromFloat(@round(v * 1000.0));
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.Wyhash.init(0x60A027C077123456);

    for (0..model.NUM_MIP_INSTANCES) |idx| {
        const prob = model.buildInstance(idx);
        const solver = bnc.BranchAndCut.init(alloc, &prob) catch @trap();
        const rep = solver.solve(1200) catch @trap();

        // Strict verification: every MIP must prove optimality with a verified feasible integer solution!
        if (!rep.optimal) @trap();
        if (!prob.verifySolution(rep.best_x[0..prob.n_vars], 1e-5)) @trap();

        const q_opt = quantizeObj(rep.best_obj);
        const q_root_lp = quantizeObj(rep.root_lp_obj);
        const q_root_cut = quantizeObj(rep.root_cut_obj);

        // Verify valid relaxation ordering: root_lp <= root_cut <= optimal_mip!
        if (rep.root_cut_obj < rep.root_lp_obj - 1e-4) @trap();
        if (rep.best_obj < rep.root_cut_obj - 1e-4) @trap();

        hasher.update(std.mem.asBytes(&q_opt));
        hasher.update(std.mem.asBytes(&q_root_lp));
        hasher.update(std.mem.asBytes(&q_root_cut));
        hasher.update(std.mem.asBytes(&rep.nodes_processed));
        hasher.update(std.mem.asBytes(&rep.cut_stats.gmi_generated));
        hasher.update(std.mem.asBytes(&rep.cut_stats.mir_generated));
        hasher.update(std.mem.asBytes(&rep.cut_stats.cover_generated));
        hasher.update(std.mem.asBytes(&rep.cut_stats.cuts_added));

        // Hash verified integer variable values directly
        for (0..prob.n_vars) |j| {
            if (prob.isIntegerVar(j)) {
                const iv: i32 = @intFromFloat(@round(rep.best_x[j]));
                hasher.update(std.mem.asBytes(&iv));
            }
        }
    }

    return hasher.final();
}
