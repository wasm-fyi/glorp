const std = @import("std");
const hld = @import("hld.zig");
const corpus = @import("corpus.zig");

// Static 4 MiB arena in wasm64 linear memory, reset every benchmark() call for idempotence.
var arena_buf: [4096 * 1024]u8 align(16) = undefined;

fn mixU64(hasher: *std.hash.Fnv1a_64, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    hasher.update(&bytes);
}

// SIMD128 edge-weight vector summary so vector units process edge streams cleanly
fn simdEdgeSummary(edges: []const hld.Edge) u64 {
    const Vec4 = @Vector(4, i32);
    var acc: Vec4 = .{ 0, 0, 0, 0 };
    var i: usize = 0;
    while (i + 4 <= edges.len) : (i += 4) {
        const vw: Vec4 = .{
            @truncate(edges[i].w),
            @truncate(edges[i + 1].w),
            @truncate(edges[i + 2].w),
            @truncate(edges[i + 3].w),
        };
        const vu: Vec4 = .{
            @bitCast(edges[i].u),
            @bitCast(edges[i + 1].u),
            @bitCast(edges[i + 2].u),
            @bitCast(edges[i + 3].u),
        };
        acc = acc +% (vw ^ vu);
    }
    var sum: u64 = @as(u32, @bitCast(acc[0])) ^
        (@as(u64, @as(u32, @bitCast(acc[1]))) << 16) ^
        (@as(u64, @as(u32, @bitCast(acc[2]))) << 32) ^
        (@as(u64, @as(u32, @bitCast(acc[3]))) << 48);
    while (i < edges.len) : (i += 1) {
        sum ^= @as(u64, @bitCast(edges[i].w)) +% edges[i].u;
    }
    return sum;
}

fn runAll(alloc: std.mem.Allocator) !u64 {
    var hasher = std.hash.Fnv1a_64.init();
    const instances = [_]corpus.Instance{
        try corpus.makeGridWithTies(alloc, "grid_audit_8x8", 8, 8, 0x1122334455667788),
        try corpus.makeGridWithTies(alloc, "grid_18x18", 18, 18, 0x99aabbccddeeff00),
        try corpus.makeDenseClustered(alloc, "cluster_audit_6x12", 6, 12, 0xdeadbeefcafebabe),
        try corpus.makeDenseClustered(alloc, "cluster_10x24", 10, 24, 0x0123456789abcdef),
        try corpus.makeScaleFree(alloc, "scalefree_360", 360, 6, 0x5555aaaa3333cccc),
    };

    for (instances) |inst| {
        hasher.update(inst.name);
        mixU64(&hasher, simdEdgeSummary(inst.edges));
        const res = try hld.solveMstAndSecondBest(alloc, inst.n, inst.edges);
        if (!res.audit_ok) return error.MstAuditFailed;

        mixU64(&hasher, @bitCast(res.mst_weight));
        mixU64(&hasher, @bitCast(res.second_best_non_strict));
        mixU64(&hasher, @bitCast(res.second_best_strict));
        mixU64(&hasher, res.tree_edges);
        mixU64(&hasher, res.meld_ops);
        mixU64(&hasher, res.decrease_ops);
        mixU64(&hasher, res.hld_queries);
        mixU64(&hasher, @bitCast(res.kruskal_mst_weight));
    }

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    return runAll(fba.allocator()) catch 0xbad00000deadbeef;
}
