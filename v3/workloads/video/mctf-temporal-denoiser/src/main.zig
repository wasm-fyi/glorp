const std = @import("std");
const types = @import("types.zig");
const scene = @import("scene.zig");
const pyramid = @import("pyramid.zig");
const motion = @import("motion.zig");
const mctf = @import("mctf.zig");
const metrics = @import("metrics.zig");

const MctfWorkspace = types.MctfWorkspace;
const MctfParams = types.MctfParams;

// 4 MiB Memory64 linear-memory arena reset on every benchmark() invocation
var arena_mem: [4 * 1024 * 1024]u8 align(16) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var ws = try MctfWorkspace.alloc(alloc);
    const params = MctfParams{};

    // 1. Synthesize clean center frame t0 and 5 noisy low-light ISO frames [t-2 .. t+2]
    scene.generateCleanFrame(ws.clean_center, 0.0);
    const t_offsets = [types.NUM_FRAMES]f32{ -2.0, -1.0, 0.0, 1.0, 2.0 };
    const seeds = [types.NUM_FRAMES]u64{
        0x1100_A55A_3344_5566,
        0x2200_B66B_4455_6677,
        0x3300_C77C_5566_7788,
        0x4400_D88D_6677_8899,
        0x5500_E99E_7788_99AA,
    };
    for (0..types.NUM_FRAMES) |i| {
        scene.generateNoisyFrame(ws.noisy_frames[i], t_offsets[i], seeds[i]);
    }

    // 2. Build 3-level Gaussian pyramids for all 5 frames & estimate sensor noise sigma
    for (0..types.NUM_FRAMES) |i| {
        pyramid.buildGaussianPyramid(ws.noisy_frames[i].y, &ws.pyramids[i], ws.pyr_scratch);
    }
    const sigma_y = pyramid.estimateNoiseSigma(ws.noisy_frames[types.CENTER_IDX].y, ws.noise_samples);
    const sigma_u = pyramid.estimateNoiseSigma(ws.noisy_frames[types.CENTER_IDX].u, ws.noise_samples);
    const sigma_v = pyramid.estimateNoiseSigma(ws.noisy_frames[types.CENTER_IDX].v, ws.noise_samples);
    const sigma_c = 0.5 * (sigma_u + sigma_v);

    // 3. Hierarchical coarse-to-fine motion estimation + OBMC warping for all 4 neighbors
    const neighbor_frame_idx = [types.NUM_NEIGHBORS]usize{ 0, 1, 3, 4 };
    for (0..types.NUM_NEIGHBORS) |n| {
        const fidx = neighbor_frame_idx[n];
        motion.estimateHierarchicalMotion(
            &ws.pyramids[types.CENTER_IDX],
            &ws.pyramids[fidx],
            ws.coarse_mv_l2,
            ws.coarse_mv_l1,
            ws.motion_fields[n],
            ws.mv_scratch,
            sigma_y,
        );
        mctf.warpFrameObmc(
            ws.noisy_frames[fidx],
            ws.motion_fields[n],
            ws.warped_frames[n],
            ws.warped_conf[n],
        );
    }

    // 4. 5-frame motion-compensated temporal bilateral blend with anti-ghosting
    mctf.temporalBilateralBlend(
        ws.noisy_frames[types.CENTER_IDX],
        &ws.warped_frames,
        &ws.warped_conf,
        ws.temporal_out,
        ws.effective_samples,
        sigma_y,
        sigma_c,
        params,
    );

    // 5. Occlusion-adaptive spatial bilateral post-pass
    mctf.adaptiveSpatialPostFilter(
        ws.temporal_out,
        ws.effective_samples,
        ws.final_out,
        sigma_y,
        sigma_c,
        params,
    );

    // 6. Compute quality metrics and assert genuine dramatic grain reduction (>2.5x MSE drop)
    const report = metrics.digestResults(
        ws.clean_center,
        ws.noisy_frames[types.CENTER_IDX],
        ws.temporal_out,
        ws.final_out,
        &ws.motion_fields,
        sigma_y,
        sigma_c,
    );

    // Sanity check: temporal pass must beat noisy input, and final output must reduce MSE by >2.5x
    if (report.mse_temporal_y_q8 >= report.mse_noisy_y_q8) @trap();
    if (report.mse_final_y_q8 * 5 >= report.mse_noisy_y_q8 * 2) @trap();
    if (report.mse_final_c_q8 * 2 >= report.mse_noisy_c_q8) @trap();

    return report.digest;
}

export fn benchmark() u64 {
    return runPipeline() catch @trap();
}
