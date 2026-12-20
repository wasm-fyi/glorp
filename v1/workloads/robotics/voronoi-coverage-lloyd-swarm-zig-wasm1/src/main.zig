const std = @import("std");
const geom = @import("geom.zig");
const density = @import("density.zig");
const lloyd = @import("lloyd.zig");

var g_arena_buf: [256 * 1024]u8 = undefined;

inline fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    x ^= x >> 33;
    return x;
}

inline fn quant64(v: f64, scale: f64) u64 {
    const s = std.math.clamp(v * scale, -2.0e12, 2.0e12);
    const q: i64 = @intFromFloat(@round(s));
    return @bitCast(q);
}

fn makeOctagonArena(cx: f64, cy: f64, r: f64) geom.Polygon {
    var p: geom.Polygon = .{};
    p.len = 8;
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        const ang = (@as(f64, @floatFromInt(i)) + 0.5) * (2.0 * std.math.pi / 8.0);
        p.pts[i] = .{
            .x = cx + r * @cos(ang),
            .y = cy + r * @sin(ang),
        };
    }
    return p;
}

fn makeTrapezoidArena() geom.Polygon {
    var p: geom.Polygon = .{};
    p.len = 5;
    p.pts[0] = .{ .x = 5.0, .y = 8.0 };
    p.pts[1] = .{ .x = 115.0, .y = 12.0 };
    p.pts[2] = .{ .x = 104.0, .y = 92.0 };
    p.pts[3] = .{ .x = 54.0, .y = 102.0 };
    p.pts[4] = .{ .x = 12.0, .y = 82.0 };
    return p;
}

fn runScenario(
    allocator: std.mem.Allocator,
    arena: *const geom.Polygon,
    field_in: density.DensityField,
    n_drones: usize,
    iters: usize,
    shift_hotspot: bool,
    hash_in: u64,
) !u64 {
    var swarm = try lloyd.Swarm.init(allocator, n_drones);
    const arena_area = arena.area();

    // Cluster initial drone positions near bottom-left corner so Lloyd dispersion is dramatic
    var i: usize = 0;
    while (i < n_drones) : (i += 1) {
        const fi = @as(f64, @floatFromInt(i));
        swarm.pos[i] = .{
            .x = 24.0 + 3.1 * @mod(fi, 6.0) + 0.4 * @sin(fi),
            .y = 24.0 + 3.1 * @floor(fi / 6.0) + 0.4 * @cos(fi),
        };
    }

    var field = field_in;
    var init_cost: f64 = 0.0;
    var final_cost: f64 = 0.0;
    var h = hash_in;

    var step: usize = 0;
    while (step < iters) : (step += 1) {
        if (shift_hotspot and step == 18) {
            field.hotspots[1].cx = 76.0;
            field.hotspots[1].cy = 70.0;
            field.hotspots[1].amp = 9.5;
        }

        const res = swarm.lloydStep(arena, &field, 0.85);
        if (@abs(res.total_area - arena_area) > 1e-2) {
            return error.AreaConservationFailed;
        }
        if (step == 0) init_cost = res.total_cost;
        final_cost = res.total_cost;

        if ((step % 5) == 0 or step == iters - 1) {
            h = mix64(h, quant64(res.total_cost, 100.0));
            h = mix64(h, quant64(res.total_area, 10000.0));
        }
    }

    if (!shift_hotspot and final_cost >= init_cost * 0.72) {
        return error.LloydDidNotConverge;
    }

    // Hash final drone coordinates, Voronoi cell vertex counts & areas
    var buf: [24]u8 = undefined;
    i = 0;
    while (i < n_drones) : (i += 1) {
        const qx = quant64(swarm.pos[i].x, 100000.0);
        const qy = quant64(swarm.pos[i].y, 100000.0);
        const qa = quant64(swarm.moments[i].area, 10000.0);
        std.mem.writeInt(u64, buf[0..8], qx, .little);
        std.mem.writeInt(u64, buf[8..16], qy, .little);
        std.mem.writeInt(u64, buf[16..24], qa, .little);
        h = mix64(h, std.hash.Wyhash.hash(0x9E3779B97F4A7C15, &buf));
        h = mix64(h, @as(u64, swarm.cells[i].len));
    }
    return h;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    var h: u64 = 14695981039346656037;

    const oct = makeOctagonArena(55.0, 55.0, 52.0);
    const f1: density.DensityField = .{
        .ambient = 0.35,
        .count = 3,
        .hotspots = .{
            .{ .cx = 36.0, .cy = 68.0, .amp = 6.5, .inv_2sigma2 = 1.0 / (2.0 * 14.0 * 14.0) },
            .{ .cx = 74.0, .cy = 44.0, .amp = 8.0, .inv_2sigma2 = 1.0 / (2.0 * 12.0 * 12.0) },
            .{ .cx = 58.0, .cy = 78.0, .amp = 5.0, .inv_2sigma2 = 1.0 / (2.0 * 16.0 * 16.0) },
            .{ .cx = 0.0, .cy = 0.0, .amp = 0.0, .inv_2sigma2 = 0.0 },
        },
    };
    h = try runScenario(allocator, &oct, f1, 28, 35, false, h);

    const trap = makeTrapezoidArena();
    const f2: density.DensityField = .{
        .ambient = 0.40,
        .count = 3,
        .hotspots = .{
            .{ .cx = 32.0, .cy = 58.0, .amp = 7.0, .inv_2sigma2 = 1.0 / (2.0 * 15.0 * 15.0) },
            .{ .cx = 85.0, .cy = 34.0, .amp = 6.0, .inv_2sigma2 = 1.0 / (2.0 * 13.0 * 13.0) },
            .{ .cx = 62.0, .cy = 82.0, .amp = 5.5, .inv_2sigma2 = 1.0 / (2.0 * 14.0 * 14.0) },
            .{ .cx = 0.0, .cy = 0.0, .amp = 0.0, .inv_2sigma2 = 0.0 },
        },
    };
    h = try runScenario(allocator, &trap, f2, 32, 35, true, h);

    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch |err| switch (err) {
        error.AreaConservationFailed => 0xDEAD_0001,
        error.LloydDidNotConverge => 0xDEAD_0002,
        error.OutOfMemory => 0xDEAD_0003,
    };
}
