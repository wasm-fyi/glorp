const std = @import("std");
const graph_mod = @import("graph.zig");
const heap_mod = @import("heap.zig");

const INF: u64 = std.math.maxInt(u64) / 4;

var arena_buf: [2048 * 1024]u8 align(16) = undefined;

const SsspOut = struct {
    dist: []u64,
    pred: []i32,
    relaxations: u64,
};

fn runDijkstra4Ary(alloc: std.mem.Allocator, g: graph_mod.CsrGraph) !SsspOut {
    const dist = try alloc.alloc(u64, g.n);
    const pred = try alloc.alloc(i32, g.n);
    @memset(dist, INF);
    @memset(pred, -1);

    var heap = try heap_mod.Indexed4AryHeap.init(alloc, g.n);
    dist[g.source] = 0;
    heap.pushOrDecreaseKey(g.source, 0);

    var relaxations: u64 = 0;
    while (heap.popMin()) |top| {
        const u = top.v;
        const du = top.key;
        const begin = g.offsets[u];
        const end = g.offsets[u + 1];
        for (begin..end) |e| {
            const v = g.targets[e];
            const nd = du + g.weights[e];
            if (nd < dist[v]) {
                dist[v] = nd;
                pred[v] = @intCast(u);
                heap.pushOrDecreaseKey(v, nd);
                relaxations += 1;
            }
        }
    }
    return .{ .dist = dist, .pred = pred, .relaxations = relaxations };
}

fn runDijkstraFib(alloc: std.mem.Allocator, g: graph_mod.CsrGraph) !SsspOut {
    const dist = try alloc.alloc(u64, g.n);
    const pred = try alloc.alloc(i32, g.n);
    @memset(dist, INF);
    @memset(pred, -1);

    var heap = try heap_mod.FibHeap.init(alloc, g.n);
    dist[g.source] = 0;
    heap.pushOrDecreaseKey(g.source, 0);

    var relaxations: u64 = 0;
    while (heap.popMin()) |top| {
        const u = top.v;
        const du = top.key;
        const begin = g.offsets[u];
        const end = g.offsets[u + 1];
        for (begin..end) |e| {
            const v = g.targets[e];
            const nd = du + g.weights[e];
            if (nd < dist[v]) {
                dist[v] = nd;
                pred[v] = @intCast(u);
                heap.pushOrDecreaseKey(v, nd);
                relaxations += 1;
            }
        }
    }
    return .{ .dist = dist, .pred = pred, .relaxations = relaxations };
}

fn verifyOptimalityAndSimdHash(g: graph_mod.CsrGraph, out: SsspOut, hasher: *std.hash.Fnv1a_64) void {
    var reachable: u64 = 0;
    for (0..g.n) |u| {
        const du = out.dist[u];
        if (du < INF) {
            reachable += 1;
            for (g.offsets[u]..g.offsets[u + 1]) |e| {
                const v = g.targets[e];
                if (du + g.weights[e] < out.dist[v]) @trap();
            }
        }
    }

    // SIMD + FMA checksum over 4-lane distance residues (exercises simd128 + relaxed-simd)
    const V4f = @Vector(4, f32);
    var acc_f: V4f = @splat(1.0);
    const scale: V4f = .{ 0.0009765625, 0.001953125, 0.00390625, 0.0078125 };
    var i: usize = 0;
    while (i + 4 <= g.n) : (i += 4) {
        const d_vec: V4f = .{
            @floatFromInt(out.dist[i] & 0xFFFF),
            @floatFromInt(out.dist[i + 1] & 0xFFFF),
            @floatFromInt(out.dist[i + 2] & 0xFFFF),
            @floatFromInt(out.dist[i + 3] & 0xFFFF),
        };
        acc_f = @mulAdd(V4f, d_vec, scale, acc_f);
    }
    const lanes: [4]f32 = acc_f;
    for (lanes) |lv| {
        const bits: u32 = @bitCast(lv);
        var b4: [4]u8 = undefined;
        std.mem.writeInt(u32, &b4, bits, .little);
        hasher.update(&b4);
    }

    for (out.dist) |d| {
        var b8: [8]u8 = undefined;
        std.mem.writeInt(u64, &b8, d, .little);
        hasher.update(&b8);
    }
    for (out.pred) |p| {
        var b4: [4]u8 = undefined;
        std.mem.writeInt(i32, &b4, p, .little);
        hasher.update(&b4);
    }
    var r8: [8]u8 = undefined;
    std.mem.writeInt(u64, &r8, reachable ^ (out.relaxations << 16), .little);
    hasher.update(&r8);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();
    var hasher = std.hash.Fnv1a_64.init();

    const g1 = graph_mod.genRoadGridWithHighways(alloc, 32, 32, 0x1122334455667788) catch @trap();
    const res1_4 = runDijkstra4Ary(alloc, g1) catch @trap();
    const res1_fib = runDijkstraFib(alloc, g1) catch @trap();
    for (0..g1.n) |v| {
        if (res1_4.dist[v] != res1_fib.dist[v]) @trap();
    }
    verifyOptimalityAndSimdHash(g1, res1_4, &hasher);

    const g2 = graph_mod.genSparseRoadNetwork(alloc, 1600, 6, 0x99aabbccddeeff00) catch @trap();
    const res2 = runDijkstra4Ary(alloc, g2) catch @trap();
    verifyOptimalityAndSimdHash(g2, res2, &hasher);

    const g3 = graph_mod.genRoadGridWithHighways(alloc, 44, 44, 0xdeadbeef12345678) catch @trap();
    const res3 = runDijkstra4Ary(alloc, g3) catch @trap();
    verifyOptimalityAndSimdHash(g3, res3, &hasher);

    return hasher.final();
}
