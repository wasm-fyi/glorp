const std = @import("std");
const clip2d = @import("clip2d.zig");
const clip3d = @import("clip3d.zig");

inline fn hashU64(h: *std.hash.Fnv1a_64, v: u64) void {
    h.update(std.mem.asBytes(&v));
}

inline fn quantizeCoord(x: f64) i64 {
    return @intFromFloat(@round(x * 1_000_000.0));
}

inline fn nextSigned(rng: *std.Random.SplitMix64, span: i64) f64 {
    const raw = rng.next();
    const s: i64 = @intCast(raw % @as(u64, @intCast(span * 2 + 1)));
    return @as(f64, @floatFromInt(s - span)) * 0.25;
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var rng = std.Random.SplitMix64.init(0x4C49414E_47424152);

    const boxes2 = [_]clip2d.Aabb2{
        .{ .xmin = -100.0, .ymin = -100.0, .xmax = 100.0, .ymax = 100.0 },
        .{ .xmin = -32.5, .ymin = -48.0, .xmax = 64.5, .ymax = 27.5 },
        .{ .xmin = 0.0, .ymin = 0.0, .xmax = 256.0, .ymax = 128.0 },
        .{ .xmin = -210.0, .ymin = 15.0, .xmax = -15.0, .ymax = 185.0 },
    };

    var accepted2: u64 = 0;
    var clipped_partial2: u64 = 0;
    for (boxes2, 0..) |box, bi| {
        for (0..1024) |i| {
            var seg: clip2d.Seg2 = undefined;
            if ((i & 15) == 0) {
                // Axis-aligned horizontal/vertical boundary & straddling cases
                if ((i & 16) == 0) {
                    const y = if ((i & 32) == 0) box.ymin else nextSigned(&rng, 600);
                    seg = .{ .x0 = nextSigned(&rng, 800), .y0 = y, .x1 = nextSigned(&rng, 800), .y1 = y };
                } else {
                    const x = if ((i & 32) == 0) box.xmax else nextSigned(&rng, 600);
                    seg = .{ .x0 = x, .y0 = nextSigned(&rng, 800), .x1 = x, .y1 = nextSigned(&rng, 800) };
                }
            } else {
                seg = .{
                    .x0 = nextSigned(&rng, 800),
                    .y0 = nextSigned(&rng, 800),
                    .x1 = nextSigned(&rng, 800),
                    .y1 = nextSigned(&rng, 800),
                };
            }
            const res = clip2d.clipSegment2D(box, seg);
            if (!clip2d.verifyClipped2D(box, res)) return 0xDEAD2000 +% @as(u64, bi);
            if (res.accepted) {
                accepted2 += 1;
                if (res.t0 > 0.0 or res.t1 < 1.0) clipped_partial2 += 1;
                hashU64(&hasher, @bitCast(quantizeCoord(res.x0)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.y0)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.x1)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.y1)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.t1 - res.t0)));
            }
        }
    }
    hashU64(&hasher, accepted2);
    hashU64(&hasher, clipped_partial2);

    const boxes3 = [_]clip3d.Aabb3{
        .{ .xmin = -80.0, .ymin = -80.0, .zmin = -80.0, .xmax = 80.0, .ymax = 80.0, .zmax = 80.0 },
        .{ .xmin = -120.0, .ymin = -24.0, .zmin = 10.0, .xmax = 40.0, .ymax = 96.0, .zmax = 170.0 },
        .{ .xmin = 0.0, .ymin = 0.0, .zmin = 0.0, .xmax = 128.0, .ymax = 128.0, .zmax = 128.0 },
        .{ .xmin = -45.5, .ymin = -90.25, .zmin = -110.0, .xmax = 75.5, .ymax = 30.75, .zmax = 50.0 },
    };

    var accepted3: u64 = 0;
    var clipped_partial3: u64 = 0;
    for (boxes3, 0..) |box, bi| {
        for (0..1024) |i| {
            var seg: clip3d.Seg3 = undefined;
            if ((i & 31) == 0) {
                // Parallel to Z axis or grazing X-Y face
                const x = if ((i & 64) == 0) box.xmin else nextSigned(&rng, 500);
                const y = nextSigned(&rng, 500);
                seg = .{ .x0 = x, .y0 = y, .z0 = nextSigned(&rng, 700), .x1 = x, .y1 = y, .z1 = nextSigned(&rng, 700) };
            } else {
                seg = .{
                    .x0 = nextSigned(&rng, 600),
                    .y0 = nextSigned(&rng, 600),
                    .z0 = nextSigned(&rng, 600),
                    .x1 = nextSigned(&rng, 600),
                    .y1 = nextSigned(&rng, 600),
                    .z1 = nextSigned(&rng, 600),
                };
            }
            const res = clip3d.clipSegment3D(box, seg);
            if (!clip3d.verifyClipped3D(box, res)) return 0xDEAD3000 +% @as(u64, bi);
            if (res.accepted) {
                accepted3 += 1;
                if (res.t0 > 0.0 or res.t1 < 1.0) clipped_partial3 += 1;
                hashU64(&hasher, @bitCast(quantizeCoord(res.x0)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.y0)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.z0)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.x1)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.y1)));
                hashU64(&hasher, @bitCast(quantizeCoord(res.z1)));
            }
        }
    }
    hashU64(&hasher, accepted3);
    hashU64(&hasher, clipped_partial3);

    return hasher.final();
}
