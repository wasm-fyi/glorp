// Schroeder reverberator: 4 parallel feedback comb filters + 2 series all-pass diffusers.

export fn benchmark() u32 {
    const n_samples: usize = 768;
    const c0_len: usize = 67;
    const c1_len: usize = 79;
    const c2_len: usize = 89;
    const c3_len: usize = 97;
    const a0_len: usize = 23;
    const a1_len: usize = 31;

    var c0: [c0_len]i32 = @splat(0);
    var c1: [c1_len]i32 = @splat(0);
    var c2: [c2_len]i32 = @splat(0);
    var c3: [c3_len]i32 = @splat(0);
    var a0: [a0_len]i32 = @splat(0);
    var a1: [a1_len]i32 = @splat(0);

    var wet: [n_samples]i32 = undefined;
    var wet_copy: [n_samples]i32 = undefined;

    var p0: usize = 0;
    var p1: usize = 0;
    var p2: usize = 0;
    var p3: usize = 0;
    var j0: usize = 0;
    var j1: usize = 0;

    for (0..n_samples) |t| {
        // Synthetic impulse train with alternating polarity
        const dry: i32 = if (t % 96 == 0) (if ((t / 96) % 2 == 0) 16384 else -16384) else 0;

        // 4 parallel feedback comb filters (feedback gains ~0.82..0.88)
        const y0 = c0[p0];
        c0[p0] = dry +% ((y0 *% 210) >> 8);
        p0 = if (p0 + 1 == c0_len) 0 else p0 + 1;

        const y1 = c1[p1];
        c1[p1] = dry +% ((y1 *% 216) >> 8);
        p1 = if (p1 + 1 == c1_len) 0 else p1 + 1;

        const y2 = c2[p2];
        c2[p2] = dry +% ((y2 *% 221) >> 8);
        p2 = if (p2 + 1 == c2_len) 0 else p2 + 1;

        const y3 = c3[p3];
        c3[p3] = dry +% ((y3 *% 225) >> 8);
        p3 = if (p3 + 1 == c3_len) 0 else p3 + 1;

        const comb_sum = (y0 +% y1 +% y2 +% y3) >> 2;

        // Series all-pass diffuser 1 (g = 0.5)
        const d0 = a0[j0];
        const v0 = comb_sum +% (d0 >> 1);
        a0[j0] = v0;
        const ap0 = d0 -% (v0 >> 1);
        j0 = if (j0 + 1 == a0_len) 0 else j0 + 1;

        // Series all-pass diffuser 2 (g = 0.5)
        const d1 = a1[j1];
        const v1 = ap0 +% (d1 >> 1);
        a1[j1] = v1;
        const ap1 = d1 -% (v1 >> 1);
        j1 = if (j1 + 1 == a1_len) 0 else j1 + 1;

        wet[t] = ap1;
    }

    @memcpy(&wet_copy, &wet);

    var acc: u32 = 0x9E37_79B9;
    for (0..n_samples) |t| {
        acc ^= @as(u32, @bitCast(wet_copy[t]));
        acc = (acc << 5) | (acc >> 27);
        acc +%= 0x85EB_CA6B;
    }
    return acc;
}
