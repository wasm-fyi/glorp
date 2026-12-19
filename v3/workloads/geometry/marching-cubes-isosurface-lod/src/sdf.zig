const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }
    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }
    pub inline fn scale(a: Vec3, s: f64) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }
    pub inline fn dot(a: Vec3, b: Vec3) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }
    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }
    pub inline fn norm(a: Vec3) f64 {
        return @sqrt(a.dot(a));
    }
    pub inline fn normalize(a: Vec3) Vec3 {
        const n = a.norm();
        if (n < 1e-12) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
        return a.scale(1.0 / n);
    }
};

pub const FieldKind = enum {
    alpine_overhang,
    gyroid_cavern,
};

/// Evaluates procedural terrain + cave overhang SDF (negative = solid, positive = air)
pub fn evalSdf(kind: FieldKind, p: Vec3) f64 {
    switch (kind) {
        .alpine_overhang => {
            // Ridge terrain with overhanging cliff arch and hollow cavern
            const h_base = -0.35 +
                0.42 * @sin(p.x * 1.45) * @cos(p.z * 1.35) +
                0.22 * @cos(p.x * 2.9 - p.z * 2.1) +
                0.10 * @sin(p.x * 5.2 + p.z * 4.8);
            const terrain = p.y - h_base;
            // Overhang torus arch
            const qx = @sqrt(p.x * p.x + (p.y - 0.15) * (p.y - 0.15)) - 0.85;
            const arch = @sqrt(qx * qx + p.z * p.z) - 0.28;
            // Combine via smooth min
            const k: f64 = 0.18;
            const h = @max(k - @abs(terrain - arch), 0.0) / k;
            const smin = @min(terrain, arch) - h * h * k * 0.25;
            // Carve diagonal tunnel
            const tunnel = 0.24 - @sqrt((p.x - 0.3 * p.z) * (p.x - 0.3 * p.z) + (p.y + 0.1) * (p.y + 0.1));
            return @max(smin, tunnel);
        },
        .gyroid_cavern => {
            const s = 2.6;
            const gx = p.x * s;
            const gy = p.y * s;
            const gz = p.z * s;
            const gyroid = @sin(gx) * @cos(gy) + @sin(gy) * @cos(gz) + @sin(gz) * @cos(gx);
            const sphere_bound = p.norm() - 1.35;
            return @max(sphere_bound, @abs(gyroid) - 0.42);
        },
    }
}

pub fn evalGradient(kind: FieldKind, p: Vec3) Vec3 {
    const eps: f64 = 1e-4;
    const gx = evalSdf(kind, .{ .x = p.x + eps, .y = p.y, .z = p.z }) -
        evalSdf(kind, .{ .x = p.x - eps, .y = p.y, .z = p.z });
    const gy = evalSdf(kind, .{ .x = p.x, .y = p.y + eps, .z = p.z }) -
        evalSdf(kind, .{ .x = p.x, .y = p.y - eps, .z = p.z });
    const gz = evalSdf(kind, .{ .x = p.x, .y = p.y, .z = p.z + eps }) -
        evalSdf(kind, .{ .x = p.x, .y = p.y, .z = p.z - eps });
    return (Vec3{ .x = gx, .y = gy, .z = gz }).normalize();
}
