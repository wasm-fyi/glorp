// Fundamental pitch lag estimation across overlapping audio frames via integer autocorrelation peaks.

export fn benchmark() u32 {
    const signal_len: usize = 512;
    const frame_len: usize = 128;
    const hop: usize = 64;
    const min_lag: usize = 12;
    const max_lag: usize = 64;

    var signal: [signal_len]i32 = undefined;
    var frame: [frame_len]i32 = undefined;

    // Synthesize a chirp-like periodic waveform whose fundamental period varies across frames
    var rng: u32 = 0x243F_6A88;
    for (0..signal_len) |i| {
        const period: usize = 20 + (i / 128) * 7;
        const phase: i32 = @intCast(i % period);
        const half: i32 = @intCast(period / 2);
        const tri: i32 = if (phase < half) (phase *% 64) -% 512 else ((@as(i32, @intCast(period)) -% phase) *% 64) -% 512;
        rng = rng *% 1664525 +% 1013904223;
        const noise: i32 = @as(i32, @bitCast(rng)) >> 26;
        signal[i] = tri +% noise;
    }

    var checksum: u32 = 0x1357_9BDF;
    var start: usize = 0;
    while (start + frame_len <= signal_len) : (start += hop) {
        @memcpy(frame[0..frame_len], signal[start .. start + frame_len]);

        // Remove DC mean
        var mean: i32 = 0;
        for (0..frame_len) |i| {
            mean +%= frame[i];
        }
        mean >>= 7;
        for (0..frame_len) |i| {
            frame[i] -%= mean;
        }

        // Autocorrelation lag search
        var best_lag: usize = min_lag;
        var best_corr: i32 = -2147483647;
        for (min_lag..max_lag) |lag| {
            var corr: i32 = 0;
            const limit = frame_len - lag;
            for (0..limit) |i| {
                corr +%= (frame[i] *% frame[i + lag]) >> 6;
            }
            if (corr > best_corr) {
                best_corr = corr;
                best_lag = lag;
            }
        }

        checksum ^= (@as(u32, @intCast(best_lag)) << 20) ^ @as(u32, @bitCast(best_corr));
        checksum *%= 0x45D9_F3B;
    }

    return checksum;
}
