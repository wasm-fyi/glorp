// Exponentially weighted moving average (EWMA) and residual z-score anomaly detection across channels.

export fn benchmark() u32 {
    const n_ch: usize = 16;
    const steps: usize = 128;

    var mean: [n_ch]i32 = @splat(1024);
    var variance: [n_ch]i32 = @splat(256);
    var mean_snap: [n_ch]i32 = undefined;
    var spikes: [n_ch]u32 = @splat(0);

    var rng: u32 = 0x3A5C_7E91;
    var total_score: u32 = 0;

    for (0..steps) |t| {
        if (t == steps / 2) {
            @memcpy(&mean_snap, &mean);
        }
        for (0..n_ch) |c| {
            rng = rng *% 1664525 +% 1013904223;
            var obs: i32 = 1024 +% (@as(i32, @intCast((rng >> 20) & 63)) -% 32);
            // Inject occasional channel spikes
            if (((rng >> 12) & 31) == 0) {
                obs +%= 320;
            }

            const diff = obs -% mean[c];
            const abs_diff = if (diff < 0) -%diff else diff;

            // Update EWMA mean (alpha = 1/8) and EWMA variance proxy (MAD-like squared)
            mean[c] +%= diff >> 3;
            const sq = (abs_diff *% abs_diff) >> 4;
            variance[c] +%= (sq -% variance[c]) >> 3;
            if (variance[c] < 16) variance[c] = 16;

            // Z-score^2 threshold check: diff^2 > 6 * variance
            if (sq > variance[c] *% 6) {
                spikes[c] +%= 1;
                total_score +%= @as(u32, @bitCast(abs_diff));
            }
        }
    }

    var digest: u32 = total_score ^ 0x811C_9DC5;
    for (0..n_ch) |c| {
        digest ^= @as(u32, @bitCast(mean[c] +% mean_snap[c])) +% (spikes[c] << 16);
        digest *%= 0x0100_0193;
    }
    return digest;
}
