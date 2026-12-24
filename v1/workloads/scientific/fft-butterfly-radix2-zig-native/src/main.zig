// In-place 256-point fixed-point radix-2 Cooley-Tukey FFT with bit-reversal.

const N = 256;

fn buildSinTable(tbl: *[N]i32) void {
    for (0..N) |i| {
        const q = i & 63;
        const t: i32 = @intCast(if ((i & 64) != 0) 64 - q else q);
        const s = @divTrunc(t *% (128 -% t) *% 1024, 4096);
        tbl[i] = if (i >= 128) -%s else s;
    }
}

fn bitReverse8(x: usize) usize {
    var v = x;
    var r: usize = 0;
    for (0..8) |_| {
        r = (r << 1) | (v & 1);
        v >>= 1;
    }
    return r;
}

export fn benchmark() u32 {
    var sin_tbl: [N]i32 = undefined;
    buildSinTable(&sin_tbl);

    var src_re: [N]i32 = undefined;
    var re: [N]i32 = undefined;
    var im: [N]i32 = undefined;

    var seed: u32 = 0x1020_3040;
    for (0..N) |i| {
        seed = seed *% 1664525 +% 1013904223;
        src_re[i] = @as(i32, @intCast((seed >> 20) & 255)) -% 128;
    }

    var hash: u32 = 0x55AA_33CC;
    for (0..8) |frame| {
        @memcpy(re[0..N], src_re[0..N]);
        for (0..N) |i| {
            re[i] +%= @as(i32, @intCast((i * frame) & 31));
            im[i] = 0;
        }

        // Bit-reversal permutation
        for (0..N) |i| {
            const j = bitReverse8(i);
            if (i < j) {
                const tr = re[i];
                re[i] = re[j];
                re[j] = tr;
            }
        }

        // Radix-2 butterflies
        var half: usize = 1;
        while (half < N) : (half <<= 1) {
            const step = half << 1;
            const tw_stride = N / step;
            var start: usize = 0;
            while (start < N) : (start += step) {
                for (0..half) |k| {
                    const tw_idx = (k * tw_stride) & (N - 1);
                    const wr = sin_tbl[(tw_idx + 64) & (N - 1)];
                    const wi = -%sin_tbl[tw_idx];
                    const u = start + k;
                    const v = u + half;
                    const tr = @divTrunc(re[v] *% wr -% im[v] *% wi, 1024);
                    const ti = @divTrunc(re[v] *% wi +% im[v] *% wr, 1024);
                    re[v] = @divTrunc(re[u] -% tr, 2);
                    im[v] = @divTrunc(im[u] -% ti, 2);
                    re[u] = @divTrunc(re[u] +% tr, 2);
                    im[u] = @divTrunc(im[u] +% ti, 2);
                }
            }
        }

        for (0..N) |i| {
            hash = (hash *% 31) ^ @as(u32, @bitCast(re[i] +% (im[i] *% 7)));
        }
    }
    return hash;
}
