const N: usize = 128;

// Fixed-point scale = 1024 (10 fractional bits)
var h_cur: [N]i32 = undefined;
var q_cur: [N]i32 = undefined;
var h_next: [N]i32 = undefined;
var q_next: [N]i32 = undefined;

export fn benchmark() u32 {
    // Initialize dam-break water height profile and zero momentum.
    for (0..N) |i| {
        const d: i32 = @as(i32, @intCast(i)) - 64;
        const bump: i32 = if (d > -16 and d < 16) (16 - (if (d < 0) -d else d)) * 48 else 0;
        h_cur[i] = 1024 + bump;
        q_cur[i] = 0;
    }

    // 120 Lax-Friedrichs time steps with dt/dx = 1/8 (shift by 3) and g = 1024.
    for (0..120) |_| {
        for (1..N - 1) |i| {
            const hl = h_cur[i - 1];
            const hr = h_cur[i + 1];
            const ql = q_cur[i - 1];
            const qr = q_cur[i + 1];

            // Mass flux F_h = q
            const h_avg = (hl + hr) >> 1;
            const dh = (qr - ql) >> 4;
            var hn = h_avg - dh;
            if (hn < 256) hn = 256;
            h_next[i] = hn;

            // Momentum flux F_q = q^2 / h + 0.5 * g * h^2 (fixed-point scaled)
            const fl: i64 = @divTrunc(@as(i64, ql) * ql, hl) + ((@as(i64, hl) * hl) >> 11);
            const fr: i64 = @divTrunc(@as(i64, qr) * qr, hr) + ((@as(i64, hr) * hr) >> 11);
            const q_avg = (ql + qr) >> 1;
            const dq: i32 = @intCast((fr - fl) >> 4);
            q_next[i] = q_avg - dq;
        }

        // Reflective boundaries: zero normal momentum, mirrored height.
        h_next[0] = h_next[1];
        q_next[0] = -q_next[1];
        h_next[N - 1] = h_next[N - 2];
        q_next[N - 1] = -q_next[N - 2];

        @memcpy(h_cur[0..N], h_next[0..N]);
        @memcpy(q_cur[0..N], q_next[0..N]);
    }

    var hash: u32 = 0x811c9dc5;
    for (0..N) |i| {
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(h_cur[i]));
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(q_cur[i]));
    }
    return hash;
}
