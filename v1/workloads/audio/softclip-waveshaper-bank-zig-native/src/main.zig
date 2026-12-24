// Asymmetric cubic soft-clipping and DC-blocking high-pass filtering across multi-band gain stages.

fn softClip(x_in: i32, bias: i32) i32 {
    var x = x_in +% bias;
    if (x > 4096) x = 4096;
    if (x < -4096) x = -4096;
    // Cubic waveshaper: x - x^3 / 3 in Q12 fixed point
    const x2 = (x *% x) >> 12;
    const x3 = (x2 *% x) >> 12;
    return x -% @divTrunc(x3, 3);
}

export fn benchmark() u32 {
    const n_samples: usize = 512;
    var stage_in: [n_samples]i32 = undefined;
    var stage_out: [n_samples]i32 = undefined;

    // Generate multi-harmonic input signal
    var s: u32 = 0xCAFE_BABE;
    for (0..n_samples) |i| {
        s = s *% 1103515245 +% 12345;
        const base: i32 = @as(i32, @intCast((i * 37) % 512)) -% 256;
        const harm: i32 = @as(i32, @intCast((i * 91) % 256)) -% 128;
        const jit: i32 = (@as(i32, @bitCast(s)) >> 24);
        stage_in[i] = (base *% 10) +% (harm *% 6) +% jit;
    }

    const gains = [3]i32{ 5, 7, 4 };
    const biases = [3]i32{ 180, -240, 120 };

    for (0..3) |band| {
        var prev_x: i32 = 0;
        var prev_y: i32 = 0;
        var lp_state: i32 = 0;

        for (0..n_samples) |i| {
            // Simple 1-pole band split + gain drive
            lp_state +%= (stage_in[i] -% lp_state) >> 2;
            const driven = ((stage_in[i] -% (lp_state >> 1)) *% gains[band]) >> 2;
            const shaped = softClip(driven, biases[band]);

            // DC-blocking high-pass filter: y[n] = x[n] - x[n-1] + 0.992 * y[n-1]
            const dc_blocked = shaped -% prev_x +% ((prev_y *% 254) >> 8);
            prev_x = shaped;
            prev_y = dc_blocked;
            stage_out[i] = dc_blocked;
        }
        @memcpy(&stage_in, &stage_out);
    }

    var digest: u32 = 0x811C_9DC5;
    for (0..n_samples) |i| {
        digest ^= @as(u32, @bitCast(stage_in[i]));
        digest *%= 0x0100_0193;
    }
    return digest;
}
