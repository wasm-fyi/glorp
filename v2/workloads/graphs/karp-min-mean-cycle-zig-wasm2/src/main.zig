const std = @import("std");
const graph = @import("graph.zig");
const karp = @import("karp.zig");

var g_graph: graph.Graph = undefined;
var g_ws: karp.KarpWorkspace = undefined;

fn mix64(h_in: u64, v: u64) u64 {
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], h_in, .little);
    std.mem.writeInt(u64, buf[8..16], v, .little);
    return std.hash.Fnv1a_64.hash(&buf);
}

export fn benchmark() u64 {
    var digest: u64 = 0xcbf29ce484222325;

    // 1. Exact known planted cycle (-7/3)
    graph.buildKnownPlantedGraph(&g_graph);
    const r0 = karp.runKarpMinMeanCycle(&g_graph, &g_ws);
    if (!r0.has_cycle or !r0.certified or r0.min_mean.num != -7 or r0.min_mean.den != 3) {
        return 0xDEAD0001;
    }
    digest = mix64(digest, @bitCast(r0.min_mean.num));
    digest = mix64(digest, @bitCast(r0.min_mean.den));

    // 2. Multi-SCC weighted graphs across 4 configurations
    const configs = [_]struct { n: usize, sccs: usize, seed: u64 }{
        .{ .n = 64, .sccs = 4, .seed = 0x1F2E3D4C5A6B7C8D },
        .{ .n = 96, .sccs = 6, .seed = 0xCAFEBABE13370001 },
        .{ .n = 112, .sccs = 4, .seed = 0x9E3779B97F4A7C15 },
        .{ .n = 128, .sccs = 8, .seed = 0xA5A5F00D55667788 },
    };

    for (configs) |cfg| {
        graph.buildMultiSccWeightedGraph(&g_graph, cfg.n, cfg.sccs, cfg.seed);
        const r = karp.runKarpMinMeanCycle(&g_graph, &g_ws);
        if (!r.has_cycle or !r.certified) {
            return 0xDEAD0002;
        }
        digest = mix64(digest, r.scc_count);
        digest = mix64(digest, r.cyclic_sccs);
        digest = mix64(digest, @bitCast(r.min_mean.num));
        digest = mix64(digest, @bitCast(r.min_mean.den));
    }

    return digest;
}
