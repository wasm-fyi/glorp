const std = @import("std");
const correlator = @import("correlator.zig");
const lissajous = @import("lissajous.zig");

const SAMPLE_RATE: f32 = 48000.0;
const BLOCK_LEN: usize = 64;
const NUM_BLOCKS: usize = 64;
const DELAY_CAP: usize = 16;

fn hashU64(h: *std.hash.Fnv1a_64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

fn hashI32(h: *std.hash.Fnv1a_64, v: i32) void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(i32, &buf, v, .little);
    h.update(&buf);
}

fn q15(x: f32) i32 {
    return @intFromFloat(std.math.clamp(x, -1.0, 1.0) * 32767.0);
}

fn runKnownAnswerTests(h: *std.hash.Fnv1a_64) bool {
    var corr = correlator.PhaseCorrelator.init(SAMPLE_RATE);
    var l_buf: [BLOCK_LEN]f32 = undefined;
    var r_buf: [BLOCK_LEN]f32 = undefined;
    const two_pi: f32 = 2.0 * std.math.pi;

    // KAT 1: Pure mono in-phase (L == R) -> correlation ~ +1.0
    corr.reset();
    var last = correlator.BlockStats{
        .fast_corr = 0.0,
        .slow_corr = 0.0,
        .stereo_width = 0.0,
        .mono_gain_loss_db_q8 = 0,
        .cancel_alert = false,
    };
    for (0..24) |blk| {
        for (0..BLOCK_LEN) |i| {
            const t = @as(f32, @floatFromInt(blk * BLOCK_LEN + i)) / SAMPLE_RATE;
            const s = 0.6 * @sin(two_pi * 440.0 * t);
            l_buf[i] = s;
            r_buf[i] = s;
        }
        last = corr.processBlock(&l_buf, &r_buf);
    }
    if (last.fast_corr < 0.99 or last.stereo_width > 0.01 or last.cancel_alert) return false;
    hashI32(h, q15(last.fast_corr));

    // KAT 2: Inverted polarity (L == -R) -> correlation ~ -1.0, cancel alert true
    corr.reset();
    for (0..24) |blk| {
        for (0..BLOCK_LEN) |i| {
            const t = @as(f32, @floatFromInt(blk * BLOCK_LEN + i)) / SAMPLE_RATE;
            const s = 0.6 * @sin(two_pi * 440.0 * t);
            l_buf[i] = s;
            r_buf[i] = -s;
        }
        last = corr.processBlock(&l_buf, &r_buf);
    }
    if (last.fast_corr > -0.99 or !last.cancel_alert) return false;
    hashI32(h, q15(last.fast_corr));

    // KAT 3: Quadrature (90 deg phase shift) -> correlation near 0.0
    corr.reset();
    for (0..48) |blk| {
        for (0..BLOCK_LEN) |i| {
            const t = @as(f32, @floatFromInt(blk * BLOCK_LEN + i)) / SAMPLE_RATE;
            l_buf[i] = 0.5 * @sin(two_pi * 300.0 * t);
            r_buf[i] = 0.5 * @cos(two_pi * 300.0 * t);
        }
        last = corr.processBlock(&l_buf, &r_buf);
    }
    if (@abs(last.slow_corr) > 0.06) return false;
    hashI32(h, q15(last.slow_corr));

    // KAT 4: Hard Left channel only (R == 0) -> no NaN, width near sqrt(0.5)
    corr.reset();
    for (0..16) |blk| {
        for (0..BLOCK_LEN) |i| {
            const t = @as(f32, @floatFromInt(blk * BLOCK_LEN + i)) / SAMPLE_RATE;
            l_buf[i] = 0.7 * @sin(two_pi * 220.0 * t);
            r_buf[i] = 0.0;
        }
        last = corr.processBlock(&l_buf, &r_buf);
    }
    if (std.math.isNan(last.fast_corr) or last.stereo_width < 0.65 or last.stereo_width > 0.76) return false;
    hashI32(h, q15(last.stereo_width));
    return true;
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    if (!runKnownAnswerTests(&hasher)) {
        return 0xDEAD_BEEF_CAFE_0001;
    }

    var corr = correlator.PhaseCorrelator.init(SAMPLE_RATE);
    var scope = lissajous.LissajousScope.init();
    var l_buf: [BLOCK_LEN]f32 = undefined;
    var r_buf: [BLOCK_LEN]f32 = undefined;
    var delay_line: [DELAY_CAP]f32 = @splat(0.0);
    var delay_pos: usize = 0;

    var rng_state: u64 = 0x5048_4153_4531_3030;
    const two_pi: f32 = 2.0 * std.math.pi;

    for (0..NUM_BLOCKS) |blk| {
        const stage = blk / 16;
        for (0..BLOCK_LEN) |i| {
            const n = blk * BLOCK_LEN + i;
            const t = @as(f32, @floatFromInt(n)) / SAMPLE_RATE;

            // Deterministic LCG-style pseudo-noise in [-1, 1]
            rng_state = rng_state *% 6364136223846793005 +% 1442695040888963407;
            const noise_bits: i32 = @bitCast(@as(u32, @truncate(rng_state >> 32)));
            const noise = @as(f32, @floatFromInt(noise_bits)) * (1.0 / 2147483648.0);

            const bass = 0.38 * @sin(two_pi * 82.41 * t);
            const lead_l = 0.30 * @sin(two_pi * 329.63 * t) + 0.12 * @sin(two_pi * 659.25 * t);

            // Push lead into Haas delay line
            delay_line[delay_pos] = lead_l;
            const delayed = delay_line[(delay_pos + DELAY_CAP - 11) % DELAY_CAP];
            delay_pos = (delay_pos + 1) % DELAY_CAP;

            var l: f32 = 0.0;
            var r: f32 = 0.0;

            switch (stage) {
                0 => {
                    // Stage 0: Coherent stereo mix (centered bass + subtle stereo chorus)
                    const pad_l = 0.25 * @sin(two_pi * 220.0 * t);
                    const pad_r = 0.25 * @sin(two_pi * 220.0 * t + 0.18);
                    l = bass + pad_l + 0.15 * lead_l;
                    r = bass + pad_r + 0.15 * lead_l;
                },
                1 => {
                    // Stage 1: Wide Haas stereo + sweeping inter-channel phase
                    const sweep_phi = two_pi * 0.4 * @as(f32, @floatFromInt(n - 1024)) / 1024.0;
                    const pad_l = 0.32 * @sin(two_pi * 261.63 * t);
                    const pad_r = 0.32 * @sin(two_pi * 261.63 * t + sweep_phi);
                    l = bass + pad_l + 0.25 * lead_l;
                    r = bass + pad_r + 0.25 * delayed;
                },
                2 => {
                    // Stage 2: Out-of-phase wiring fault (polarity inverted bass & pad)
                    const pad = 0.42 * @sin(two_pi * 196.0 * t);
                    l = bass + pad + 0.15 * lead_l;
                    r = -bass - pad + 0.10 * delayed;
                },
                else => {
                    // Stage 3: Decorrelated ambience + coherent harmonic return
                    const arp = 0.35 * @sin(two_pi * 440.0 * t);
                    l = 0.5 * bass + arp + 0.12 * noise;
                    r = 0.5 * bass + arp - 0.08 * noise + 0.18 * delayed;
                },
            }

            l_buf[i] = std.math.clamp(l, -1.0, 1.0);
            r_buf[i] = std.math.clamp(r, -1.0, 1.0);
        }

        const c_stats = corr.processBlock(&l_buf, &r_buf);
        const s_stats = scope.renderBlock(&l_buf, &r_buf);

        hashI32(&hasher, q15(c_stats.fast_corr));
        hashI32(&hasher, q15(c_stats.slow_corr));
        hashI32(&hasher, q15(c_stats.stereo_width));
        hashI32(&hasher, c_stats.mono_gain_loss_db_q8);
        hashU64(&hasher, if (c_stats.cancel_alert) 1 else 0);
        hashU64(&hasher, s_stats.active_cells);
        hashI32(&hasher, s_stats.peak_radius_q15);
        hashI32(&hasher, s_stats.center_mass_q15);
        hashI32(&hasher, s_stats.side_mass_q15);
    }

    hashU64(&hasher, corr.total_cancel_events);
    hashI32(&hasher, q15(corr.min_corr));
    hashI32(&hasher, q15(corr.max_corr));
    for (scope.quadrant_hits) |qh| {
        hashU64(&hasher, qh);
    }

    return hasher.final();
}
