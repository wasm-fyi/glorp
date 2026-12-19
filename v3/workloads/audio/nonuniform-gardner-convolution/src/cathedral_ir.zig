const std = @import("std");
const math = std.math;
const fft_multi = @import("fft_multi.zig");

pub const SAMPLE_RATE: f32 = 24000.0; // 32768 taps = 1.365s dense Gothic Cathedral tail
pub const IR_LEN: usize = 32768;
pub const HEAD_LEN: usize = 64;

pub const TIER0_PARTS: usize = 3; // [64..256),    B=64,   N=128
pub const TIER1_PARTS: usize = 2; // [256..512),   B=128,  N=256
pub const TIER2_PARTS: usize = 2; // [512..1024),  B=256,  N=512
pub const TIER3_PARTS: usize = 2; // [1024..2048), B=512,  N=1024
pub const TIER4_PARTS: usize = 30; // [2048..32768), B=1024, N=2048

pub extern "ir_cache" fn ir_cache_reset() void;
pub extern "ir_cache" fn ir_cache_store_part(
    tier: i32,
    ch: u64,
    part: u64,
    fft_n: u64,
    src_re: [*]const f32,
    src_im: [*]const f32,
) void;
pub extern "ir_cache" fn ir_cache_store_raw(ch: u64, src_ptr: [*]const f32, num_floats: u64) void;
pub extern "ir_cache" fn ir_cache_load_raw_sample(ch: u64, idx: u64) f32;
pub extern "ir_cache" fn ir_cache_cma(
    tier: i32,
    ch: u64,
    part: u64,
    fft_n: u64,
    fdl_re: [*]const f32,
    fdl_im: [*]const f32,
    acc_re: [*]f32,
    acc_im: [*]f32,
) void;

pub const CathedralIRSummary = struct {
    head_ir: [2][HEAD_LEN]f32,
    total_energy_l: f32,
    total_energy_r: f32,
    partitions_uploaded: u32,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randSigned(state: *u64) f32 {
    const u = splitmix64(state) >> 40;
    return (@as(f32, @floatFromInt(u)) * (1.0 / 8388608.0)) - 1.0;
}

/// First-order Schroeder allpass diffuser for stone-vault dispersion.
const Allpass = struct {
    buf: []f32,
    pos: usize,
    g: f32,

    fn process(self: *Allpass, x: f32) f32 {
        const delayed = self.buf[self.pos];
        const v = x - self.g * delayed;
        self.buf[self.pos] = v;
        self.pos += 1;
        if (self.pos >= self.buf.len) self.pos = 0;
        return delayed + self.g * v;
    }
};

fn uploadTier(
    fft_engine: *const fft_multi.MultiFft,
    ir: *const [2][IR_LEN]f32,
    tier_id: i32,
    base_offset: usize,
    comptime block_b: usize,
    num_parts: usize,
    scratch_re: *[fft_multi.MAX_FFT_SIZE]f32,
    scratch_im: *[fft_multi.MAX_FFT_SIZE]f32,
) u32 {
    const fft_n: usize = block_b * 2;
    var uploaded: u32 = 0;
    for (0..num_parts) |p| {
        const start = base_offset + p * block_b;
        for (0..2) |ch| {
            @memcpy(scratch_re[0..block_b], ir[ch][start .. start + block_b]);
            @memset(scratch_re[block_b..fft_n], 0.0);
            @memset(scratch_im[0..fft_n], 0.0);
            fft_engine.forward(scratch_re, scratch_im, fft_n);
            ir_cache_store_part(
                tier_id,
                @intCast(ch),
                @intCast(p),
                @intCast(fft_n),
                scratch_re,
                scratch_im,
            );
            uploaded += 1;
        }
    }
    return uploaded;
}

/// Synthesize a realistic 32,768-tap stereo Gothic Cathedral Room Impulse Response
/// and partition it across all 5 Gardner FFT tiers into the isolated 64-bit `$ir_cache`.
pub fn buildCathedralIR(
    alloc: std.mem.Allocator,
    fft_engine: *const fft_multi.MultiFft,
) !CathedralIRSummary {
    ir_cache_reset();

    const ir = try alloc.create([2][IR_LEN]f32);
    @memset(&ir[0], 0.0);
    @memset(&ir[1], 0.0);

    // 1. Direct arrival (zero-latency tap 0) + 18 discrete Gothic stone-vault early reflections
    ir[0][0] = 0.62;
    ir[1][0] = 0.60;

    const EarlyTap = struct { delay_l: usize, delay_r: usize, amp_l: f32, amp_r: f32, damp: f32 };
    const early_taps = [_]EarlyTap{
        .{ .delay_l = 18, .delay_r = 21, .amp_l = 0.28, .amp_r = 0.25, .damp = 0.12 },
        .{ .delay_l = 37, .delay_r = 34, .amp_l = -0.22, .amp_r = -0.24, .damp = 0.15 },
        .{ .delay_l = 58, .delay_r = 63, .amp_l = 0.19, .amp_r = 0.17, .damp = 0.18 },
        .{ .delay_l = 95, .delay_r = 89, .amp_l = 0.17, .amp_r = -0.16, .damp = 0.20 },
        .{ .delay_l = 142, .delay_r = 151, .amp_l = -0.15, .amp_r = 0.16, .damp = 0.22 },
        .{ .delay_l = 211, .delay_r = 199, .amp_l = 0.14, .amp_r = 0.13, .damp = 0.24 },
        .{ .delay_l = 289, .delay_r = 307, .amp_l = -0.12, .amp_r = -0.11, .damp = 0.26 },
        .{ .delay_l = 383, .delay_r = 367, .amp_l = 0.11, .amp_r = -0.12, .damp = 0.28 },
        .{ .delay_l = 491, .delay_r = 509, .amp_l = -0.10, .amp_r = 0.09, .damp = 0.30 },
        .{ .delay_l = 617, .delay_r = 601, .amp_l = 0.095, .amp_r = 0.090, .damp = 0.32 },
        .{ .delay_l = 773, .delay_r = 797, .amp_l = -0.085, .amp_r = -0.080, .damp = 0.34 },
        .{ .delay_l = 941, .delay_r = 919, .amp_l = 0.080, .amp_r = -0.075, .damp = 0.36 },
        .{ .delay_l = 1153, .delay_r = 1181, .amp_l = -0.072, .amp_r = 0.070, .damp = 0.38 },
        .{ .delay_l = 1427, .delay_r = 1399, .amp_l = 0.065, .amp_r = 0.062, .damp = 0.40 },
        .{ .delay_l = 1741, .delay_r = 1777, .amp_l = -0.058, .amp_r = -0.055, .damp = 0.42 },
        .{ .delay_l = 2113, .delay_r = 2089, .amp_l = 0.050, .amp_r = -0.048, .damp = 0.44 },
        .{ .delay_l = 2621, .delay_r = 2659, .amp_l = -0.044, .amp_r = 0.042, .damp = 0.46 },
        .{ .delay_l = 3253, .delay_r = 3217, .amp_l = 0.038, .amp_r = 0.036, .damp = 0.48 },
    };

    for (early_taps) |tap| {
        const w0 = 1.0 - tap.damp;
        const w1 = tap.damp * 0.68;
        const w2 = tap.damp * 0.32;
        ir[0][tap.delay_l] += tap.amp_l * w0;
        ir[0][tap.delay_l + 1] += tap.amp_l * w1;
        ir[0][tap.delay_l + 2] += tap.amp_l * w2;
        ir[1][tap.delay_r] += tap.amp_r * w0;
        ir[1][tap.delay_r + 1] += tap.amp_r * w1;
        ir[1][tap.delay_r + 2] += tap.amp_r * w2;
    }

    // 2. Three-band RT60 diffuse Cathedral reverberation tail (bass 3.1s, mid 2.2s, treble 1.05s)
    //    filtered through cascaded Schroeder allpass diffusers for lush spatial envelopment
    var ap_buf_l1: [113]f32 = @splat(0.0);
    var ap_buf_l2: [241]f32 = @splat(0.0);
    var ap_buf_r1: [127]f32 = @splat(0.0);
    var ap_buf_r2: [257]f32 = @splat(0.0);

    var ap_l1 = Allpass{ .buf = &ap_buf_l1, .pos = 0, .g = 0.62 };
    var ap_l2 = Allpass{ .buf = &ap_buf_l2, .pos = 0, .g = 0.56 };
    var ap_r1 = Allpass{ .buf = &ap_buf_r1, .pos = 0, .g = 0.61 };
    var ap_r2 = Allpass{ .buf = &ap_buf_r2, .pos = 0, .g = 0.57 };

    // Exponential per-sample decay multipliers: exp(-6.907755 / (RT60 * fs))
    const decay_lo: f32 = @exp(-6.907755 / (3.1 * SAMPLE_RATE));
    const decay_mid: f32 = @exp(-6.907755 / (2.2 * SAMPLE_RATE));
    const decay_hi: f32 = @exp(-6.907755 / (1.05 * SAMPLE_RATE));

    var env_lo: f32 = 1.0;
    var env_mid: f32 = 1.0;
    var env_hi: f32 = 1.0;

    var lp_lo_l: f32 = 0.0;
    var lp_lo_r: f32 = 0.0;
    var lp_mid_l: f32 = 0.0;
    var lp_mid_r: f32 = 0.0;
    var rng: u64 = 0xcafe_babe_1995_0064;

    const tail_start: usize = 160;
    for (tail_start..IR_LEN) |n| {
        const nl = randSigned(&rng);
        const nr = randSigned(&rng);

        // 3-band crossover splitting noise into bass, mid, treble
        lp_lo_l = 0.075 * nl + 0.925 * lp_lo_l;
        lp_lo_r = 0.075 * nr + 0.925 * lp_lo_r;
        lp_mid_l = 0.34 * nl + 0.66 * lp_mid_l;
        lp_mid_r = 0.34 * nr + 0.66 * lp_mid_r;

        const band_lo_l = lp_lo_l * env_lo;
        const band_lo_r = lp_lo_r * env_lo;
        const band_mid_l = (lp_mid_l - lp_lo_l) * env_mid;
        const band_mid_r = (lp_mid_r - lp_lo_r) * env_mid;
        const band_hi_l = (nl - lp_mid_l) * env_hi;
        const band_hi_r = (nr - lp_mid_r) * env_hi;

        // Smooth onset ramp & final fade-out window so IR terminates cleanly at IR_LEN
        const onset = @min(1.0, @as(f32, @floatFromInt(n - tail_start)) / 420.0);
        const fade_out = if (n > IR_LEN - 512)
            @as(f32, @floatFromInt(IR_LEN - n)) / 512.0
        else
            1.0;
        const gain = 0.042 * onset * fade_out;

        const raw_l = (0.55 * band_lo_l + 0.72 * band_mid_l + 0.35 * band_hi_l) * gain;
        const raw_r = (0.55 * band_lo_r + 0.72 * band_mid_r + 0.35 * band_hi_r) * gain;

        // Diffuse through 2-stage allpass chain with subtle stereo cross-blend
        const d_l = ap_l2.process(ap_l1.process(raw_l));
        const d_r = ap_r2.process(ap_r1.process(raw_r));
        ir[0][n] += 0.88 * d_l + 0.12 * d_r;
        ir[1][n] += 0.88 * d_r + 0.12 * d_l;

        env_lo *= decay_lo;
        env_mid *= decay_mid;
        env_hi *= decay_hi;
    }

    // 3. Archive raw stereo Cathedral IR in `$ir_cache` and compute total energies
    ir_cache_store_raw(0, &ir[0], IR_LEN);
    ir_cache_store_raw(1, &ir[1], IR_LEN);

    var summary = CathedralIRSummary{
        .head_ir = undefined,
        .total_energy_l = 0.0,
        .total_energy_r = 0.0,
        .partitions_uploaded = 0,
    };
    @memcpy(&summary.head_ir[0], ir[0][0..HEAD_LEN]);
    @memcpy(&summary.head_ir[1], ir[1][0..HEAD_LEN]);

    for (0..IR_LEN) |n| {
        summary.total_energy_l += ir[0][n] * ir[0][n];
        summary.total_energy_r += ir[1][n] * ir[1][n];
    }

    // 4. Partition & FFT-transform all 5 Gardner tiers into `$ir_cache`
    var scratch_re: [fft_multi.MAX_FFT_SIZE]f32 = undefined;
    var scratch_im: [fft_multi.MAX_FFT_SIZE]f32 = undefined;

    summary.partitions_uploaded += uploadTier(fft_engine, ir, 0, 64, 64, TIER0_PARTS, &scratch_re, &scratch_im);
    summary.partitions_uploaded += uploadTier(fft_engine, ir, 1, 256, 128, TIER1_PARTS, &scratch_re, &scratch_im);
    summary.partitions_uploaded += uploadTier(fft_engine, ir, 2, 512, 256, TIER2_PARTS, &scratch_re, &scratch_im);
    summary.partitions_uploaded += uploadTier(fft_engine, ir, 3, 1024, 512, TIER3_PARTS, &scratch_re, &scratch_im);
    summary.partitions_uploaded += uploadTier(fft_engine, ir, 4, 2048, 1024, TIER4_PARTS, &scratch_re, &scratch_im);

    return summary;
}
