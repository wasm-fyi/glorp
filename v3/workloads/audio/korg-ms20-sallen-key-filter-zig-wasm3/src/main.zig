const std = @import("std");
const korg = @import("korg35.zig");

const Vec4 = korg.Vec4;
const SAMPLE_RATE: f32 = 48000.0;
const OVERSAMPLED_SR: f32 = SAMPLE_RATE * 2.0;
const BLOCK_SAMPLES: usize = 4096;

var g_input: [BLOCK_SAMPLES]Vec4 = undefined;
var g_output_lp: [BLOCK_SAMPLES]Vec4 = undefined;
var g_output_hp: [BLOCK_SAMPLES]Vec4 = undefined;

fn fnv1a64U32(h_in: u64, v: u32) u64 {
    var h = h_in ^ @as(u64, v);
    h *%= 1099511628211;
    return h;
}

/// Generate 4 polyphonic band-limited sawtooth + sub-square synth voices.
fn synthesizeQuadSaw(buf: *[BLOCK_SAMPLES]Vec4) void {
    const freqs = [4]f32{ 55.0, 82.41, 110.0, 146.83 };
    var phases = [4]f32{ 0.0, 0.17, 0.43, 0.71 };

    for (0..BLOCK_SAMPLES) |n| {
        var sample: [4]f32 = undefined;
        for (0..4) |v| {
            const dt = freqs[v] / SAMPLE_RATE;
            var p = phases[v];
            // Naive saw + PolyBLEP antialiasing
            var saw = 2.0 * p - 1.0;
            if (p < dt) {
                const t = p / dt;
                saw -= t + t - t * t - 1.0;
            } else if (p > 1.0 - dt) {
                const t = (p - 1.0) / dt;
                saw -= t * t + t + t + 1.0;
            }
            const sub: f32 = if (p < 0.5) 0.35 else -0.35;
            sample[v] = 0.65 * saw + sub;
            p += dt;
            if (p >= 1.0) p -= 1.0;
            phases[v] = p;
        }
        buf[n] = sample;
    }
}

export fn benchmark() u64 {
    // Bulk-memory zeroing + copying of audio buffers
    @memset(&g_output_lp, @as(Vec4, @splat(0.0)));
    @memset(&g_output_hp, @as(Vec4, @splat(0.0)));

    synthesizeQuadSaw(&g_input);
    @memcpy(&g_output_hp, &g_input);

    var filter = korg.KorgMs20DualFilter.init();
    var prev_x: Vec4 = @splat(0.0);
    var total_nr_iters: u64 = 0;

    for (0..BLOCK_SAMPLES) |n| {
        const frac = @as(f32, @floatFromInt(n)) / @as(f32, @floatFromInt(BLOCK_SAMPLES));

        // Exponential LPF cutoff sweep: 140 Hz -> 9500 Hz -> 320 Hz
        const sweep = if (frac < 0.5) frac * 2.0 else (1.0 - frac) * 2.0;
        const fc_lp_arr = [4]f32{
            140.0 + sweep * sweep * 9200.0,
            180.0 + sweep * sweep * 7800.0,
            220.0 + sweep * sweep * 6400.0,
            260.0 + sweep * sweep * 10500.0,
        };
        const fc_hp_arr = [4]f32{
            45.0 + sweep * 620.0,
            55.0 + sweep * 480.0,
            65.0 + sweep * 740.0,
            80.0 + sweep * 520.0,
        };

        var g_lp_arr: [4]f32 = undefined;
        var g_hp_arr: [4]f32 = undefined;
        for (0..4) |v| {
            g_lp_arr[v] = korg.tanApprox(std.math.pi * fc_lp_arr[v] / OVERSAMPLED_SR);
            g_hp_arr[v] = korg.tanApprox(std.math.pi * fc_hp_arr[v] / OVERSAMPLED_SR);
        }

        // Sweep resonance up to screaming MS-20 self-oscillation threshold (k = 1.96)
        const k_lp: Vec4 = .{ 1.55 + 0.41 * sweep, 1.40 + 0.52 * sweep, 1.65 + 0.30 * sweep, 1.25 + 0.65 * sweep };
        const k_hp: Vec4 = @splat(0.85 + 0.75 * sweep);

        const x_curr = g_input[n];
        const res = filter.processOversampled2x(prev_x, x_curr, g_hp_arr, k_hp, g_lp_arr, k_lp);
        prev_x = x_curr;
        g_output_lp[n] = res.lp;
        g_output_hp[n] = res.hp;
        total_nr_iters += res.nr_iters;
    }

    var h: u64 = 14695981039346656037;
    h = fnv1a64U32(h, @truncate(total_nr_iters));

    for (0..BLOCK_SAMPLES) |n| {
        const lp_arr: [4]f32 = g_output_lp[n];
        const hp_arr: [4]f32 = g_output_hp[n];
        for (0..4) |v| {
            // Check filter stability (no NaN/Inf blowup)
            if (!std.math.isFinite(lp_arr[v]) or !std.math.isFinite(hp_arr[v])) {
                return 0xDEAD0001;
            }
            const ql: i32 = @intFromFloat(std.math.clamp(lp_arr[v] * 16384.0, -32767.0, 32767.0));
            const qh: i32 = @intFromFloat(std.math.clamp(hp_arr[v] * 16384.0, -32767.0, 32767.0));
            h = fnv1a64U32(h, @bitCast(ql));
            h = fnv1a64U32(h, @bitCast(qh));
        }
    }

    return h;
}
