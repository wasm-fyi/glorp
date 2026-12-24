const N: usize = 128;

// D1Q3 populations: f0 (rest, w=2/3), f1 (+1, w=1/6), f2 (-1, w=1/6)
// Fixed-point scale = 65536
var f0: [N]i32 = undefined;
var f1: [N]i32 = undefined;
var f2: [N]i32 = undefined;
var n1: [N]i32 = undefined;
var n2: [N]i32 = undefined;

export fn benchmark() u32 {
    for (0..N) |i| {
        const d: i32 = @as(i32, @intCast(i)) - 64;
        const abs_d: i32 = if (d < 0) -d else d;
        const pulse: i32 = if (abs_d < 16) (16 - abs_d) * 512 else 0;
        const rho: i32 = 65536 + pulse;
        f0[i] = @divTrunc(rho * 2, 3);
        f1[i] = @divTrunc(rho, 6);
        f2[i] = rho - f0[i] - f1[i];
    }

    // 100 collision + streaming steps with BGK relaxation omega = 3/4.
    for (0..100) |_| {
        for (0..N) |i| {
            const rho = f0[i] + f1[i] + f2[i];
            const mom = f1[i] - f2[i];
            // Equilibrium distributions (linearized + u^2 term in fixed-point)
            const u_q: i32 = if (rho > 0) @intCast(@divTrunc(@as(i64, mom) * 65536, rho)) else 0;
            const u_sq: i32 = @intCast((@as(i64, u_q) * u_q) >> 16);
            const eq0 = @divTrunc(rho * 2, 3) - @as(i32, @intCast((@as(i64, rho) * u_sq) >> 16));
            const eq1 = @divTrunc(rho, 6) + (mom >> 1) + @as(i32, @intCast((@as(i64, rho) * u_sq) >> 17));
            const eq2 = rho - eq0 - eq1;

            f0[i] = f0[i] + (((eq0 - f0[i]) * 3) >> 2);
            const c1 = f1[i] + (((eq1 - f1[i]) * 3) >> 2);
            const c2 = f2[i] + (((eq2 - f2[i]) * 3) >> 2);

            // Periodic streaming
            n1[(i + 1) & (N - 1)] = c1;
            n2[(i + N - 1) & (N - 1)] = c2;
        }
        @memcpy(f1[0..N], n1[0..N]);
        @memcpy(f2[0..N], n2[0..N]);
    }

    var hash: u32 = 0x811c9dc5;
    for (0..N) |i| {
        const rho = f0[i] + f1[i] + f2[i];
        const mom = f1[i] - f2[i];
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(rho));
        hash = (hash *% 16777619) ^ @as(u32, @bitCast(mom));
    }
    return hash;
}
