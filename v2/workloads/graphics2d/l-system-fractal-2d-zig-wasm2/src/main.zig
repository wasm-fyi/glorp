const std = @import("std");
const ls = @import("lsystem.zig");
const turtle = @import("turtle.zig");

var heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn fnv1a64(h_in: u64, bytes: []const u8) u64 {
    var h = h_in;
    for (bytes) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn fnv1a64U64(h_in: u64, v: u64) u64 {
    return (h_in ^ v) *% 1099511628211;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var db = ls.DoubleBuffer.init(alloc, 24576) catch return 1;
    var canvas = turtle.Canvas.init(alloc) catch return 2;
    canvas.clear();

    var rng: u64 = 0x13579bdf2468ace0;
    var h: u64 = 14695981039346656037;

    const SceneSpec = struct {
        preset: ls.Preset,
        gens: usize,
        sx: f32,
        sy: f32,
        ang: f32,
        scale: f32,
    };

    const scenes = [_]SceneSpec{
        .{ .preset = .stochastic_fern, .gens = 6, .sx = 70.0, .sy = 238.0, .ang = -84.0, .scale = 1.05 },
        .{ .preset = .parametric_canopy, .gens = 6, .sx = 152.0, .sy = 242.0, .ang = -90.0, .scale = 0.85 },
        .{ .preset = .barnsley_shrub, .gens = 5, .sx = 205.0, .sy = 234.0, .ang = -96.0, .scale = 1.00 },
    };

    for (scenes) |sc| {
        ls.seedAxiom(&db, sc.preset);
        for (0..sc.gens) |_| {
            ls.rewriteGeneration(&db, sc.preset, &rng);
        }
        const syms = db.src();
        const stats = turtle.interpret(&canvas, syms, sc.sx, sc.sy, sc.ang, sc.scale);
        h = fnv1a64U64(h, syms.len);
        h = fnv1a64U64(h, stats.segments_drawn);
        h = fnv1a64U64(h, stats.leaves_drawn);
        h = fnv1a64U64(h, stats.max_stack_depth);
    }

    h = fnv1a64(h, canvas.pixels);
    return h;
}
