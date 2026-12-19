const std = @import("std");
const net = @import("network.zig");
const hlpp = @import("hlpp.zig");
const gen = @import("generators.zig");
const audit = @import("verify_cut.zig");

// Static 3.5 MiB arena in wasm64 linear memory, reset on every benchmark() call for 100% idempotence.
var arena_buf: [3584 * 1024]u8 align(16) = undefined;

fn mixU64(hasher: *std.hash.Fnv1a_64, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    hasher.update(&bytes);
}

fn runInstance(
    alloc: std.mem.Allocator,
    spec: gen.InstanceSpec,
    hasher: *std.hash.Fnv1a_64,
) !void {
    hasher.update(spec.name);

    var graph = try net.FlowNetwork.build(alloc, spec.n, spec.source, spec.sink, spec.edges);
    var solver = try hlpp.HlppSolver.init(alloc, &graph);
    const stats = solver.solve();
    const report = try audit.auditFlowAndCut(alloc, &graph, stats.max_flow);

    // Every mathematical invariant must hold strictly!
    if (!report.valid_conservation or !report.valid_bounds or !report.valid_min_cut) {
        return error.FlowInvariantViolated;
    }

    mixU64(hasher, @bitCast(stats.max_flow));
    mixU64(hasher, @bitCast(report.cut_capacity));
    mixU64(hasher, report.source_side_count);
    mixU64(hasher, report.sink_side_count);
    mixU64(hasher, report.saturated_edges);
    mixU64(hasher, report.decomposed_paths);
    mixU64(hasher, @bitCast(report.decomposed_flow));
    mixU64(hasher, report.simd_energy_q);
    mixU64(hasher, report.cut_hash);
    mixU64(hasher, stats.gap_events);
    mixU64(hasher, stats.global_bfs_runs);
    mixU64(hasher, stats.phase1_pushes);
    mixU64(hasher, stats.phase2_pushes);
    mixU64(hasher, @bitCast(graph.totalCapacity()));

    // Parametric sensitivity test: double capacity on cut-crossing edges in-place on a cloned residual network
    // for the first smaller instances to exercise incremental re-solving from scratch.
    if (spec.n <= 186) {
        const boosted = try alloc.alloc(net.RawEdge, spec.edges.len);
        for (spec.edges, 0..) |e, i| {
            boosted[i] = .{
                .from = e.from,
                .to = e.to,
                .cap = if ((i & 3) == 0) e.cap + (e.cap >> 1) + 1 else e.cap,
            };
        }
        var g2 = try net.FlowNetwork.build(alloc, spec.n, spec.source, spec.sink, boosted);
        var s2 = try hlpp.HlppSolver.init(alloc, &g2);
        const st2 = s2.solve();
        const r2 = try audit.auditFlowAndCut(alloc, &g2, st2.max_flow);
        if (!r2.valid_conservation or !r2.valid_bounds or !r2.valid_min_cut or st2.max_flow < stats.max_flow) {
            return error.SensitivityInvariantViolated;
        }
        mixU64(hasher, @bitCast(st2.max_flow));
        mixU64(hasher, r2.cut_hash);
        mixU64(hasher, r2.simd_energy_q);
    }
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);

    const generators = [_]*const fn (std.mem.Allocator) anyerror!gen.InstanceSpec{
        &gen.genDenseBottleneck,
        &gen.genLayeredWashington,
        &gen.genBipartiteAssignment,
        &gen.genGridSegmentation,
        &gen.genRmfgenFrames,
        &gen.genCompleteExpander,
        &gen.genAkHardGadget,
    };

    for (generators) |gen_fn| {
        fba.reset();
        const alloc = fba.allocator();
        const spec = gen_fn(alloc) catch unreachable;
        runInstance(alloc, spec, &hasher) catch unreachable;
    }

    return hasher.final();
}
