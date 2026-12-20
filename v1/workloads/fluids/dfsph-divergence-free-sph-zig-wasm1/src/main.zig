const std = @import("std");
const sph = @import("sph.zig");
const solver = @import("solver.zig");

// Static scratch arena reset on every benchmark() call (256 KiB, zero host imports)
var arena_buf: [262144]u8 align(16) = undefined;

inline fn fnv1a64(h_in: u64, v: u64) u64 {
    var h = h_in ^ v;
    h *%= 1099511628211;
    return h;
}

inline fn quantizeF32(v: f32) u32 {
    const clean = if (v == 0.0) @as(f32, 0.0) else v;
    const clamped = @min(@max(clean, -128.0), 128.0);
    const q: i32 = @intFromFloat(clamped * 4096.0);
    return @bitCast(q);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var state = sph.SphState.init(fba.allocator()) catch return 0xDEAD0001;
    state.setupDamBreak();
    sph.buildNeighborhoods(&state);
    sph.computeDensitiesAndAlpha(&state);

    var h: u64 = 14695981039346656037;
    var total_dens_iters: u32 = 0;
    var total_div_iters: u32 = 0;

    const num_steps: usize = 56;
    for (0..num_steps) |step| {
        const stats = solver.stepDFSPH(&state, sph.DT);
        total_dens_iters += stats.dens_iters;
        total_div_iters += stats.div_iters;

        if ((step & 7) == 7) {
            h = fnv1a64(h, (@as(u64, stats.dens_iters) << 16) | stats.div_iters);
            h = fnv1a64(h, quantizeF32(stats.mean_dens_err * 0.01));
            h = fnv1a64(h, quantizeF32(stats.mean_div_err * 0.001));
        }
    }

    if (total_dens_iters == 0 or total_div_iters == 0) {
        return 0xDEAD0002;
    }

    h = fnv1a64(h, (@as(u64, total_dens_iters) << 32) | total_div_iters);

    for (0..sph.NUM_PARTICLES) |i| {
        h = fnv1a64(h, @as(u64, quantizeF32(state.x[i])) | (@as(u64, quantizeF32(state.y[i])) << 32));
        h = fnv1a64(h, @as(u64, quantizeF32(state.vx[i])) | (@as(u64, quantizeF32(state.vy[i])) << 32));
        h = fnv1a64(h, @as(u64, quantizeF32(state.dens[i] * 0.01)) | (@as(u64, quantizeF32(state.alpha[i])) << 32));
    }

    return h;
}
