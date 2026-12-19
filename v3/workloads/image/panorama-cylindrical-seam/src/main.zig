const std = @import("std");
const types = @import("types.zig");
const scene = @import("scene.zig");
const cylindrical = @import("cylindrical.zig");
const gain_comp = @import("gain_comp.zig");
const graphcut_seam = @import("graphcut_seam.zig");
const multiband = @import("multiband.zig");

// Fixed static arena reset on every benchmark() call -> zero host imports, 100% idempotent
var arena_mem: [16 * 1024 * 1024]u8 align(16) = undefined;

fn runPipeline(alloc: std.mem.Allocator) !u64 {
    // 1. Synthesize 4 overlapping perspective frames with exposure mismatches & moving foreground
    const src_frames = try scene.renderCameraFrames(alloc);

    // 2. Project all frames onto a shared cylindrical coordinate canvas with SIMD bilinear warp
    var warped = try cylindrical.warpFramesCylindrical(alloc, &src_frames);

    // 3. Build pairwise overlap graph & solve global Brown-Lowe exposure gain compensation
    const overlap_graph = gain_comp.buildOverlapGraph(&warped.frames);
    const gains = gain_comp.computeAndApplyGains(&warped.frames, &overlap_graph);

    // 4. Compute exact minimum-gradient GraphCut seams (Dinic s-t min-cut) over overlap ROIs
    const seam_res = try graphcut_seam.findGraphCutSeams(alloc, &warped.frames, &overlap_graph);

    // 5. Perform 4-level Burt-Adelson multi-band Laplacian pyramid blending
    const pano = try multiband.multibandBlend(alloc, &warped.frames, warped.pano_w, warped.pano_h);

    // 6. Fold panorama dimensions, solved gains, seam cuts, seam masks, and final RGB image into FNV-1a64
    var hasher = std.hash.Fnv1a_64.init();
    hasher.update(std.mem.asBytes(&warped.pano_w));
    hasher.update(std.mem.asBytes(&warped.pano_h));
    hasher.update(std.mem.asBytes(&overlap_graph.count));
    hasher.update(std.mem.asBytes(&seam_res.total_cut_energy));
    hasher.update(std.mem.asBytes(&seam_res.total_pushes));

    for (gains) |g| {
        const qg: i32 = @intFromFloat(g * 10000.0 + 0.5);
        hasher.update(std.mem.asBytes(&qg));
    }

    for (0..types.NUM_FRAMES) |fi| {
        hasher.update(warped.frames[fi].seam);
    }

    // Quantize blended RGB float panorama to 8-bit sRGB and hash
    const total_px = pano.w * pano.h;
    var rgb_row: [3]u8 = undefined;
    for (0..total_px) |i| {
        rgb_row[0] = @intFromFloat(types.clampf(pano.r[i] * 255.0 + 0.5, 0.0, 255.0));
        rgb_row[1] = @intFromFloat(types.clampf(pano.g[i] * 255.0 + 0.5, 0.0, 255.0));
        rgb_row[2] = @intFromFloat(types.clampf(pano.b[i] * 255.0 + 0.5, 0.0, 255.0));
        hasher.update(&rgb_row);
    }

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    return runPipeline(fba.allocator()) catch 0;
}
