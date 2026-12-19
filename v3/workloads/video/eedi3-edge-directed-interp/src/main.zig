const std = @import("std");
const types = @import("types.zig");
const scene = @import("scene.zig");
const interp = @import("interp.zig");
const metrics = @import("metrics.zig");

const Plane = types.Plane;
const TrellisWorkspace = types.TrellisWorkspace;
const Eedi3Params = types.Eedi3Params;

// 2 MiB static arena in memory64 linear memory, reset on every benchmark() call
var arena_mem: [2 * 1024 * 1024]u8 align(16) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const params = Eedi3Params{};

    // Allocate memory64 planes for 2 progressive frames, interlaced fields, and 2x2 upscale
    const ref0 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);
    const ref1 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);
    const field_even0 = try Plane.alloc(alloc, types.FULL_W, types.HALF_H);
    const field_odd0 = try Plane.alloc(alloc, types.FULL_W, types.HALF_H);
    const field_even1 = try Plane.alloc(alloc, types.FULL_W, types.HALF_H);

    const recon_even0 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);
    const recon_odd0 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);
    const recon_even1 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);
    const baseline_even0 = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);

    // Buffers for eedi3_rpow2 (64x48 -> 128x96 2x2 diagonal-edge upscaler)
    const half_src = try Plane.alloc(alloc, types.HALF_W, types.HALF_H);
    const rpow2_v = try Plane.alloc(alloc, types.HALF_W, types.FULL_H);
    const rpow2_t1 = try Plane.alloc(alloc, types.FULL_H, types.HALF_W);
    const rpow2_t2 = try Plane.alloc(alloc, types.FULL_H, types.FULL_W);
    const rpow2_out = try Plane.alloc(alloc, types.FULL_W, types.FULL_H);

    // Shared DP trellis workspace (supports up to max(FULL_W, FULL_H) = 128)
    var ws = try TrellisWorkspace.alloc(alloc, types.FULL_W);

    // 1. Synthesize 2 progressive frames with shallow long diagonals & curved arcs
    scene.generateProgressiveFrame(ref0, 0.0);
    scene.generateProgressiveFrame(ref1, 2.25);

    // 2. Extract interlaced fields & half-res image
    scene.extractField(ref0, field_even0, 0);
    scene.extractField(ref0, field_odd0, 1);
    scene.extractField(ref1, field_even1, 0);
    scene.downsample2x2(ref0, half_src);

    // 3. Run EEDI3 Viterbi DP deinterlacing on even0, odd0, even1
    const h_even0 = interp.interpolateFieldEedi3(field_even0, recon_even0, &ws, 0, params);
    const h_odd0 = interp.interpolateFieldEedi3(field_odd0, recon_odd0, &ws, 1, params);
    const h_even1 = interp.interpolateFieldEedi3(field_even1, recon_even1, &ws, 0, params);

    // 4. Run full 2x2 EEDI3 upscaler (eedi3_rpow2: vertical + transpose + horizontal + transpose)
    const h_rpow2 = interp.upscale2x2Eedi3(half_src, rpow2_out, rpow2_v, rpow2_t1, rpow2_t2, &ws, params);

    // 5. Compare against naive linear baseline on Frame 0 even field to verify genuine EEDI3 edge gain
    interp.interpolateFieldLinearBaseline(field_even0, baseline_even0, 0);
    const mse_eedi3 = metrics.computeMseQ8(ref0, recon_even0);
    const mse_linear = metrics.computeMseQ8(ref0, baseline_even0);

    // Verify EEDI3 beats naive linear interpolation on our diagonal test frame!
    if (mse_eedi3 >= mse_linear) {
        @trap();
    }

    const planes = [_]Plane{ recon_even0, recon_odd0, recon_even1, rpow2_out };
    const path_hashes = [_]u64{ h_even0, h_odd0, h_even1, h_rpow2 };
    const stats = metrics.digestResults(&planes, &path_hashes, mse_eedi3, mse_linear);
    return stats.digest;
}

export fn benchmark() u64 {
    return runPipeline() catch @trap();
}
