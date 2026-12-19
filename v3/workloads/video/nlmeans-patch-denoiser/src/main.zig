const std = @import("std");
const types = @import("types.zig");
const scene = @import("scene.zig");
const lut_mod = @import("lut.zig");
const integral = @import("integral.zig");
const nlm = @import("nlm.zig");
const metrics = @import("metrics.zig");

const NlmWorkspace = types.NlmWorkspace;
const NlmParams = types.NlmParams;

// 6 MiB Memory64 linear-memory arena reset on every benchmark() invocation
var arena_mem: [6 * 1024 * 1024]u8 align(16) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var ws = try NlmWorkspace.alloc(alloc);
    const params = NlmParams{};

    // 1. Synthesize clean center frame t0 and 3 noisy frames [t-1, t0, t+1] with AWGN + film grain
    scene.generateCleanFrame(ws.clean_center, 0.0);
    const t_offsets = [types.NUM_FRAMES]f32{ -1.0, 0.0, 1.0 };
    const seeds = [types.NUM_FRAMES]u64{
        0x7701_AA55_1234_9876,
        0x8802_BB66_2345_A987,
        0x9903_CC77_3456_BA98,
    };
    for (0..types.NUM_FRAMES) |i| {
        scene.generateNoisyFrame(
            ws.noisy_frames[i],
            t_offsets[i],
            seeds[i],
            ws.scratch_a,
            ws.scratch_b,
        );
        integral.preparePaddedFrame(ws.noisy_frames[i], ws.padded_frames[i], ws.padded_q4[i]);
    }

    // 2. Blind noise sigma estimation, summed-patch distance LUT, & structure-tensor bandwidth map
    const sigma_y = lut_mod.estimateNoiseSigma(ws.noisy_frames[types.CENTER_FRAME].y, ws.scratch_a);
    const sigma_cb = lut_mod.estimateNoiseSigma(ws.noisy_frames[types.CENTER_FRAME].cb, ws.scratch_a);
    const sigma_cr = lut_mod.estimateNoiseSigma(ws.noisy_frames[types.CENTER_FRAME].cr, ws.scratch_a);
    const sigma_c = 0.5 * (sigma_cb + sigma_cr);

    lut_mod.buildDistanceLut(&ws.lut, params);
    lut_mod.buildTextureScaleMap(
        ws.noisy_frames[types.CENTER_FRAME].y,
        sigma_y,
        ws.h_scale_map,
        ws.scratch_a,
        ws.scratch_b,
    );

    // 3. Stage-1: 3D Spatio-Temporal Integral-Image Non-Local Means denoiser (363 offsets, 7x7 patches)
    nlm.runIntegralNlm3D(&ws, sigma_y, sigma_c, params);

    // 4. Stage-2: Method-Noise Guided Detail-Preserving Wiener Refinement
    nlm.refineMethodNoiseWiener(
        ws.noisy_frames[types.CENTER_FRAME],
        ws.stage1_out,
        ws.h_scale_map,
        ws.final_out,
        sigma_y,
    );

    // 5. Evaluate MSE & SSIM and assert strong noise suppression + structural preservation
    const report = metrics.digestResults(
        ws.clean_center,
        ws.noisy_frames[types.CENTER_FRAME],
        ws.stage1_out,
        ws.final_out,
        ws.acc_w,
        ws.lut,
        sigma_y,
        sigma_c,
    );

    if (report.mse_stage1_y_q8 * 2 >= report.mse_noisy_y_q8) @trap();
    if (report.mse_final_y_q8 * 2 >= report.mse_noisy_y_q8) @trap();
    if (report.mse_final_c_q8 * 2 >= report.mse_noisy_c_q8) @trap();
    if (report.ssim_final_q12 <= report.ssim_noisy_q12) @trap();

    return report.digest;
}

export fn benchmark() u64 {
    return runPipeline() catch @trap();
}
