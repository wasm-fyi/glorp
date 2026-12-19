const std = @import("std");
const g2 = @import("g2_blend.zig");
const g1 = @import("g1_solver.zig");

pub extern "clothoid_mem" fn clothoid_mem_reset() void;
pub extern "clothoid_mem" fn clothoid_mem_store_samples(slot: u64, src_ptr: [*]const SampleFrame, count: u64) void;
pub extern "clothoid_mem" fn clothoid_mem_eval_energy(slot: u64, count: u64) f64;

pub const SampleFrame = extern struct {
    x: f64,
    y: f64,
    kappa: f64,
    ds: f64,
};

var g_arena_buf: [512 * 1024]u8 align(16) = undefined;

inline fn quantF64(v: f64, scale: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const s = std.math.clamp(v * scale, -2_000_000_000_000.0, 2_000_000_000_000.0);
    return @intFromFloat(@round(s));
}

fn sampleSegment(seg: g1.ClothoidSeg, dst: []SampleFrame, start: usize, n_steps: usize) usize {
    const ds = seg.len / @as(f64, @floatFromInt(n_steps));
    for (0..n_steps) |k| {
        const s = (@as(f64, @floatFromInt(k)) + 0.5) * ds;
        const pt = seg.eval(s);
        dst[start + k] = .{ .x = pt.x, .y = pt.y, .kappa = pt.kappa, .ds = ds };
    }
    return start + n_steps;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    clothoid_mem_reset();

    const cases = [_]struct { p0: g2.G2Pose, p1: g2.G2Pose }{
        // 0: Highway S-curve lane shift
        .{
            .p0 = .{ .x = 0.0, .y = 0.0, .theta = 0.0, .kappa = 0.0 },
            .p1 = .{ .x = 120.0, .y = 32.0, .theta = 0.0, .kappa = 0.0 },
        },
        // 1: Railway spiral into circular arc (kappa1 = 0.015)
        .{
            .p0 = .{ .x = 0.0, .y = 0.0, .theta = 0.05, .kappa = 0.0 },
            .p1 = .{ .x = 140.0, .y = 58.0, .theta = 0.88, .kappa = 0.015 },
        },
        // 2: 90-degree CNC corner-smoothing G2 transition
        .{
            .p0 = .{ .x = 0.0, .y = 0.0, .theta = 0.0, .kappa = 0.0 },
            .p1 = .{ .x = 50.0, .y = 50.0, .theta = 0.5 * std.math.pi, .kappa = 0.0 },
        },
        // 3: Inflection chicane with reversed end curvatures
        .{
            .p0 = .{ .x = -60.0, .y = -20.0, .theta = 0.35, .kappa = 0.012 },
            .p1 = .{ .x = 65.0, .y = 25.0, .theta = 0.25, .kappa = -0.014 },
        },
        // 4: Cloverleaf ramp entry
        .{
            .p0 = .{ .x = 0.0, .y = 0.0, .theta = 0.0, .kappa = 0.004 },
            .p1 = .{ .x = 90.0, .y = 95.0, .theta = 1.95, .kappa = 0.022 },
        },
        // 5: Tight U-turn hairpin blend
        .{
            .p0 = .{ .x = 0.0, .y = 0.0, .theta = 0.0, .kappa = 0.008 },
            .p1 = .{ .x = 15.0, .y = 70.0, .theta = std.math.pi, .kappa = 0.008 },
        },
    };

    const samples_per_seg: usize = 32;
    const total_samples: usize = samples_per_seg * 3;
    const buf = alloc.alloc(SampleFrame, total_samples) catch return 0;

    var hasher = std.crypto.hash.Blake3.init(.{});

    for (cases, 0..) |cs, idx| {
        const g1_direct = g1.solveG1Clothoid(cs.p0.x, cs.p0.y, cs.p0.theta, cs.p1.x, cs.p1.y, cs.p1.theta);
        const sp = g2.solveG2Blend3Arc(cs.p0, cs.p1);

        var cur = sampleSegment(sp.s0, buf, 0, samples_per_seg);
        cur = sampleSegment(sp.sm, buf, cur, samples_per_seg);
        cur = sampleSegment(sp.s1, buf, cur, samples_per_seg);

        clothoid_mem_store_samples(@intCast(idx), buf.ptr, @intCast(cur));
        const slab_metric = clothoid_mem_eval_energy(@intCast(idx), @intCast(cur));

        var words: [9]u64 = .{
            @bitCast(quantF64(g1_direct.len, 1000.0)),
            @bitCast(quantF64(g1_direct.kappa0, 100_000.0)),
            @bitCast(quantF64(sp.total_len, 1000.0)),
            @bitCast(quantF64(sp.s0.dk, 100_000.0)),
            @bitCast(quantF64(sp.sm.kappa0, 100_000.0)),
            @bitCast(quantF64(sp.pos_err, 1_000_000.0)),
            @bitCast(quantF64(sp.theta_err, 1_000_000.0)),
            @bitCast(quantF64(sp.kappa_err, 1_000_000.0)),
            @bitCast(quantF64(slab_metric, 1000.0)),
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
