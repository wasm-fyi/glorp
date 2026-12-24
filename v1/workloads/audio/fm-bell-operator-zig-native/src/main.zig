// Inharmonic FM bell synthesis with fixed-point phase accumulators and exponential decay envelopes.

fn triSin(phase: u32) i32 {
    // Fast 12-bit quarter-wave parabolic sine approximation from 32-bit phase
    const p: i32 = @bitCast(phase >> 16);
    const x: i32 = if (p < 0) -%p else p;
    const y: i32 = (x *% (32768 -% x)) >> 13;
    return if (p < 0) -%y else y;
}

export fn benchmark() u32 {
    const frames: usize = 512;
    const num_ops: usize = 4;

    // Inharmonic bell ratios (1.0, 2.756, 5.404, 8.933) scaled as phase increments
    const carrier_inc = [num_ops]u32{ 0x0192_1FB5, 0x0456_789A, 0x089A_BCDE, 0x0E32_1456 };
    const mod_inc = [num_ops]u32{ 0x0238_E38E, 0x051E_B852, 0x0A3D_70A4, 0x1147_AE14 };
    const decay_shift = [num_ops]u5{ 8, 7, 6, 6 };

    var c_phase = [num_ops]u32{ 0, 0x1111_0000, 0x2222_0000, 0x3333_0000 };
    var m_phase = [num_ops]u32{ 0, 0x0505_0000, 0x0A0A_0000, 0x0F0F_0000 };
    var env = [num_ops]i32{ 32767, 28000, 22000, 16000 };

    var buf_a: [frames]i32 = undefined;
    var buf_b: [frames]i32 = undefined;

    for (0..frames) |t| {
        var sample: i32 = 0;
        for (0..num_ops) |op| {
            const mod_val = (triSin(m_phase[op]) *% env[op]) >> 14;
            const fm_offset: u32 = @bitCast(mod_val << 14);
            const car_val = triSin(c_phase[op] +% fm_offset);
            sample +%= (car_val *% env[op]) >> 15;

            c_phase[op] +%= carrier_inc[op];
            m_phase[op] +%= mod_inc[op];
            env[op] -%= env[op] >> decay_shift[op];
        }
        buf_a[t] = sample;
    }

    @memcpy(&buf_b, &buf_a);

    // Apply simple stereo cross-blend and compute checksum
    var hash: u32 = 0x811C_9DC5;
    for (0..frames) |t| {
        const prev = if (t > 0) buf_b[t - 1] else 0;
        const mixed = (buf_b[t] *% 3 +% prev) >> 2;
        hash ^= @as(u32, @bitCast(mixed));
        hash *%= 0x0100_0193;
    }
    return hash;
}
