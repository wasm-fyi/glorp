const std = @import("std");
const geom = @import("geom.zig");
const stroke = @import("stroke.zig");
const Vec2 = geom.Vec2;

var g_heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn hashF64(h: *std.hash.XxHash64, v: f64) void {
    // Quantize to 1e-6 precision to remain immune to tiny ULP drift while catching geometry errors
    const q: i64 = @intFromFloat(@round(v * 1048576.0));
    h.update(std.mem.asBytes(&q));
}

fn hashVec2(h: *std.hash.XxHash64, p: Vec2) void {
    hashF64(h, p.x);
    hashF64(h, p.y);
}

fn runKnownAnswerTests(alloc: std.mem.Allocator) !bool {
    // 1. Horizontal segment [0,0] -> [100,0] with width 10 and square cap:
    //    length becomes 100 + 10 = 110, width = 10 => |area| = 1100.
    const seg = [_]Vec2{ Vec2.init(0, 0), Vec2.init(100, 0) };
    const r_sq = try stroke.expandStroke(alloc, &seg, .{
        .width = 10.0,
        .cap = .square,
        .join = .miter,
        .closed = false,
    });
    const area_sq = @abs(geom.signedArea(r_sq.outline.items));
    if (@abs(area_sq - 1100.0) > 1e-3) return false;

    // 2. Closed 100x100 square with width 20 and miter_limit 4.0:
    //    Outer loop is 120x120 (area 14400), inner loop is 80x80 (area 6400).
    //    Since left & right loops are concatenated in opposite windings,
    //    Wait: left is CCW/CW? Square [0,0]->[100,0]->[100,100]->[0,100] is CCW.
    //    Left is inner (80x80), right is outer (120x120).
    const sq = [_]Vec2{
        Vec2.init(0, 0),
        Vec2.init(100, 0),
        Vec2.init(100, 100),
        Vec2.init(0, 100),
    };
    const r_box = try stroke.expandStroke(alloc, &sq, .{
        .width = 20.0,
        .miter_limit = 4.0,
        .join = .miter,
        .closed = true,
    });
    const inner_area = @abs(geom.signedArea(r_box.left.items));
    const outer_area = @abs(geom.signedArea(r_box.right.items));
    if (@abs(inner_area - 6400.0) > 1e-3) return false;
    if (@abs(outer_area - 14400.0) > 1e-3) return false;
    if (r_box.miter_count != 4 or r_box.bevel_fallback_count != 0) return false;

    // 3. Sharp 10-degree spike triggering miter limit fallback:
    //    half-angle = 5 deg -> 1/sin(5 deg) ~= 11.4737 > miter_limit 4.0.
    const rad = 10.0 * std.math.pi / 180.0;
    const spike = [_]Vec2{
        Vec2.init(0, 0),
        Vec2.init(100, 0),
        Vec2.init(100.0 - 100.0 * @cos(rad), 100.0 * @sin(rad)),
    };
    const r_bevel = try stroke.expandStroke(alloc, &spike, .{
        .width = 12.0,
        .miter_limit = 4.0,
        .join = .miter,
        .closed = false,
    });
    if (r_bevel.bevel_fallback_count != 1) return false;

    const r_miter_ok = try stroke.expandStroke(alloc, &spike, .{
        .width = 12.0,
        .miter_limit = 16.0,
        .join = .miter,
        .closed = false,
    });
    if (r_miter_ok.miter_count != 1 or r_miter_ok.bevel_fallback_count != 0) return false;

    return true;
}

fn generateCorpus(alloc: std.mem.Allocator, idx: usize) ![]Vec2 {
    var pts: std.ArrayListUnmanaged(Vec2) = .empty;
    switch (idx % 6) {
        0 => {
            // Sharp variable-angle zigzag with duplicate degenerate vertex
            var x: f64 = 0.0;
            for (0..36) |i| {
                const fi: f64 = @floatFromInt(i);
                const y = if (i % 2 == 0) 0.0 else 40.0 + 18.0 * @sin(fi * 0.7);
                try pts.append(alloc, Vec2.init(x, y));
                if (i == 11) try pts.append(alloc, Vec2.init(x, y)); // duplicate
                x += 8.0 + 22.0 * @abs(@cos(fi * 0.9));
            }
        },
        1 => {
            // Archimedean spiral polyline
            for (0..64) |i| {
                const t: f64 = @floatFromInt(i);
                const theta = t * 0.35;
                const r = 12.0 + 3.2 * t;
                try pts.append(alloc, Vec2.init(r * @cos(theta), r * @sin(theta)));
            }
        },
        2 => {
            // 11-pointed star polygon (sharp acute & obtuse alternating turns)
            const n_pts: usize = 22;
            for (0..n_pts) |i| {
                const ang = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n_pts));
                const r: f64 = if (i % 2 == 0) 140.0 else 32.0;
                try pts.append(alloc, Vec2.init(r * @cos(ang), r * @sin(ang)));
            }
        },
        3 => {
            // Stepped rectangular staircase / Manhattan routing
            var x: f64 = 0.0;
            var y: f64 = 0.0;
            for (0..28) |i| {
                try pts.append(alloc, Vec2.init(x, y));
                if (i % 2 == 0) {
                    x += 25.0 + @as(f64, @floatFromInt((i * 7) % 19));
                } else {
                    const dir: f64 = if ((i / 2) % 2 == 0) 1.0 else -1.0;
                    y += dir * (18.0 + @as(f64, @floatFromInt((i * 11) % 23)));
                }
            }
        },
        4 => {
            // Damped Lissajous figure
            for (0..72) |i| {
                const t: f64 = @as(f64, @floatFromInt(i)) * 0.14;
                const decay = @exp(-0.012 * @as(f64, @floatFromInt(i)));
                try pts.append(alloc, Vec2.init(
                    160.0 * decay * @sin(3.0 * t + 0.4),
                    120.0 * decay * @sin(4.0 * t),
                ));
            }
        },
        else => {
            // Irregular convex-concave polygon with near-collinear stretches
            for (0..30) |i| {
                const ang = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / 30.0;
                const r = 90.0 + 35.0 * @cos(3.0 * ang) + 15.0 * @sin(5.0 * ang);
                try pts.append(alloc, Vec2.init(r * @cos(ang), r * @sin(ang)));
            }
        },
    }
    return pts.items;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const root_alloc = fba.allocator();

    if (!(runKnownAnswerTests(root_alloc) catch return 0xDEAD_0001)) {
        return 0xDEAD_0002;
    }

    var hasher = std.hash.XxHash64.init(0x5A17_0FF5_E700_0001);

    const caps = [_]stroke.CapStyle{ .butt, .round, .square };
    const joins = [_]stroke.JoinStyle{ .miter, .bevel, .round };
    const widths = [_]f64{ 4.5, 11.0, 24.0 };
    const limits = [_]f64{ 1.8, 4.0, 10.0 };

    // Use a separate scratch buffer slice for each stroke run to keep peak memory tiny
    var scratch_buf: [512 * 1024]u8 = undefined;

    for (0..18) |case_idx| {
        var scratch_fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
        const alloc = scratch_fba.allocator();

        const path = generateCorpus(alloc, case_idx) catch return 0xDEAD_0003;
        const closed = (case_idx % 6 == 2) or (case_idx % 6 == 5);
        const cap = caps[case_idx % caps.len];
        const join = joins[(case_idx / 3) % joins.len];
        const width = widths[(case_idx / 2) % widths.len];
        const miter_limit = limits[case_idx % limits.len];

        const res = stroke.expandStroke(alloc, path, .{
            .width = width,
            .miter_limit = miter_limit,
            .cap = cap,
            .join = join,
            .arc_tolerance = 0.25,
            .closed = closed,
        }) catch return 0xDEAD_0004;

        hasher.update(std.mem.asBytes(&@as(u32, @intCast(res.left.items.len))));
        hasher.update(std.mem.asBytes(&@as(u32, @intCast(res.right.items.len))));
        hasher.update(std.mem.asBytes(&@as(u32, @intCast(res.outline.items.len))));
        hasher.update(std.mem.asBytes(&res.miter_count));
        hasher.update(std.mem.asBytes(&res.bevel_fallback_count));
        hasher.update(std.mem.asBytes(&res.round_join_count));

        for (res.outline.items) |p| {
            hashVec2(&hasher, p);
        }
        hashF64(&hasher, geom.signedArea(res.left.items));
        hashF64(&hasher, geom.signedArea(res.right.items));
        hashF64(&hasher, geom.polylineLength(res.outline.items, true));
    }

    return hasher.final();
}
