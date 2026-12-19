const std = @import("std");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }
    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }
    pub inline fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }
    pub inline fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }
    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }
    pub inline fn norm(a: Vec3) f32 {
        return @sqrt(a.dot(a));
    }
};

fn boxSdf(p: Vec3, half: Vec3) f32 {
    const qx = @abs(p.x) - half.x;
    const qy = @abs(p.y) - half.y;
    const qz = @abs(p.z) - half.z;
    const ox = @max(qx, 0.0);
    const oy = @max(qy, 0.0);
    const oz = @max(qz, 0.0);
    const outside = @sqrt(ox * ox + oy * oy + oz * oz);
    const inside = @min(@max(qx, @max(qy, qz)), 0.0);
    return outside + inside;
}

fn rotateY(p: Vec3, c: f32, s: f32) Vec3 {
    return .{ .x = c * p.x + s * p.z, .y = p.y, .z = -s * p.x + c * p.z };
}

fn rotateX(p: Vec3, c: f32, s: f32) Vec3 {
    return .{ .x = p.x, .y = c * p.y - s * p.z, .z = s * p.y + c * p.z };
}

/// Sharp-featured CSG mechanical bracket SDF:
///   (Rotated Box \cup Angled Rib) \setminus (Cylinder Bore \cup Spherical Pocket)
pub fn evalSdf(p: Vec3) f32 {
    // 1. Rotated sharp box
    const pr = rotateX(rotateY(p, 0.9238795, 0.3826834), 0.9659258, 0.2588190);
    const main_box = boxSdf(pr, .{ .x = 1.28, .y = 1.05, .z = 1.18 });

    // 2. Sharp bevel cut plane: n . p - d
    const cut_plane = (0.57735027 * p.x + 0.57735027 * p.y + 0.57735027 * p.z) - 1.38;
    const beveled_box = @max(main_box, cut_plane);

    // 3. Protruding sharp fin/rib along +X/-Y
    const fin = boxSdf(
        .{ .x = p.x - 0.65, .y = p.y + 0.45, .z = p.z },
        .{ .x = 1.05, .y = 0.48, .z = 0.52 },
    );
    const body = @min(beveled_box, fin);

    // 4. Cylindrical through-bore along Z
    const cyl_r = @sqrt((p.x + 0.15) * (p.x + 0.15) + (p.y - 0.10) * (p.y - 0.10)) - 0.56;
    const cyl_z = @abs(p.z) - 2.2;
    const cyl = @max(cyl_r, cyl_z);

    // 5. Spherical corner pocket
    const sph = @sqrt((p.x - 0.95) * (p.x - 0.95) + (p.y - 0.72) * (p.y - 0.72) + (p.z + 0.75) * (p.z + 0.75)) - 0.78;

    return @max(body, @max(-cyl, -sph));
}

/// Normal via high-precision central differences on exact SDF
pub fn evalNormal(p: Vec3) Vec3 {
    const eps: f32 = 1.0e-4;
    const gx = evalSdf(.{ .x = p.x + eps, .y = p.y, .z = p.z }) - evalSdf(.{ .x = p.x - eps, .y = p.y, .z = p.z });
    const gy = evalSdf(.{ .x = p.x, .y = p.y + eps, .z = p.z }) - evalSdf(.{ .x = p.x, .y = p.y - eps, .z = p.z });
    const gz = evalSdf(.{ .x = p.x, .y = p.y, .z = p.z + eps }) - evalSdf(.{ .x = p.x, .y = p.y, .z = p.z - eps });
    const len = @sqrt(gx * gx + gy * gy + gz * gz);
    if (len < 1.0e-12) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
    const inv = 1.0 / len;
    return .{ .x = gx * inv, .y = gy * inv, .z = gz * inv };
}

/// Refine edge zero-crossing between inside/outside endpoints via bisection
pub fn findCrossing(a: Vec3, fa: f32, b: Vec3, fb: f32) Vec3 {
    var lo = a;
    var hi = b;
    var flo = fa;
    var fhi = fb;
    if (flo > 0.0) {
        lo = b;
        hi = a;
        flo = fb;
        fhi = fa;
    }
    var i: u32 = 0;
    while (i < 12) : (i += 1) {
        const mid = lo.add(hi).scale(0.5);
        const fmid = evalSdf(mid);
        if (fmid <= 0.0) {
            lo = mid;
            flo = fmid;
        } else {
            hi = mid;
            fhi = fmid;
        }
    }
    const denom = fhi - flo;
    const t: f32 = if (@abs(denom) > 1.0e-9) std.math.clamp(-flo / denom, 0.0, 1.0) else 0.5;
    return lo.add(hi.sub(lo).scale(t));
}
