const std = @import("std");
const csr = @import("csr.zig");
const pr = @import("pagerank.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn hashU32(h: *std.hash.XxHash64, v: u32) void {
    h.update(std.mem.asBytes(&v));
}

fn hashF64Quant(h: *std.hash.XxHash64, v: f64, scale: f64) void {
    const q: u64 = @intFromFloat(v * scale);
    h.update(std.mem.asBytes(&q));
}

fn verifyClosedFormChain(alloc: std.mem.Allocator) !bool {
    // 4-node directed graph with 1 dangling sink: 0->1, 1->2, 2->0, 2->3 (node 3 is dangling)
    const edges = [_]csr.Edge{
        .{ .u = 0, .v = 1 },
        .{ .u = 1, .v = 2 },
        .{ .u = 2, .v = 0 },
        .{ .u = 2, .v = 3 },
    };
    const g = try csr.CsrGraph.build(alloc, 4, &edges);
    if (g.dangling_nodes.len != 1 or g.dangling_nodes[0] != 3) return false;

    const res = try pr.computePageRank(alloc, &g, 0.85, 1e-12, 256);
    if (!res.verified) return false;

    // Verify stationary eigenvector equation: r = alpha * P^T r + ((1-alpha) + alpha*r[3])/4
    const base = (0.15 + 0.85 * res.ranks[3]) * 0.25;
    const e0 = base + 0.85 * (0.5 * res.ranks[2]);
    const e1 = base + 0.85 * res.ranks[0];
    const e2 = base + 0.85 * res.ranks[1];
    const e3 = base + 0.85 * (0.5 * res.ranks[2]);

    if (@abs(res.ranks[0] - e0) > 1e-9) return false;
    if (@abs(res.ranks[1] - e1) > 1e-9) return false;
    if (@abs(res.ranks[2] - e2) > 1e-9) return false;
    if (@abs(res.ranks[3] - e3) > 1e-9) return false;
    return true;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    const kat_ok = verifyClosedFormChain(alloc) catch return 0xDEAD_5001;
    if (!kat_ok) return 0xDEAD_5002;

    var hasher = std.hash.XxHash64.init(0x5041474552414E4B);

    const configs = [_]struct { n: u32, avg_deg: u32, dangling_pct: u32, seed: u64 }{
        .{ .n = 512, .avg_deg = 6, .dangling_pct = 15, .seed = 0x1111_2222_3333_4444 },
        .{ .n = 1024, .avg_deg = 8, .dangling_pct = 20, .seed = 0x5555_6666_7777_8888 },
        .{ .n = 1536, .avg_deg = 7, .dangling_pct = 25, .seed = 0x9999_AAAA_BBBB_CCCC },
        .{ .n = 2048, .avg_deg = 6, .dangling_pct = 10, .seed = 0xDDDD_EEEE_FFFF_0001 },
    };

    for (configs, 0..) |cfg, idx| {
        const g = csr.generateWebGraph(alloc, cfg.n, cfg.avg_deg, cfg.dangling_pct, cfg.seed) catch {
            return 0xDEAD_5100 | @as(u64, idx);
        };
        const res = pr.computePageRank(alloc, &g, 0.85, 1e-9, 256) catch {
            return 0xDEAD_5200 | @as(u64, idx);
        };
        if (!res.verified) {
            return 0xDEAD_5300 | @as(u64, idx);
        }

        hashU32(&hasher, g.n);
        hashU32(&hasher, g.m);
        hashU32(&hasher, @intCast(g.dangling_nodes.len));
        hashU32(&hasher, res.iterations);
        hashF64Quant(&hasher, res.dangling_mass, 1_000_000_000.0);
        hashF64Quant(&hasher, res.mass_sum, 1_000_000_000.0);

        pr.topKHashes(alloc, res.ranks, 24, &hasher) catch {
            return 0xDEAD_5400 | @as(u64, idx);
        };
    }

    return hasher.final();
}
