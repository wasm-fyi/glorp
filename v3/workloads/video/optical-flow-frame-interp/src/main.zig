const std = @import("std");
const types = @import("types.zig");
const scene = @import("scene.zig");
const flow = @import("flow.zig");
const splat = @import("splat.zig");
const inpaint = @import("inpaint.zig");
const metrics = @import("metrics.zig");

const InterpWorkspace = types.InterpWorkspace;
const FlowParams = types.FlowParams;
const FrameRgb = types.FrameRgb;

// 6 MiB Memory64 linear-memory arena reset on every benchmark() invocation
var arena_mem: [6 * 1024 * 1024]u8 align(16) = undefined;

fn synthesizeAtTime(
    ws: *InterpWorkspace,
    t: f32,
    params: FlowParams,
    out_frame: FrameRgb,
) usize {
    // 1. Bidirectional Softmax Splatting with Occlusion Z-Buffer
    splat.softmaxSplatFrame(ws.frame0, ws.flow_01, ws.z_metric0, t, params.splat_beta, ws.splat_fwd);
    splat.softmaxSplatFrame(ws.frame1, ws.flow_10, ws.z_metric1, 1.0 - t, params.splat_beta, ws.splat_bwd);

    // 2. Occlusion-aware bidirectional fusion & hole detection
    const holes = splat.fuseBidirectionalSplats(
        ws.splat_fwd,
        ws.splat_bwd,
        t,
        params,
        out_frame,
        ws.mid_flow,
        ws.hole_mask,
        ws.conf_map,
    );

    // 3. Anisotropic boundary-guided diffusion hole inpainting
    if (holes > 0) {
        inpaint.inpaintDisocclusionHoles(out_frame, ws.mid_flow, ws.hole_mask, ws.conf_map, ws.inpaint_tmp);
    }

    // 4. Symmetric bidirectional backward-warp detail polish
    inpaint.refineSymmetricBackwardWarp(ws.frame0, ws.frame1, ws.mid_flow, t, out_frame);

    return holes;
}

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var ws = try InterpWorkspace.alloc(alloc);
    const params = FlowParams{};

    // 1. Synthesize multi-layer parallax RGB keyframes I0 (t=0.0), I1 (t=1.0), and GT I_mid (t=0.5)
    scene.generateFrame(ws.frame0, 0.0);
    scene.generateFrame(ws.frame1, 1.0);
    scene.generateFrame(ws.frame_gt_mid, 0.5);

    // 2. Convert to luma & build 4-level Gaussian pyramids
    scene.rgbToLuma(ws.frame0, ws.luma0);
    scene.rgbToLuma(ws.frame1, ws.luma1);
    flow.buildGaussianPyramid(ws.luma0, &ws.pyr0, ws.pyr_scratch);
    flow.buildGaussianPyramid(ws.luma1, &ws.pyr1, ws.pyr_scratch);

    // 3. Estimate dense bidirectional optical flow F_{0->1} and F_{1->0}
    flow.estimateDenseFlow(&ws.pyr0, &ws.pyr1, ws.flow_01, &ws, params);
    flow.estimateDenseFlow(&ws.pyr1, &ws.pyr0, ws.flow_10, &ws, params);

    // 4. Forward-backward consistency occlusion masks & Softmax-Splatting Z-buffer importance scores
    flow.computeOcclusionAndZMetrics(
        ws.frame0,
        ws.frame1,
        ws.flow_01,
        ws.flow_10,
        ws.vis0,
        ws.vis1,
        ws.z_metric0,
        ws.z_metric1,
    );

    // 5. Synthesize 3 intermediate frames (4x 30->120fps interpolation: t = 0.25, 0.50, 0.75)
    const holes_25 = synthesizeAtTime(&ws, 0.25, params, ws.out_t25);
    const holes_50 = synthesizeAtTime(&ws, 0.50, params, ws.out_t50);
    const holes_75 = synthesizeAtTime(&ws, 0.75, params, ws.out_t75);
    const total_holes = holes_25 + holes_50 + holes_75;

    // 6. Verify flow-warped synthesis massively beats naive linear blending on t = 0.50
    const report = metrics.digestResults(
        ws.frame0,
        ws.frame1,
        ws.frame_gt_mid,
        ws.out_t25,
        ws.out_t50,
        ws.out_t75,
        ws.flow_01,
        ws.flow_10,
        ws.vis0,
        ws.vis1,
        total_holes,
    );

    // Must achieve at least 3x lower RGB MSE than ghosted linear frame blending!
    if (report.mse_interp_q8 * 3 >= report.mse_linear_q8) @trap();

    return report.digest;
}

export fn benchmark() u64 {
    return runPipeline() catch @trap();
}
