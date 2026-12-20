const spec = @import("spectrum.zig");
const gerstner = @import("gerstner.zig");

fn fnv1a64(h: u64, v: u64) u64 {
    var acc = h;
    var s: u6 = 0;
    while (true) : (s +%= 8) {
        acc ^= (v >> s) & 0xFF;
        acc *%= 1099511628211;
        if (s == 56) break;
    }
    return acc;
}

fn hashF64(h: u64, x: f64, scale: f64) u64 {
    const scaled = x * scale;
    const q: i64 = @intFromFloat(if (scaled >= 0.0) scaled + 0.5 else scaled - 0.5);
    return fnv1a64(h, @bitCast(q));
}

export fn benchmark() u64 {
    var h: u64 = 14695981039346656037;

    const grid_n: usize = 28;
    const spacing: f64 = 3.5;

    for (0..3) |sea_idx| {
        const train = spec.buildSeaState(sea_idx);

        if (!gerstner.verifyAnalyticalDerivatives(&train, 17.3, 29.1, 1.25)) {
            return 0xDEAD0000 | @as(u64, sea_idx);
        }

        // Hash spectrum dispersion properties
        for (train.waves) |w| {
            h = hashF64(h, w.omega, 1e6);
            h = hashF64(h, w.group_vel, 1e6);
        }

        var max_crest: f64 = -1e9;
        var min_jac: f64 = 1e9;
        var foam_count: u64 = 0;
        var energy_sum: f64 = 0.0;

        for (0..4) |t_idx| {
            const t = @as(f64, @floatFromInt(t_idx)) * 0.85;
            for (0..grid_n) |iy| {
                const y0 = @as(f64, @floatFromInt(iy)) * spacing;
                for (0..grid_n) |ix| {
                    const x0 = @as(f64, @floatFromInt(ix)) * spacing;
                    const s = gerstner.evalGerstnerSurface(&train, x0, y0, t);

                    if (s.pz > max_crest) max_crest = s.pz;
                    if (s.jacobian < min_jac) min_jac = s.jacobian;
                    if (s.foam > 0.0) foam_count += 1;

                    const v2 = s.vx * s.vx + s.vy * s.vy + s.vz * s.vz;
                    energy_sum += 0.5 * v2 + 0.5 * spec.GRAVITY * s.pz * s.pz;

                    if (((ix + iy + t_idx) & 3) == 0) {
                        h = hashF64(h, s.px, 1e4);
                        h = hashF64(h, s.py, 1e4);
                        h = hashF64(h, s.pz, 1e4);
                        h = hashF64(h, s.nx, 1e5);
                        h = hashF64(h, s.nz, 1e5);
                        h = hashF64(h, s.jacobian, 1e5);
                    }
                }
            }
        }

        if (sea_idx == 2 and foam_count == 0) {
            return 0xDEAD0102;
        }
        h = hashF64(h, max_crest, 1e5);
        h = hashF64(h, min_jac, 1e5);
        h = hashF64(h, energy_sum, 1e2);
        h = fnv1a64(h, foam_count);
    }

    return h;
}
