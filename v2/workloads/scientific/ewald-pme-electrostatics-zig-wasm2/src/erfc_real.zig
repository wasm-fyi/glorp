const std = @import("std");

/// High-accuracy complementary error function erfc(x) for x >= 0 (1e-15 precision).
/// Combines Maclaurin series of erf(x) for x < 2.2 with continued fraction for x >= 2.2.
pub fn erfcDet(x_in: f64) f64 {
    const x = @abs(x_in);
    if (x == 0.0) return 1.0;
    if (x > 26.0) return 0.0;

    const inv_sqrt_pi: f64 = 1.12837916709551257390; // 2 / sqrt(pi)

    if (x < 2.2) {
        // erf(x) = (2/sqrt(pi)) * exp(-x^2) * sum_{n=0}^inf (2^n x^(2n+1)) / (1*3*...*(2n+1))
        const x2 = x * x;
        var term = x;
        var sum = x;
        var n: usize = 1;
        while (n <= 48) : (n += 1) {
            term *= (2.0 * x2) / @as(f64, @floatFromInt(2 * n + 1));
            sum += term;
            if (term < 1e-16 * sum) break;
        }
        const erf_val = inv_sqrt_pi * @exp(-x2) * sum;
        const res = 1.0 - erf_val;
        return if (x_in < 0.0) 2.0 - res else res;
    }

    // Lentz continued fraction for erfc(x) = (1/sqrt(pi)) * exp(-x^2) / (x + (1/2)/(x + 1/(x + (3/2)/(x + ...))))
    const b: f64 = x;
    var c: f64 = 1.0e30;
    var d: f64 = 1.0 / b;
    var h: f64 = d;
    var i: usize = 1;
    while (i <= 40) : (i += 1) {
        const a: f64 = 0.5 * @as(f64, @floatFromInt(i));
        d = a * d + x;
        if (@abs(d) < 1e-30) d = 1e-30;
        c = x + a / c;
        if (@abs(c) < 1e-30) c = 1e-30;
        d = 1.0 / d;
        const delta = d * c;
        h *= delta;
        if (@abs(delta - 1.0) < 1e-15) break;
    }
    const res = 0.5 * inv_sqrt_pi * @exp(-x * x) * h;
    return if (x_in < 0.0) 2.0 - res else res;
}

pub const Particle = struct {
    x: f64,
    y: f64,
    z: f64,
    q: f64,
};

/// Real-space Ewald erfc pair summation using a 3D cell linked list under cubic periodic BCs [0, box_l)^3.
pub fn computeRealSpace(
    alloc: std.mem.Allocator,
    particles: []const Particle,
    box_l: f64,
    alpha: f64,
    r_cut: f64,
    fx: []f64,
    fy: []f64,
    fz: []f64,
) !f64 {
    const n_p = particles.len;
    const n_cells_raw = @as(usize, @intFromFloat(@floor(box_l / r_cut)));
    const n_cells: usize = @max(1, n_cells_raw);
    const total_cells = n_cells * n_cells * n_cells;
    const cell_l = box_l / @as(f64, @floatFromInt(n_cells));

    const head = try alloc.alloc(i32, total_cells);
    defer alloc.free(head);
    @memset(head, -1);

    const next = try alloc.alloc(i32, n_p);
    defer alloc.free(next);

    const cell_idx = try alloc.alloc(usize, n_p);
    defer alloc.free(cell_idx);

    for (particles, 0..) |p, idx| {
        const cx = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(p.x, box_l) / cell_l))));
        const cy = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(p.y, box_l) / cell_l))));
        const cz = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(p.z, box_l) / cell_l))));
        const cid = (cx * n_cells + cy) * n_cells + cz;
        cell_idx[idx] = cid;
        next[idx] = head[cid];
        head[cid] = @intCast(idx);
    }

    const r_cut2 = r_cut * r_cut;
    const two_alpha_over_sqrt_pi = 2.0 * alpha / @sqrt(std.math.pi);
    const half_box = 0.5 * box_l;
    var e_real: f64 = 0.0;

    // For small cell counts (n_cells <= 2), minimum image across all pairs avoids duplicate cell wrapping
    if (n_cells <= 2) {
        for (0..n_p) |i| {
            const pi = particles[i];
            var j = i + 1;
            while (j < n_p) : (j += 1) {
                const pj = particles[j];
                var dx = pi.x - pj.x;
                var dy = pi.y - pj.y;
                var dz = pi.z - pj.z;
                if (dx > half_box) dx -= box_l else if (dx < -half_box) dx += box_l;
                if (dy > half_box) dy -= box_l else if (dy < -half_box) dy += box_l;
                if (dz > half_box) dz -= box_l else if (dz < -half_box) dz += box_l;
                const r2 = dx * dx + dy * dy + dz * dz;
                if (r2 < r_cut2 and r2 > 1e-18) {
                    const r = @sqrt(r2);
                    const ar = alpha * r;
                    const erfc_ar = erfcDet(ar);
                    const qq = pi.q * pj.q;
                    e_real += qq * erfc_ar / r;
                    const f_mag = qq * (erfc_ar / r + two_alpha_over_sqrt_pi * @exp(-ar * ar)) / r2;
                    fx[i] += f_mag * dx;
                    fy[i] += f_mag * dy;
                    fz[i] += f_mag * dz;
                    fx[j] -= f_mag * dx;
                    fy[j] -= f_mag * dy;
                    fz[j] -= f_mag * dz;
                }
            }
        }
        return e_real;
    }

    for (0..n_p) |i| {
        const pi = particles[i];
        const cx = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(pi.x, box_l) / cell_l))));
        const cy = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(pi.y, box_l) / cell_l))));
        const cz = @min(n_cells - 1, @as(usize, @intFromFloat(@floor(@mod(pi.z, box_l) / cell_l))));

        var ox: isize = -1;
        while (ox <= 1) : (ox += 1) {
            const nx = @as(usize, @intCast(@mod(@as(isize, @intCast(cx)) + ox, @as(isize, @intCast(n_cells)))));
            var oy: isize = -1;
            while (oy <= 1) : (oy += 1) {
                const ny = @as(usize, @intCast(@mod(@as(isize, @intCast(cy)) + oy, @as(isize, @intCast(n_cells)))));
                var oz: isize = -1;
                while (oz <= 1) : (oz += 1) {
                    const nz = @as(usize, @intCast(@mod(@as(isize, @intCast(cz)) + oz, @as(isize, @intCast(n_cells)))));
                    const cid = (nx * n_cells + ny) * n_cells + nz;
                    var cur = head[cid];
                    while (cur >= 0) {
                        const j: usize = @intCast(cur);
                        cur = next[j];
                        if (j <= i) continue;
                        const pj = particles[j];
                        var dx = pi.x - pj.x;
                        var dy = pi.y - pj.y;
                        var dz = pi.z - pj.z;
                        if (dx > half_box) dx -= box_l else if (dx < -half_box) dx += box_l;
                        if (dy > half_box) dy -= box_l else if (dy < -half_box) dy += box_l;
                        if (dz > half_box) dz -= box_l else if (dz < -half_box) dz += box_l;
                        const r2 = dx * dx + dy * dy + dz * dz;
                        if (r2 < r_cut2 and r2 > 1e-18) {
                            const r = @sqrt(r2);
                            const ar = alpha * r;
                            const erfc_ar = erfcDet(ar);
                            const qq = pi.q * pj.q;
                            e_real += qq * erfc_ar / r;
                            const f_mag = qq * (erfc_ar / r + two_alpha_over_sqrt_pi * @exp(-ar * ar)) / r2;
                            fx[i] += f_mag * dx;
                            fy[i] += f_mag * dy;
                            fz[i] += f_mag * dz;
                            fx[j] -= f_mag * dx;
                            fy[j] -= f_mag * dy;
                            fz[j] -= f_mag * dz;
                        }
                    }
                }
            }
        }
    }

    return e_real;
}
