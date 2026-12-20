const std = @import("std");
const bath = @import("bathymetry.zig");
const hll = @import("hll_solver.zig");

const NX = hll.NX;
const NY = hll.NY;
const NCELLS = hll.NCELLS;

var g_sw: hll.ShallowWater = undefined;

fn clearFlow() void {
    @memset(&g_sw.h, 0.0);
    @memset(&g_sw.hu, 0.0);
    @memset(&g_sw.hv, 0.0);
    @memset(&g_sw.h_new, 0.0);
    @memset(&g_sw.hu_new, 0.0);
    @memset(&g_sw.hv_new, 0.0);
}

fn verifyKat() u64 {
    // Lake-at-rest well-balanced test over coastal bathymetry with dry beach & dry island!
    bath.buildCoastalBathymetry(&g_sw.z);
    clearFlow();
    const lake_eta: f32 = 1.2;
    for (0..NCELLS) |i| {
        g_sw.h[i] = @max(0.0, lake_eta - g_sw.z[i]);
    }
    for (0..20) |_| {
        hll.stepShallowWater(&g_sw, 0.35, 0.0);
    }
    var max_mom: f32 = 0.0;
    for (1..NY - 1) |y| {
        for (1..NX - 1) |x| {
            const idx = y * NX + x;
            const m = @abs(g_sw.hu[idx]) + @abs(g_sw.hv[idx]);
            if (m > max_mom) max_mom = m;
        }
    }
    if (max_mom > 1e-4) return 0xDEAD0001;
    return 0;
}

fn runCoastalSurge() u64 {
    bath.buildCoastalBathymetry(&g_sw.z);
    clearFlow();

    var vol0: f64 = 0.0;
    for (0..NY) |y| {
        const fy = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(NY - 1));
        for (0..NX) |x| {
            const idx = y * NX + x;
            // Sea level at 0.6m + offshore storm surge pulse on left (x < 18)
            var eta: f32 = 0.6;
            if (x < 18) {
                const sx = @as(f32, @floatFromInt(18 - x)) / 18.0;
                eta += 3.2 * sx * (0.75 + 0.25 * @cos((fy - 0.5) * 6.283));
            }
            const h0 = @max(0.0, eta - g_sw.z[idx]);
            g_sw.h[idx] = h0;
            if (x < 18 and h0 > 0.1) {
                g_sw.hu[idx] = h0 * 2.8;
            }
            vol0 += @as(f64, h0);
        }
    }

    for (0..55) |_| {
        hll.stepShallowWater(&g_sw, 0.30, 0.028);
    }

    var wet_inland: u32 = 0;
    var vol1: f64 = 0.0;
    var q_buf: [NCELLS * 2]i32 = undefined;
    for (0..NCELLS) |i| {
        vol1 += @as(f64, g_sw.h[i]);
        if (i % NX >= 38 and g_sw.h[i] > 0.02) {
            wet_inland += 1;
        }
        q_buf[i * 2] = @intFromFloat(std.math.clamp(g_sw.h[i] * 4096.0, -1e6, 1e6));
        q_buf[i * 2 + 1] = @intFromFloat(std.math.clamp((g_sw.hu[i] + g_sw.hv[i]) * 1024.0, -1e6, 1e6));
    }
    if (wet_inland == 0 or @abs(vol1 - vol0) / vol0 > 0.05) return 0xDEAD0002;

    return std.hash.XxHash64.hash(0x9E3779B97F4A7C15, std.mem.sliceAsBytes(&q_buf)) ^ @as(u64, wet_inland);
}

fn runFlashFlood() u64 {
    bath.buildFloodplainBathymetry(&g_sw.z);
    clearFlow();

    for (0..NY) |y| {
        for (0..NX) |x| {
            const idx = y * NX + x;
            // Upstream reservoir behind breached levee (x < 24)
            if (x < 24) {
                g_sw.h[idx] = 2.8;
            }
        }
    }

    for (0..50) |_| {
        hll.stepShallowWater(&g_sw, 0.32, 0.035);
    }

    var q_buf: [NCELLS * 2]i32 = undefined;
    var max_h_out: f32 = 0.0;
    for (0..NCELLS) |i| {
        if (i % NX > 36 and g_sw.h[i] > max_h_out) max_h_out = g_sw.h[i];
        q_buf[i * 2] = @intFromFloat(std.math.clamp(g_sw.h[i] * 4096.0, -1e6, 1e6));
        q_buf[i * 2 + 1] = @intFromFloat(std.math.clamp((g_sw.hu[i] - g_sw.hv[i]) * 1024.0, -1e6, 1e6));
    }
    if (max_h_out < 0.05) return 0xDEAD0003;

    return std.hash.XxHash64.hash(0xBF58476D1CE4E5B9, std.mem.sliceAsBytes(&q_buf));
}

export fn benchmark() u64 {
    const err = verifyKat();
    if (err != 0) return err;

    const h1 = runCoastalSurge();
    if ((h1 >> 16) == 0xDEAD) return h1;
    const h2 = runFlashFlood();
    if ((h2 >> 16) == 0xDEAD) return h2;

    return h1 ^ (h2 *% 0x9E3779B97F4A7C15);
}
