const std = @import("std");
const fft = @import("fft.zig");

extern "aec_mem" fn aec_mem_reset(init_cov: f32) void;
extern "aec_mem" fn aec_mem_store_fdl(slot: u64, re_ptr: u64, im_ptr: u64) void;
extern "aec_mem" fn aec_mem_predict_echo(head_slot: u64, num_parts: u64, out_re: u64, out_im: u64) void;
extern "aec_mem" fn aec_mem_kalman_denom(head_slot: u64, num_parts: u64, meas_r_ptr: u64, denom_out_ptr: u64) void;
extern "aec_mem" fn aec_mem_kalman_grad(
    p: u64,
    slot: u64,
    err_re: u64,
    err_im: u64,
    denom_ptr: u64,
    proc_q: f32,
    a2: f32,
    grad_re: u64,
    grad_im: u64,
) void;
extern "aec_mem" fn aec_mem_commit_weight(p: u64, a_trans: f32, grad_re: u64, grad_im: u64) void;

pub const HOP_N: usize = 256;
pub const FFT_N: usize = fft.FFT_N;
pub const NUM_PARTS: usize = 8;
pub const NUM_FRAMES: usize = 64;
pub const SAMPLE_RATE: f32 = 16000.0;
pub const TOTAL_SAMPLES: usize = NUM_FRAMES * HOP_N;
pub const RIR_LEN: usize = 1536;

pub const AecMetrics = struct {
    erle_single_talk_db: f32,
    double_talk_preserved_rms: f32,
    residual_checksum: u64,
};

pub fn runKalmanAec(alloc: std.mem.Allocator) !AecMetrics {
    const fft_ctx = try alloc.create(fft.Fft512);
    fft_ctx.* = fft.Fft512.init();

    const far = try alloc.alloc(f32, TOTAL_SAMPLES);
    const mic = try alloc.alloc(f32, TOTAL_SAMPLES);
    const near_gt = try alloc.alloc(f32, TOTAL_SAMPLES);
    const echo_only = try alloc.alloc(f32, TOTAL_SAMPLES);
    const out_clean = try alloc.alloc(f32, TOTAL_SAMPLES);
    const rir = try alloc.alloc(f32, RIR_LEN);

    // 1. Construct realistic room impulse response (direct + early reflections + diffuse tail)
    @memset(rir, 0.0);
    rir[24] = 0.52;
    rir[78] = -0.31;
    rir[165] = 0.22;
    rir[310] = -0.15;
    rir[540] = 0.11;
    rir[880] = -0.065;
    var rng: u32 = 0x243f6a88;
    for (40..RIR_LEN) |n| {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        const w: f32 = @as(f32, @floatFromInt(@as(i32, @intCast(rng & 0xffff)) - 32768)) / 32768.0;
        const decay = std.math.exp(-@as(f32, @floatFromInt(n)) / 320.0);
        rir[n] += 0.035 * w * decay;
    }

    // 2. Synthesize far-end speech-like excitation + near-end double-talk segment (frames 36..50)
    const two_pi: f32 = 2.0 * std.math.pi;
    for (0..TOTAL_SAMPLES) |n| {
        const t = @as(f32, @floatFromInt(n)) / SAMPLE_RATE;
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        const w: f32 = @as(f32, @floatFromInt(@as(i32, @intCast(rng & 0xffff)) - 32768)) / 32768.0;

        // Modulated multi-formant far-end speech + broadband component for spectral richness
        const env = 0.65 + 0.35 * std.math.sin(two_pi * 3.2 * t);
        far[n] = env * (0.42 * std.math.sin(two_pi * 240.0 * t) +
            0.28 * std.math.sin(two_pi * 620.0 * t) +
            0.18 * std.math.sin(two_pi * 1450.0 * t) +
            0.22 * w);

        const frame_idx = n / HOP_N;
        if (frame_idx >= 36 and frame_idx < 52) {
            near_gt[n] = 0.45 * std.math.sin(two_pi * 410.0 * t) +
                0.25 * std.math.sin(two_pi * 920.0 * t);
        } else {
            near_gt[n] = 0.0;
        }
    }

    // Convolve far-end with acoustic room impulse response to obtain microphone signal
    for (0..TOTAL_SAMPLES) |n| {
        var e: f32 = 0.0;
        const max_k = @min(n + 1, RIR_LEN);
        for (0..max_k) |k| {
            e += rir[k] * far[n - k];
        }
        echo_only[n] = e;
        mic[n] = e + near_gt[n] + 0.0015 * far[(n * 7) % TOTAL_SAMPLES];
    }

    // 3. Reset secondary memory64 FDL & Kalman state covariance
    aec_mem_reset(0.08);

    // Aligned buffers in primary memory for SIMD & overlap-save FFT
    const x_re = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const x_im = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const y_re = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const y_im = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const err_re = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const err_im = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const meas_r = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const denom = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const grad_re = try alloc.alignedAlloc(f32, .@"16", FFT_N);
    const grad_im = try alloc.alignedAlloc(f32, .@"16", FFT_N);

    var far_overlap: [HOP_N]f32 = @splat(0.0);
    var smoothed_err_psd: [FFT_N]f32 = @splat(1e-4);
    var smoothed_echo_psd: [FFT_N]f32 = @splat(1e-4);

    const a_trans: f32 = 0.9992;
    const a2: f32 = a_trans * a_trans;
    const proc_q: f32 = 1.2e-5;

    var single_echo_pow: f64 = 0.0;
    var single_err_pow: f64 = 0.0;
    var dt_out_pow: f64 = 0.0;

    // 4. Frame-by-frame Partitioned Frequency-Domain Kalman AEC loop
    for (0..NUM_FRAMES) |f| {
        const base = f * HOP_N;

        // Overlap-save input block: [prev 256 samples | current 256 samples]
        for (0..HOP_N) |i| {
            x_re[i] = far_overlap[i];
            x_re[HOP_N + i] = far[base + i];
            far_overlap[i] = far[base + i];
        }
        @memset(x_im, 0.0);
        fft_ctx.forward(@ptrCast(x_re.ptr), @ptrCast(x_im.ptr));

        const head_slot: u64 = f % NUM_PARTS;
        aec_mem_store_fdl(head_slot, @intFromPtr(x_re.ptr), @intFromPtr(x_im.ptr));

        // Predict echo in frequency domain across all P=8 partitions in secondary memory
        aec_mem_predict_echo(head_slot, NUM_PARTS, @intFromPtr(y_re.ptr), @intFromPtr(y_im.ptr));
        fft_ctx.inverse(@ptrCast(y_re.ptr), @ptrCast(y_im.ptr));

        // Form overlap-save time-domain error e[n] = d[n] - y_hat[n] (valid in second half HOP_N..FFT_N)
        @memset(err_re[0..HOP_N], 0.0);
        @memset(err_im, 0.0);
        for (0..HOP_N) |i| {
            const e = mic[base + i] - y_re[HOP_N + i];
            err_re[HOP_N + i] = e;
            out_clean[base + i] = e;
        }
        fft_ctx.forward(@ptrCast(err_re.ptr), @ptrCast(err_im.ptr));

        // Estimate double-talk-robust measurement noise covariance Psi_ss(k) + residual suppressor
        for (0..FFT_N) |k| {
            const e2 = err_re[k] * err_re[k] + err_im[k] * err_im[k];
            const y2 = y_re[k] * y_re[k] + y_im[k] * y_im[k];
            smoothed_err_psd[k] = 0.72 * smoothed_err_psd[k] + 0.28 * e2;
            smoothed_echo_psd[k] = 0.75 * smoothed_echo_psd[k] + 0.25 * y2;
            // Measurement noise floor increases naturally during double-talk -> slows Kalman step!
            meas_r[k] = @max(smoothed_err_psd[k] * 1.15 + 1.0e-4, 1.0e-5);
        }

        // Compute diagonalized Kalman denominator in memory64 + relaxed-SIMD
        aec_mem_kalman_denom(head_slot, NUM_PARTS, @intFromPtr(meas_r.ptr), @intFromPtr(denom.ptr));

        // Partitioned gradient update + overlap-save constraint projection (zero upper half!)
        for (0..NUM_PARTS) |p| {
            const slot = (head_slot + NUM_PARTS - p) % NUM_PARTS;
            aec_mem_kalman_grad(
                p,
                slot,
                @intFromPtr(err_re.ptr),
                @intFromPtr(err_im.ptr),
                @intFromPtr(denom.ptr),
                proc_q,
                a2,
                @intFromPtr(grad_re.ptr),
                @intFromPtr(grad_im.ptr),
            );
            fft_ctx.inverse(@ptrCast(grad_re.ptr), @ptrCast(grad_im.ptr));
            // MDF gradient constraint: zero tail [HOP_N..FFT_N] to enforce linear convolution
            @memset(grad_re[HOP_N..FFT_N], 0.0);
            @memset(grad_im, 0.0);
            fft_ctx.forward(@ptrCast(grad_re.ptr), @ptrCast(grad_im.ptr));
            aec_mem_commit_weight(p, a_trans, @intFromPtr(grad_re.ptr), @intFromPtr(grad_im.ptr));
        }

        // Spectral residual echo suppression post-filter on residual err_re/err_im
        for (0..FFT_N) |k| {
            const e2 = err_re[k] * err_re[k] + err_im[k] * err_im[k];
            const res_echo = 0.35 * smoothed_echo_psd[k];
            const wiener_g = @max(e2 / (e2 + res_echo + 1e-6), 0.12);
            err_re[k] *= wiener_g;
            err_im[k] *= wiener_g;
        }
        fft_ctx.inverse(@ptrCast(err_re.ptr), @ptrCast(err_im.ptr));
        for (0..HOP_N) |i| {
            const cleaned = err_re[HOP_N + i];
            out_clean[base + i] = cleaned;

            if (f >= 20 and f < 36) {
                single_echo_pow += @as(f64, echo_only[base + i] * echo_only[base + i]);
                single_err_pow += @as(f64, cleaned * cleaned);
            } else if (f >= 36 and f < 52) {
                dt_out_pow += @as(f64, cleaned * cleaned);
            }
        }
    }

    const erle_db: f32 = @floatCast(10.0 * std.math.log10((single_echo_pow + 1e-9) / (single_err_pow + 1e-9)));
    const dt_rms: f32 = @floatCast(std.math.sqrt(dt_out_pow / @as(f64, 16 * HOP_N)));

    var b3 = std.crypto.hash.Blake3.init(.{});
    b3.update(std.mem.sliceAsBytes(out_clean));
    var digest: [32]u8 = undefined;
    b3.final(&digest);

    var h = std.mem.readInt(u64, digest[0..8], .little);
    h = (h ^ std.mem.readInt(u64, digest[8..16], .little)) *% 1099511628211;
    const q_erle: u64 = @intCast(@as(i64, @intFromFloat(erle_db * 100.0)));
    const q_dt: u64 = @intCast(@as(i64, @intFromFloat(dt_rms * 10000.0)));
    h = (h ^ q_erle) *% 1099511628211;
    h = (h ^ q_dt) *% 1099511628211;

    return .{
        .erle_single_talk_db = erle_db,
        .double_talk_preserved_rms = dt_rms,
        .residual_checksum = h,
    };
}
