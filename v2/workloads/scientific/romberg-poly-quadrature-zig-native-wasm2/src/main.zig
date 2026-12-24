// Romberg quadrature: trapezoidal refinement + Richardson extrapolation on integer polynomials.

const MAX_LEVELS = 8;

fn evalPoly(x: i32, c0: i32, c1: i32, c2: i32, c3: i32) i32 {
    // x in [0, 1024], scaled polynomial f(x)
    const t1 = @divTrunc(c3 *% x, 1024) +% c2;
    const t2 = @divTrunc(t1 *% x, 1024) +% c1;
    return @divTrunc(t2 *% x, 1024) +% c0;
}

export fn benchmark() u32 {
    var prev_row: [MAX_LEVELS]i32 = undefined;
    var curr_row: [MAX_LEVELS]i32 = undefined;
    var results: [32]i32 = undefined;
    var saved: [32]i32 = undefined;

    var seed: u32 = 0x7777_1111;
    for (0..32) |trial| {
        seed = seed *% 1664525 +% 1013904223;
        const c0: i32 = @as(i32, @intCast((seed >> 16) & 511)) +% 100;
        const c1: i32 = @as(i32, @intCast((seed >> 20) & 255)) -% 128;
        seed = seed *% 1664525 +% 1013904223;
        const c2: i32 = @as(i32, @intCast((seed >> 16) & 255)) -% 100;
        const c3: i32 = @as(i32, @intCast((seed >> 24) & 127)) -% 64;

        var h: i32 = 1024;
        var n: usize = 1;
        prev_row[0] = @divTrunc((evalPoly(0, c0, c1, c2, c3) +% evalPoly(1024, c0, c1, c2, c3)) *% h, 2);

        for (1..MAX_LEVELS) |k| {
            h = @divTrunc(h, 2);
            var sum: i32 = 0;
            for (0..n) |i| {
                const x = @as(i32, @intCast(2 * i + 1)) *% h;
                sum +%= evalPoly(x, c0, c1, c2, c3);
            }
            curr_row[0] = @divTrunc(prev_row[0], 2) +% sum *% h;

            var factor: i32 = 4;
            for (1..k + 1) |m| {
                const diff = curr_row[m - 1] -% prev_row[m - 1];
                curr_row[m] = curr_row[m - 1] +% @divTrunc(diff, factor -% 1);
                factor *%= 4;
            }
            @memcpy(prev_row[0 .. k + 1], curr_row[0 .. k + 1]);
            n <<= 1;
        }
        results[trial] = prev_row[MAX_LEVELS - 1];
    }

    @memcpy(saved[0..32], results[0..32]);
    var hash: u32 = 0x3C6E_F372;
    for (0..32) |i| {
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(saved[i]));
    }
    return hash;
}
