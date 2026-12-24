var regs_a: [64]u8 = undefined;
var regs_b: [64]u8 = undefined;

fn hash32(x_in: u32) u32 {
    var x = x_in;
    x ^= x >> 16;
    x *%= 0x7feb352d;
    x ^= x >> 15;
    x *%= 0x846ca68b;
    x ^= x >> 16;
    return x;
}

fn clz26(v: u32) u8 {
    var x = v & 0x03ffffff;
    if (x == 0) return 27;
    var count: u8 = 1;
    while ((x & 0x02000000) == 0) {
        x <<= 1;
        count +%= 1;
    }
    return count;
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < 64) : (i += 1) {
        regs_a[i] = 0;
    }

    var acc: u32 = 2166136261;
    var batch: u32 = 0;
    while (batch < 4) : (batch += 1) {
        var k: u32 = 0;
        while (k < 2048) : (k += 1) {
            const key = (k & 1023) +% batch *% 313;
            const h = hash32(key ^ 0xa5a5a5a5);
            const bucket: usize = @intCast(h >> 26);
            const rho = clz26(h);
            if (rho > regs_a[bucket]) {
                regs_a[bucket] = rho;
            }
        }

        @memcpy(&regs_b, &regs_a);

        // Fixed-point harmonic mean: sum of 2^(20 - reg)
        var inv_sum: u32 = 0;
        var zeros: u32 = 0;
        i = 0;
        while (i < 64) : (i += 1) {
            const r = regs_b[i];
            if (r == 0) zeros +%= 1;
            const shift: u5 = if (r < 20) @truncate(20 - r) else 0;
            inv_sum +%= (@as(u32, 1) << shift);
        }
        if (inv_sum == 0) inv_sum = 1;
        // alpha_64 * m^2 * 2^20 approx (0.709 * 4096) << 10 = 2973761
        const est: u32 = ((@as(u32, 2904) << 10) / inv_sum) << 10;
        acc = (acc ^ est ^ zeros) *% 16777619;
    }
    return acc;
}
