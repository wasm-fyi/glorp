const std = @import("std");
const m = @import("math3d.zig");
const poly = @import("polyhedron.zig");
const suth = @import("sutherland.zig");
const red = @import("reducer.zig");

var g_arena_buf: [512 * 1024]u8 = undefined;

inline fn fnv1aU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn f32Bits(x: f32) u32 {
    return @bitCast(x);
}

inline fn satQuantize(x: f32, scale: f32) i32 {
    const scaled = std.math.clamp(x * scale, -1_000_000.0, 1_000_000.0);
    return @intFromFloat(scaled);
}

fn lcgNext(s: *u32) u32 {
    s.* = s.* *% 1664525 +% 1013904223;
    return s.*;
}

fn lcgFloat(s: *u32, lo: f32, hi: f32) f32 {
    const r = lcgNext(s) >> 8;
    const t = @as(f32, @floatFromInt(r)) * (1.0 / 16777216.0);
    return lo + (hi - lo) * t;
}

fn verifyUnitBoxInvariant() bool {
    const xf_a: m.Transform = .{
        .pos = m.vec3(0.0, 0.0, 0.0),
        .rot = m.Quat.fromAxisAngle(m.vec3(0, 1, 0), 0.0),
    };
    const xf_b: m.Transform = .{
        .pos = m.vec3(0.0, 0.96, 0.0),
        .rot = m.Quat.fromAxisAngle(m.vec3(0, 1, 0), 0.78539816), // 45 deg rotated box -> 8-vert octagon intersection!
    };
    const box_a = poly.ConvexPolyhedron.makeBox(0.5, 0.5, 0.5, xf_a);
    const box_b = poly.ConvexPolyhedron.makeBox(0.5, 0.5, 0.5, xf_b);
    const clip = suth.computeClippedContacts(&box_a, &box_b);
    if (!clip.hit or clip.point_count < 6) return false;
    const manifold = red.reduceManifold4(&clip);
    return manifold.count == 4 and manifold.area > 0.35;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const allocator = fba.allocator();

    if (!verifyUnitBoxInvariant()) return 0xDEAD0001;

    const PAIR_COUNT: usize = 220;
    const polys_a = allocator.alloc(poly.ConvexPolyhedron, PAIR_COUNT) catch return 0xDEAD0002;
    const polys_b = allocator.alloc(poly.ConvexPolyhedron, PAIR_COUNT) catch return 0xDEAD0003;

    var rng: u32 = 0xC1195074;
    for (0..PAIR_COUNT) |i| {
        const xf_a: m.Transform = .{
            .pos = m.vec3(lcgFloat(&rng, -0.2, 0.2), 0.0, lcgFloat(&rng, -0.2, 0.2)),
            .rot = m.Quat.fromAxisAngle(
                m.vec3(lcgFloat(&rng, -1.0, 1.0), 1.0, lcgFloat(&rng, -1.0, 1.0)),
                lcgFloat(&rng, -0.35, 0.35),
            ),
        };
        const xf_b: m.Transform = .{
            .pos = m.vec3(lcgFloat(&rng, -0.35, 0.35), lcgFloat(&rng, 0.78, 1.01), lcgFloat(&rng, -0.35, 0.35)),
            .rot = m.Quat.fromAxisAngle(
                m.vec3(lcgFloat(&rng, -0.4, 0.4), 1.0, lcgFloat(&rng, -0.4, 0.4)),
                lcgFloat(&rng, -1.5, 1.5),
            ),
        };

        const kind = i % 3;
        if (kind == 0) {
            polys_a[i] = poly.ConvexPolyhedron.makeBox(0.6, 0.5, 0.6, xf_a);
            polys_b[i] = poly.ConvexPolyhedron.makeBox(0.55, 0.5, 0.55, xf_b);
        } else if (kind == 1) {
            polys_a[i] = poly.ConvexPolyhedron.makeOctagonalPrism(0.7, 0.7, 0.5, xf_a);
            polys_b[i] = poly.ConvexPolyhedron.makeBox(0.65, 0.5, 0.65, xf_b);
        } else {
            polys_a[i] = poly.ConvexPolyhedron.makeOctagonalPrism(0.75, 0.65, 0.5, xf_a);
            polys_b[i] = poly.ConvexPolyhedron.makeFrustumWedge(0.65, 0.65, 0.4, 0.4, 0.5, xf_b);
        }
    }

    var h: u64 = 14695981039346656037;
    var hit_count: u64 = 0;
    var total_pts: u64 = 0;

    for (0..PAIR_COUNT) |i| {
        const clip = suth.computeClippedContacts(&polys_a[i], &polys_b[i]);
        const manifold = red.reduceManifold4(&clip);
        if (manifold.count > 0) {
            hit_count += 1;
            total_pts += manifold.count;
            h = fnv1aU64(h, manifold.count);
            h = fnv1aU64(h, @bitCast(@as(i64, satQuantize(manifold.area, 10000.0))));
            h = fnv1aU64(h, f32Bits(manifold.normal[0]));
            h = fnv1aU64(h, f32Bits(manifold.normal[1]));
            for (0..manifold.count) |k| {
                const pt = manifold.pts[k];
                h = fnv1aU64(h, @bitCast(@as(i64, satQuantize(pt.point[0], 1000.0))));
                h = fnv1aU64(h, @bitCast(@as(i64, satQuantize(pt.point[2], 1000.0))));
                h = fnv1aU64(h, @bitCast(@as(i64, satQuantize(pt.depth, 10000.0))));
            }
        }
    }

    h = fnv1aU64(h, hit_count);
    h = fnv1aU64(h, total_pts);
    return h;
}
