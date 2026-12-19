const std = @import("std");

pub const MAX_SAMPLES: usize = 6144;

/// Oriented surface sample (position in [0.1, 0.9]^3, unit outward normal, area weight).
pub const OrientedSample = struct {
    pos: [3]f32,
    normal: [3]f32,
    weight: f32,
};

pub const CloudStats = struct {
    count: usize,
    harmonic_count: usize,
    torus_count: usize,
    total_area_weight: f32,
};

fn normalize3(v: [3]f32) [3]f32 {
    const len_sq = v[0] * v[0] + v[1] * v[1] + v[2] * v[2];
    const inv = if (len_sq > 1e-12) 1.0 / @sqrt(len_sq) else 1.0;
    return .{ v[0] * inv, v[1] * inv, v[2] * inv };
}

/// Evaluate deformed spherical-harmonics radius r(theta, phi) around center.
inline fn harmonicRadius(theta: f32, phi: f32) f32 {
    const base_r: f32 = 0.215;
    const h1 = 0.14 * @sin(3.0 * theta) * @cos(2.0 * phi);
    const h2 = 0.08 * @cos(4.0 * theta);
    const h3 = 0.05 * @sin(2.0 * theta) * @sin(3.0 * phi);
    return base_r * (1.0 + h1 + h2 + h3);
}

fn harmonicPoint(center: [3]f32, theta: f32, phi: f32) [3]f32 {
    const r = harmonicRadius(theta, phi);
    const st = @sin(theta);
    const ct = @cos(theta);
    const sp = @sin(phi);
    const cp = @cos(phi);
    return .{
        center[0] + r * st * cp,
        center[1] + r * ct,
        center[2] + r * st * sp,
    };
}

fn cross3(a: [3]f32, b: [3]f32) [3]f32 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

/// Deterministic splitmix32 PRNG for slight sub-grid tangential jitter.
const Rng = struct {
    state: u32,
    fn nextF32(self: *Rng) f32 {
        self.state +%= 0x9E37_79B9;
        var z = self.state;
        z = (z ^ (z >> 16)) *% 0x85EB_CA6B;
        z = (z ^ (z >> 13)) *% 0xC2B2_AE35;
        z ^= (z >> 16);
        return @as(f32, @floatFromInt(z & 0xFFFF)) / 65535.0;
    }
};

/// Generate a dense oriented point cloud on two rich 3D closed manifolds inside [0, 1]^3:
///  1. Deformed multi-mode spherical-harmonics organic shell (genus 0)
///  2. Tilted smooth torus (genus 1)
pub fn generateOrientedCloud(out: []OrientedSample) CloudStats {
    var rng = Rng{ .state = 0x504F_4953 };
    var count: usize = 0;
    var total_weight: f32 = 0.0;

    // 1. Spherical-harmonics organic shell via Fibonacci-lattice sampling (3200 samples)
    const n_harm: usize = 3200;
    const h_center: [3]f32 = .{ 0.40, 0.50, 0.50 };
    const golden_angle: f32 = std.math.pi * (3.0 - @sqrt(5.0));
    const eps: f32 = 1e-3;

    var i: usize = 0;
    while (i < n_harm and count < out.len) : (i += 1) {
        const fi: f32 = @floatFromInt(i);
        const y_unit = 1.0 - (2.0 * (fi + 0.5) / @as(f32, @floatFromInt(n_harm)));
        const theta = std.math.acos(std.math.clamp(y_unit, -0.9999, 0.9999));
        const phi = fi * golden_angle + (rng.nextF32() - 0.5) * 0.015;

        const p = harmonicPoint(h_center, theta, phi);
        const pt_p = harmonicPoint(h_center, @min(theta + eps, std.math.pi - 1e-4), phi);
        const pt_m = harmonicPoint(h_center, @max(theta - eps, 1e-4), phi);
        const pp_p = harmonicPoint(h_center, theta, phi + eps);
        const pp_m = harmonicPoint(h_center, theta, phi - eps);

        const d_theta = [3]f32{ pt_p[0] - pt_m[0], pt_p[1] - pt_m[1], pt_p[2] - pt_m[2] };
        const d_phi = [3]f32{ pp_p[0] - pp_m[0], pp_p[1] - pp_m[1], pp_p[2] - pp_m[2] };

        // Outward normal: cross(d_phi, d_theta) oriented away from h_center
        var n_raw = cross3(d_phi, d_theta);
        const radial = [3]f32{ p[0] - h_center[0], p[1] - h_center[1], p[2] - h_center[2] };
        const dot_r = n_raw[0] * radial[0] + n_raw[1] * radial[1] + n_raw[2] * radial[2];
        if (dot_r < 0.0) {
            n_raw = .{ -n_raw[0], -n_raw[1], -n_raw[2] };
        }
        const n = normalize3(n_raw);
        const r_local = @sqrt(radial[0] * radial[0] + radial[1] * radial[1] + radial[2] * radial[2]);
        const area_w = (r_local * r_local) / 0.045;

        out[count] = .{ .pos = p, .normal = n, .weight = area_w };
        total_weight += area_w;
        count += 1;
    }
    const harmonic_count = count;

    // 2. Smooth genus-1 torus centered at (0.72, 0.50, 0.50) (1800 samples)
    const t_center: [3]f32 = .{ 0.72, 0.50, 0.50 };
    const major_r: f32 = 0.135;
    const minor_r: f32 = 0.052;
    const nu: usize = 60;
    const nv: usize = 30;
    const tilt_cos: f32 = 0.8660254; // 30 deg tilt
    const tilt_sin: f32 = 0.5;

    var iu: usize = 0;
    while (iu < nu) : (iu += 1) {
        const u = 2.0 * std.math.pi * (@as(f32, @floatFromInt(iu)) + rng.nextF32() * 0.25) / @as(f32, @floatFromInt(nu));
        const cu = @cos(u);
        const su = @sin(u);
        var iv: usize = 0;
        while (iv < nv and count < out.len) : (iv += 1) {
            const v = 2.0 * std.math.pi * (@as(f32, @floatFromInt(iv)) + rng.nextF32() * 0.25) / @as(f32, @floatFromInt(nv));
            const cv = @cos(v);
            const sv = @sin(v);

            const ring = major_r + minor_r * cv;
            const lx = minor_r * sv;
            const ly = ring * cu;
            const lz = ring * su;

            // Tilt around Z axis
            const px = t_center[0] + lx * tilt_cos - ly * tilt_sin;
            const py = t_center[1] + lx * tilt_sin + ly * tilt_cos;
            const pz = t_center[2] + lz;

            const lnx = sv;
            const lny = cv * cu;
            const lnz = cv * su;
            const nx = lnx * tilt_cos - lny * tilt_sin;
            const ny = lnx * tilt_sin + lny * tilt_cos;
            const nz = lnz;

            const area_w = ring / major_r;
            out[count] = .{
                .pos = .{ px, py, pz },
                .normal = normalize3(.{ nx, ny, nz }),
                .weight = area_w,
            };
            total_weight += area_w;
            count += 1;
        }
    }

    return .{
        .count = count,
        .harmonic_count = harmonic_count,
        .torus_count = count - harmonic_count,
        .total_area_weight = total_weight,
    };
}
