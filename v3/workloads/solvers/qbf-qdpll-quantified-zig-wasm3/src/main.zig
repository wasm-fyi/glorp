const std = @import("std");
const types = @import("types.zig");
const qcdcl = @import("qcdcl.zig");
const verify = @import("verify.zig");
const instances = @import("instances.zig");

// Static deterministic linear-memory arenas, reset on every benchmark() call.
var g_suite_buf: [2 * 1024 * 1024]u8 = undefined;
var g_solver_buf: [8 * 1024 * 1024]u8 = undefined;

export fn benchmark() u64 {
    var suite_fba = std.heap.FixedBufferAllocator.init(&g_suite_buf);
    const suite_alloc = suite_fba.allocator();

    const suite = instances.buildBenchmarkSuite(suite_alloc) catch @trap();
    var hasher = std.hash.Wyhash.init(0x243f_6a88_85a3_08d3);

    var solver_fba = std.heap.FixedBufferAllocator.init(&g_solver_buf);

    for (suite, 0..) |*formula, idx| {
        solver_fba.reset();
        const alloc = solver_fba.allocator();

        const res = qcdcl.QcdclSolver.solve(alloc, formula) catch @trap();

        // Cross-check against analytically known truth value if provided
        if (formula.known_truth) |expected| {
            if (res.is_true != expected) @trap();
        }

        // Cross-check against independent exact minimax semantic oracle on verifiable instances
        if (formula.verify_exact and formula.num_vars <= 18) {
            const exact = verify.evalExact(alloc, formula) catch @trap();
            if (res.is_true != exact) @trap();
        }

        const record = [_]u64{
            @intCast(idx),
            @intFromBool(res.is_true),
            res.stats.decisions,
            res.stats.clause_props,
            res.stats.cube_props,
            res.stats.conflicts,
            res.stats.solutions,
            res.stats.learned_clauses,
            res.stats.learned_cubes,
            res.stats.qres_steps,
            res.stats.univ_reductions,
            res.stats.exist_reductions,
            res.stats.rrs_pruned_deps,
        };
        hasher.update(std.mem.sliceAsBytes(&record));
    }

    return hasher.final();
}
