const std = @import("std");
const graph = @import("graph.zig");
const bcc = @import("biconnected.zig");

var g_heap_buf: [4 * 1024 * 1024]u8 = undefined;

fn bfsDisconnectedWithout(alloc: std.mem.Allocator, g: *const graph.Graph, u: u32, v: u32, banned: u32) !bool {
    if (u == banned or v == banned) return true;
    const vis = try alloc.alloc(bool, g.n);
    @memset(vis, false);
    const q = try alloc.alloc(u32, g.n);
    var qh: usize = 0;
    var qt: usize = 0;
    vis[u] = true;
    q[qt] = u;
    qt += 1;
    while (qh < qt) {
        const cur = q[qh];
        qh += 1;
        if (cur == v) return false;
        for (g.neighbors(cur)) |adj| {
            if (adj.to != banned and !vis[adj.to]) {
                vis[adj.to] = true;
                q[qt] = adj.to;
                qt += 1;
            }
        }
    }
    return true;
}

fn runKnownAnswerTests(alloc: std.mem.Allocator) !bool {
    // Barbell of two triangles (0-1-2) and (3-4-5) joined by bridge (2-3)
    const edges = [_]graph.Edge{
        .{ .u = 0, .v = 1 },
        .{ .u = 1, .v = 2 },
        .{ .u = 2, .v = 0 },
        .{ .u = 2, .v = 3 },
        .{ .u = 3, .v = 4 },
        .{ .u = 4, .v = 5 },
        .{ .u = 5, .v = 3 },
    };
    const g = try graph.Graph.build(alloc, 6, &edges);
    const tree = try bcc.BlockCutAndBridgeTree.build(alloc, &g);

    if (tree.num_blocks != 3) return false;
    if (tree.num_bridges != 1) return false;
    if (tree.num_cut_vertices != 2) return false;
    if (!tree.is_cut[2] or !tree.is_cut[3]) return false;
    if (tree.is_cut[0] or tree.is_cut[5]) return false;
    if (tree.bridgesBetween(0, 5) != 1) return false;
    if (tree.bridgesBetween(0, 1) != 0) return false;
    if (!tree.isCutOnPath(0, 5, 2) or !tree.isCutOnPath(0, 5, 3)) return false;
    if (tree.isCutOnPath(0, 1, 2)) return false;

    // Parallel-edge robustness test: 2-edge cycle should NOT produce a bridge!
    const par_edges = [_]graph.Edge{
        .{ .u = 0, .v = 1 },
        .{ .u = 0, .v = 1 },
        .{ .u = 1, .v = 2 },
    };
    const g_par = try graph.Graph.build(alloc, 3, &par_edges);
    const t_par = try bcc.BlockCutAndBridgeTree.build(alloc, &g_par);
    if (t_par.num_bridges != 1 or t_par.bridgesBetween(0, 1) != 0 or t_par.bridgesBetween(0, 2) != 1) {
        return false;
    }
    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    if (!(runKnownAnswerTests(alloc) catch return 0xDEAD_0001)) {
        return 0xDEAD_0002;
    }

    var hasher = std.hash.XxHash64.init(0x9E37_79B9_7F4A_7C15);

    const cluster_counts = [_]u32{ 8, 16, 32, 48, 64, 80 };
    const cluster_sizes = [_]u32{ 6, 7, 8, 7, 8, 7 };

    for (cluster_counts, cluster_sizes, 0..) |nc, cs, tc| {
        fba.reset();
        const seed: u64 = 0xCAFE_BABE_1234_5678 ^ (@as(u64, tc) *% 0xBF58_476D_1CE4_E5B9);
        const g = graph.generateClusteredBiconnectedGraph(alloc, nc, cs, seed) catch return 0xDEAD_0010;
        const tree = bcc.BlockCutAndBridgeTree.build(alloc, &g) catch return 0xDEAD_0011;

        hasher.update(std.mem.asBytes(&tree.num_blocks));
        hasher.update(std.mem.asBytes(&tree.num_cut_vertices));
        hasher.update(std.mem.asBytes(&tree.num_bridges));
        hasher.update(std.mem.asBytes(&tree.num_2ecc));

        var rng = seed ^ 0x1122_3344_5566_7788;
        const num_queries: usize = 320;
        for (0..num_queries) |qi| {
            const u: u32 = @intCast(graph.splitmix64(&rng) % g.n);
            const v: u32 = @intCast(graph.splitmix64(&rng) % g.n);
            const x: u32 = @intCast(graph.splitmix64(&rng) % g.n);

            const b_cnt = tree.bridgesBetween(u, v);
            const c_cnt = tree.countCutVerticesOnPath(u, v);
            const on_path = tree.isCutOnPath(u, v, x);

            // Cross-check first 12 queries on smallest graph against brute-force BFS removal
            if (tc == 0 and qi < 12) {
                const brute_disc = bfsDisconnectedWithout(alloc, &g, u, v, x) catch return 0xDEAD_0012;
                if (on_path != brute_disc) return 0xDEAD_0013;
            }

            const on_u8: u8 = if (on_path) 1 else 0;
            hasher.update(std.mem.asBytes(&b_cnt));
            hasher.update(std.mem.asBytes(&c_cnt));
            hasher.update(&[_]u8{on_u8});
        }
    }

    return hasher.final();
}
