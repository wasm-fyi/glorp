const std = @import("std");
const pred = @import("predicates.zig");
const delaunay = @import("delaunay.zig");

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;
var g_mesh: delaunay.DelaunayMesh = .{};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn hashMesh(h: *std.hash.Fnv1a_64, mesh: *const delaunay.DelaunayMesh) void {
    var count: u64 = 0;
    for (mesh.triangles.items) |tri| {
        if (!tri.alive) continue;
        count += 1;
        var buf: [48]u8 = undefined;
        std.mem.writeInt(u32, buf[0..4], tri.v[0], .little);
        std.mem.writeInt(u32, buf[4..8], tri.v[1], .little);
        std.mem.writeInt(u32, buf[8..12], tri.v[2], .little);
        std.mem.writeInt(u32, buf[12..16], 0, .little);
        std.mem.writeInt(u64, buf[16..24], @bitCast(tri.cc.cx), .little);
        std.mem.writeInt(u64, buf[24..32], @bitCast(tri.cc.cy), .little);
        std.mem.writeInt(u64, buf[32..40], @bitCast(tri.cc.r2), .little);
        std.mem.writeInt(u64, buf[40..48], count, .little);
        h.update(&buf);
    }
}

fn appendUniquePoint(pts: *std.ArrayListUnmanaged(pred.Point), alloc: std.mem.Allocator, ix: i64, iy: i64) !void {
    for (pts.items) |p| {
        if (p.ix == ix and p.iy == iy) return;
    }
    try pts.append(alloc, pred.Point.init(ix, iy));
}

fn verifyGoldenSquare(alloc: std.mem.Allocator) !bool {
    const pts = [_]pred.Point{
        pred.Point.init(0, 0),
        pred.Point.init(100, 0),
        pred.Point.init(100, 100),
        pred.Point.init(0, 100),
        pred.Point.init(50, 50),
        pred.Point.init(25, 60),
        pred.Point.init(75, 40),
    };
    try g_mesh.triangulate(alloc, &pts);
    return try g_mesh.verifyDelaunayAndEuler(alloc);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    if (!(verifyGoldenSquare(alloc) catch return 0xDEAD0001)) {
        return 0xDEAD0002;
    }

    var h = std.hash.Fnv1a_64.init();
    var rng: u64 = 0x426f777965725761;

    // Scene 1: Jittered 18x18 lattice (324 points)
    {
        fba.reset();
        var pts: std.ArrayListUnmanaged(pred.Point) = .empty;
        for (0..18) |gy| {
            for (0..18) |gx| {
                const jx: i64 = @intCast(splitmix64(&rng) % 79);
                const jy: i64 = @intCast(splitmix64(&rng) % 79);
                const px: i64 = @as(i64, @intCast(gx)) * 100 + jx - 900;
                const py: i64 = @as(i64, @intCast(gy)) * 100 + jy - 900;
                appendUniquePoint(&pts, alloc, px, py) catch return 0xDEAD0003;
            }
        }
        g_mesh.triangulate(alloc, pts.items) catch return 0xDEAD0004;
        if (!(g_mesh.verifyDelaunayAndEuler(alloc) catch return 0xDEAD0005)) {
            return 0xDEAD0006;
        }
        hashMesh(&h, &g_mesh);
    }

    // Scene 2: Phyllotaxis sunflower spiral (260 points)
    {
        fba.reset();
        var pts: std.ArrayListUnmanaged(pred.Point) = .empty;
        const golden_angle: f64 = 2.39996322972865332;
        for (0..260) |i| {
            const fi: f64 = @floatFromInt(i);
            const r: f64 = 180.0 * @sqrt(fi + 1.0);
            const theta: f64 = fi * golden_angle;
            const px: i64 = @intFromFloat(@round(r * std.math.cos(theta)));
            const py: i64 = @intFromFloat(@round(r * std.math.sin(theta)));
            appendUniquePoint(&pts, alloc, px, py) catch return 0xDEAD0007;
        }
        g_mesh.triangulate(alloc, pts.items) catch return 0xDEAD0008;
        if (!(g_mesh.verifyDelaunayAndEuler(alloc) catch return 0xDEAD0009)) {
            return 0xDEAD000A;
        }
        hashMesh(&h, &g_mesh);
    }

    // Scene 3: Multi-cluster point cloud (240 points)
    {
        fba.reset();
        var pts: std.ArrayListUnmanaged(pred.Point) = .empty;
        const centers_x = [_]i64{ -1200, 1100, -400, 1500 };
        const centers_y = [_]i64{ -900, -1100, 1300, 800 };
        for (0..240) |i| {
            const c = i & 3;
            const r1: i64 = @intCast(splitmix64(&rng) % 701);
            const r2: i64 = @intCast(splitmix64(&rng) % 701);
            const px = centers_x[c] + r1 - 350;
            const py = centers_y[c] + r2 - 350;
            appendUniquePoint(&pts, alloc, px, py) catch return 0xDEAD000B;
        }
        g_mesh.triangulate(alloc, pts.items) catch return 0xDEAD000C;
        if (!(g_mesh.verifyDelaunayAndEuler(alloc) catch return 0xDEAD000D)) {
            return 0xDEAD000E;
        }
        hashMesh(&h, &g_mesh);
    }

    return h.final();
}
