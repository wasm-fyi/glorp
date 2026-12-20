const std = @import("std");
const mat = @import("matrix.zig");
const lion = @import("lion.zig");
const muon = @import("muon.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

const BATCH: usize = 48;
const IN_DIM: usize = 32;
const HID_DIM: usize = 64;
const OUT_DIM: usize = 8;
const STEPS: usize = 12;

const Network = struct {
    // Hidden 2D weights optimized by Muon
    w1: []f32, // [HID_DIM x IN_DIM]
    w2: []f32, // [HID_DIM x HID_DIM]
    m1: []f32,
    m2: []f32,
    g_w1: []f32,
    g_w2: []f32,

    // Biases + output head optimized by Lion
    b1: []f32,
    b2: []f32,
    w3: []f32, // [OUT_DIM x HID_DIM]
    b3: []f32,
    lm_b1: []f32,
    lm_b2: []f32,
    lm_w3: []f32,
    lm_b3: []f32,
    g_b1: []f32,
    g_b2: []f32,
    g_w3: []f32,
    g_b3: []f32,

    // Activations & backward buffers
    h1_pre: []f32,
    h1: []f32,
    h2_pre: []f32,
    h2: []f32,
    logits: []f32,
    probs: []f32,
    d_logits: []f32,
    d_h2: []f32,
    d_h2_pre: []f32,
    d_h1: []f32,
    d_h1_pre: []f32,

    fn init(alloc: std.mem.Allocator) !Network {
        var rng = mat.Rng.init(0x1104_3004_55AA_7788);
        const w1 = try alloc.alloc(f32, HID_DIM * IN_DIM);
        const w2 = try alloc.alloc(f32, HID_DIM * HID_DIM);
        const w3 = try alloc.alloc(f32, OUT_DIM * HID_DIM);

        const s1 = @sqrt(2.0 / @as(f32, @floatFromInt(IN_DIM)));
        const s2 = @sqrt(2.0 / @as(f32, @floatFromInt(HID_DIM)));
        for (w1) |*v| v.* = rng.nextSigned(s1);
        for (w2) |*v| v.* = rng.nextSigned(s2);
        for (w3) |*v| v.* = rng.nextSigned(s2);

        const b1 = try alloc.alloc(f32, HID_DIM);
        const b2 = try alloc.alloc(f32, HID_DIM);
        const b3 = try alloc.alloc(f32, OUT_DIM);
        @memset(b1, 0.0);
        @memset(b2, 0.0);
        @memset(b3, 0.0);

        const m1 = try alloc.alloc(f32, HID_DIM * IN_DIM);
        const m2 = try alloc.alloc(f32, HID_DIM * HID_DIM);
        const lm_b1 = try alloc.alloc(f32, HID_DIM);
        const lm_b2 = try alloc.alloc(f32, HID_DIM);
        const lm_w3 = try alloc.alloc(f32, OUT_DIM * HID_DIM);
        const lm_b3 = try alloc.alloc(f32, OUT_DIM);
        @memset(m1, 0.0);
        @memset(m2, 0.0);
        @memset(lm_b1, 0.0);
        @memset(lm_b2, 0.0);
        @memset(lm_w3, 0.0);
        @memset(lm_b3, 0.0);

        return .{
            .w1 = w1,
            .w2 = w2,
            .m1 = m1,
            .m2 = m2,
            .g_w1 = try alloc.alloc(f32, HID_DIM * IN_DIM),
            .g_w2 = try alloc.alloc(f32, HID_DIM * HID_DIM),
            .b1 = b1,
            .b2 = b2,
            .w3 = w3,
            .b3 = b3,
            .lm_b1 = lm_b1,
            .lm_b2 = lm_b2,
            .lm_w3 = lm_w3,
            .lm_b3 = lm_b3,
            .g_b1 = try alloc.alloc(f32, HID_DIM),
            .g_b2 = try alloc.alloc(f32, HID_DIM),
            .g_w3 = try alloc.alloc(f32, OUT_DIM * HID_DIM),
            .g_b3 = try alloc.alloc(f32, OUT_DIM),
            .h1_pre = try alloc.alloc(f32, BATCH * HID_DIM),
            .h1 = try alloc.alloc(f32, BATCH * HID_DIM),
            .h2_pre = try alloc.alloc(f32, BATCH * HID_DIM),
            .h2 = try alloc.alloc(f32, BATCH * HID_DIM),
            .logits = try alloc.alloc(f32, BATCH * OUT_DIM),
            .probs = try alloc.alloc(f32, BATCH * OUT_DIM),
            .d_logits = try alloc.alloc(f32, BATCH * OUT_DIM),
            .d_h2 = try alloc.alloc(f32, BATCH * HID_DIM),
            .d_h2_pre = try alloc.alloc(f32, BATCH * HID_DIM),
            .d_h1 = try alloc.alloc(f32, BATCH * HID_DIM),
            .d_h1_pre = try alloc.alloc(f32, BATCH * HID_DIM),
        };
    }
};

fn forwardAndLoss(net: *Network, x: []const f32, labels: []const u8) f32 {
    // Layer 1: h1_pre = x * w1^T + b1  (using row-major w1 [HID x IN]: h1_pre[b, h] = dot(x[b], w1[h]) + b1[h])
    for (0..BATCH) |b| {
        const xb = x[b * IN_DIM .. (b + 1) * IN_DIM];
        for (0..HID_DIM) |h| {
            const pre = mat.dotSimd(xb, net.w1[h * IN_DIM .. (h + 1) * IN_DIM]) + net.b1[h];
            net.h1_pre[b * HID_DIM + h] = pre;
            // SiLU activation: x * sigmoid(x)
            const sig = 1.0 / (1.0 + @exp(-std.math.clamp(pre, -16.0, 16.0)));
            net.h1[b * HID_DIM + h] = pre * sig;
        }
    }

    // Layer 2 (residual): h2 = SiLU(h1 * w2^T + b2) + h1
    for (0..BATCH) |b| {
        const h1b = net.h1[b * HID_DIM .. (b + 1) * HID_DIM];
        for (0..HID_DIM) |h| {
            const pre = mat.dotSimd(h1b, net.w2[h * HID_DIM .. (h + 1) * HID_DIM]) + net.b2[h];
            net.h2_pre[b * HID_DIM + h] = pre;
            const sig = 1.0 / (1.0 + @exp(-std.math.clamp(pre, -16.0, 16.0)));
            net.h2[b * HID_DIM + h] = pre * sig + h1b[h];
        }
    }

    // Output logits + cross-entropy loss
    var loss_sum: f32 = 0.0;
    for (0..BATCH) |b| {
        const h2b = net.h2[b * HID_DIM .. (b + 1) * HID_DIM];
        var max_l: f32 = -std.math.inf(f32);
        for (0..OUT_DIM) |c| {
            const l = mat.dotSimd(h2b, net.w3[c * HID_DIM .. (c + 1) * HID_DIM]) + net.b3[c];
            net.logits[b * OUT_DIM + c] = l;
            if (l > max_l) max_l = l;
        }
        var sum_exp: f32 = 0.0;
        for (0..OUT_DIM) |c| {
            const e = @exp(net.logits[b * OUT_DIM + c] - max_l);
            net.probs[b * OUT_DIM + c] = e;
            sum_exp += e;
        }
        const inv_s = 1.0 / sum_exp;
        for (0..OUT_DIM) |c| {
            net.probs[b * OUT_DIM + c] *= inv_s;
        }
        const target = labels[b];
        const p_t = @max(net.probs[b * OUT_DIM + target], 1e-7);
        loss_sum += -@log(p_t);
    }
    return loss_sum / @as(f32, @floatFromInt(BATCH));
}

fn backward(net: *Network, x: []const f32, labels: []const u8) void {
    const inv_b: f32 = 1.0 / @as(f32, @floatFromInt(BATCH));

    @memset(net.g_w3, 0.0);
    @memset(net.g_b3, 0.0);
    @memset(net.g_w2, 0.0);
    @memset(net.g_b2, 0.0);
    @memset(net.g_w1, 0.0);
    @memset(net.g_b1, 0.0);

    for (0..BATCH) |b| {
        const tgt = labels[b];
        for (0..OUT_DIM) |c| {
            const target_ind: f32 = if (c == tgt) 1.0 else 0.0;
            const dl = (net.probs[b * OUT_DIM + c] - target_ind) * inv_b;
            net.d_logits[b * OUT_DIM + c] = dl;
            net.g_b3[c] += dl;
        }
    }

    // g_w3 += d_logits^T * h2 ; d_h2 = d_logits * w3
    mat.gemmTN(net.d_logits, net.h2, net.g_w3, BATCH, OUT_DIM, HID_DIM);
    mat.gemmNN(net.d_logits, net.w3, net.d_h2, BATCH, OUT_DIM, HID_DIM, 1.0, 0.0);

    // Backprop through Layer 2 SiLU + residual
    for (0..BATCH) |b| {
        for (0..HID_DIM) |h| {
            const pre = net.h2_pre[b * HID_DIM + h];
            const sig = 1.0 / (1.0 + @exp(-std.math.clamp(pre, -16.0, 16.0)));
            const d_silu = sig * (1.0 + pre * (1.0 - sig));
            const dh = net.d_h2[b * HID_DIM + h];
            const dp = dh * d_silu;
            net.d_h2_pre[b * HID_DIM + h] = dp;
            net.g_b2[h] += dp;
        }
    }

    mat.gemmTN(net.d_h2_pre, net.h1, net.g_w2, BATCH, HID_DIM, HID_DIM);
    // d_h1 = d_h2 (residual) + d_h2_pre * w2
    @memcpy(net.d_h1, net.d_h2);
    mat.gemmNN(net.d_h2_pre, net.w2, net.d_h1, BATCH, HID_DIM, HID_DIM, 1.0, 1.0);

    // Backprop through Layer 1 SiLU
    for (0..BATCH) |b| {
        for (0..HID_DIM) |h| {
            const pre = net.h1_pre[b * HID_DIM + h];
            const sig = 1.0 / (1.0 + @exp(-std.math.clamp(pre, -16.0, 16.0)));
            const d_silu = sig * (1.0 + pre * (1.0 - sig));
            const dp = net.d_h1[b * HID_DIM + h] * d_silu;
            net.d_h1_pre[b * HID_DIM + h] = dp;
            net.g_b1[h] += dp;
        }
    }
    mat.gemmTN(net.d_h1_pre, x, net.g_w1, BATCH, HID_DIM, IN_DIM);
}

const TrainSummary = struct {
    loss_start: f32,
    loss_end: f32,
    ortho_err_sum: f32,
    sign_energy_sum: f32,
};

fn trainStepsTail(
    step: usize,
    net: *Network,
    x: []const f32,
    labels: []const u8,
    ws: *muon.MuonWorkspace,
    muon_cfg: muon.MuonConfig,
    lion_cfg: lion.LionConfig,
    summary: *TrainSummary,
) void {
    if (step >= STEPS) return;

    const loss = forwardAndLoss(net, x, labels);
    backward(net, x, labels);

    const oe1 = muon.muonStep(net.w1, net.g_w1, net.m1, HID_DIM, IN_DIM, muon_cfg, ws);
    const oe2 = muon.muonStep(net.w2, net.g_w2, net.m2, HID_DIM, HID_DIM, muon_cfg, ws);
    const se_b1 = lion.lionStep(net.b1, net.g_b1, net.lm_b1, lion_cfg);
    const se_b2 = lion.lionStep(net.b2, net.g_b2, net.lm_b2, lion_cfg);
    const se_w3 = lion.lionStep(net.w3, net.g_w3, net.lm_w3, lion_cfg);
    const se_b3 = lion.lionStep(net.b3, net.g_b3, net.lm_b3, lion_cfg);

    if (step == 0) summary.loss_start = loss;
    summary.loss_end = loss;
    summary.ortho_err_sum += oe1 + oe2;
    summary.sign_energy_sum += se_b1 + se_b2 + se_w3 + se_b3;

    return @call(.always_tail, trainStepsTail, .{
        step + 1,
        net,
        x,
        labels,
        ws,
        muon_cfg,
        lion_cfg,
        summary,
    });
}

inline fn quantizeF32(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const clamped = std.math.clamp(v * 1000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var net = Network.init(alloc) catch return 0;
    var ws = muon.MuonWorkspace.init(alloc, HID_DIM * HID_DIM, HID_DIM) catch return 0;

    const x = alloc.alloc(f32, BATCH * IN_DIM) catch return 0;
    const labels = alloc.alloc(u8, BATCH) catch return 0;

    var data_rng = mat.Rng.init(0xDA7A_BEEF_1234_5678);
    for (0..BATCH) |b| {
        const cls: u8 = @intCast(b % OUT_DIM);
        labels[b] = cls;
        const c_f: f32 = @floatFromInt(cls);
        for (0..IN_DIM) |d| {
            const d_f: f32 = @floatFromInt(d);
            const signal = @sin(0.45 * (c_f + 1.0) + 0.25 * d_f);
            x[b * IN_DIM + d] = signal + data_rng.nextSigned(0.25);
        }
    }

    var summary = TrainSummary{
        .loss_start = 0.0,
        .loss_end = 0.0,
        .ortho_err_sum = 0.0,
        .sign_energy_sum = 0.0,
    };
    trainStepsTail(
        0,
        &net,
        x,
        labels,
        &ws,
        .{ .lr = 0.045, .momentum = 0.92, .weight_decay = 0.01, .ns_steps = 5, .nesterov = true },
        .{ .lr = 0.008, .beta1 = 0.9, .beta2 = 0.99, .weight_decay = 0.01 },
        &summary,
    );

    const final_loss = forwardAndLoss(&net, x, labels);

    var hasher = std.crypto.hash.Blake3.init(.{});
    var telemetry = [_]i32{
        quantizeF32(summary.loss_start),
        quantizeF32(summary.loss_end),
        quantizeF32(final_loss),
        quantizeF32(summary.ortho_err_sum),
        quantizeF32(summary.sign_energy_sum),
    };
    hasher.update(std.mem.sliceAsBytes(&telemetry));

    var q_buf: [HID_DIM]i32 = undefined;
    for (0..HID_DIM) |i| {
        q_buf[i] = quantizeF32(net.w2[i * HID_DIM + (i * 7) % HID_DIM]);
    }
    hasher.update(std.mem.sliceAsBytes(&q_buf));

    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.mem.readInt(u64, out[0..8], .little);
}
