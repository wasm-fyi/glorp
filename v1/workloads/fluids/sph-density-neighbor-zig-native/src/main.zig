const N: usize = 64;
const H_RAD: i32 = 256; // Smoothing length h in fixed-point
const H2: i32 = H_RAD * H_RAD;

var px: [N]i32 = undefined;
var py: [N]i32 = undefined;
var vx: [N]i32 = undefined;
var vy: [N]i32 = undefined;
var dens: [N]i32 = undefined;
var press: [N]i32 = undefined;
var snap_x: [N]i32 = undefined;

fn isqrt(v: u32) i32 {
    var x: u32 = v;
    var r: u32 = 0;
    var bit: u32 = 1 << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return @intCast(r);
}

export fn benchmark() u32 {
    // Arrange 64 particles in an 8x8 cluster with small perturbations.
    for (0..N) |i| {
        const gx: i32 = @intCast(i & 7);
        const gy: i32 = @intCast(i >> 3);
        px[i] = 200 + gx * 140 + @as(i32, @intCast((i * 13) % 23));
        py[i] = 200 + gy * 140 + @as(i32, @intCast((i * 19) % 23));
        vx[i] = 0;
        vy[i] = 0;
    }

    // 10 SPH density + pressure force integration steps.
    for (0..10) |_| {
        for (0..N) |i| {
            var rho: i32 = 256; // self contribution
            for (0..N) |j| {
                if (i == j) continue;
                const dx = px[i] - px[j];
                const dy = py[i] - py[j];
                const d2 = dx * dx + dy * dy;
                if (d2 < H2) {
                    // Cubic-like spline kernel approximation: (1 - r/h)^3
                    const r = isqrt(@intCast(d2));
                    const q = H_RAD - r;
                    const w = @divTrunc(q * q, H_RAD);
                    rho += @divTrunc(w * q, H_RAD);
                }
            }
            dens[i] = rho;
            press[i] = if (rho > 400) (rho - 400) * 4 else 0;
        }

        for (0..N) |i| {
            var fx: i32 = 0;
            var fy: i32 = 12; // gravity
            for (0..N) |j| {
                if (i == j) continue;
                const dx = px[i] - px[j];
                const dy = py[i] - py[j];
                const d2 = dx * dx + dy * dy;
                if (d2 > 0 and d2 < H2) {
                    const r = isqrt(@intCast(d2));
                    const q = H_RAD - r;
                    const p_term = (press[i] + press[j]) >> 1;
                    const mag = @divTrunc(p_term * q, dens[j] + 16);
                    fx += @divTrunc(mag * dx, r * 16 + 1);
                    fy += @divTrunc(mag * dy, r * 16 + 1);
                }
            }
            vx[i] = ((vx[i] + fx) * 15) >> 4;
            vy[i] = ((vy[i] + fy) * 15) >> 4;
            px[i] += vx[i] >> 3;
            py[i] += vy[i] >> 3;
            if (px[i] < 0) { px[i] = 0; vx[i] = -vx[i] >> 1; }
            if (px[i] > 2048) { px[i] = 2048; vx[i] = -vx[i] >> 1; }
            if (py[i] < 0) { py[i] = 0; vy[i] = -vy[i] >> 1; }
            if (py[i] > 2048) { py[i] = 2048; vy[i] = -vy[i] >> 1; }
        }
    }

    @memcpy(snap_x[0..N], px[0..N]);
    var h: u32 = 0x811c9dc5;
    for (0..N) |i| {
        h = (h *% 16777619) ^ @as(u32, @bitCast(snap_x[i] +% py[i] +% dens[i]));
    }
    return h;
}
