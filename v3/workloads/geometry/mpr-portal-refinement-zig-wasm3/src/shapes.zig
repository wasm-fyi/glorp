const v = @import("vec.zig");
const Vec4 = v.Vec4;
const Quat = v.Quat;

pub const ShapeKind = enum(u8) {
    box,
    ellipsoid,
    capsule,
    cylinder,
    polyhedron,
};

pub const ConvexShape = struct {
    kind: ShapeKind,
    center: Vec4,
    rot: Quat,
    extents: Vec4, // box half-extents, ellipsoid radii, capsule (half_len, radius, 0), cylinder (half_h, radius, 0)
    verts: [20]Vec4,
    num_verts: u32,

    pub fn support(self: *const ConvexShape, dir_world: Vec4) Vec4 {
        const d = self.rot.unrotate(dir_world);
        const local_sup = switch (self.kind) {
            .box => v.vec3(
                if (d[0] >= 0.0) self.extents[0] else -self.extents[0],
                if (d[1] >= 0.0) self.extents[1] else -self.extents[1],
                if (d[2] >= 0.0) self.extents[2] else -self.extents[2],
            ),
            .ellipsoid => blk: {
                const sd = self.extents * d;
                const l2 = v.lenSq3(sd);
                if (l2 > 1e-16) {
                    const inv = 1.0 / @sqrt(l2);
                    break :blk (self.extents * self.extents * d) * v.splat3(inv);
                }
                break :blk v.vec3(self.extents[0], 0.0, 0.0);
            },
            .capsule => blk: {
                // Aligned along local Z with half-segment extents[0] and radius extents[1]
                const dn = v.norm3(d);
                const hz = if (d[2] >= 0.0) self.extents[0] else -self.extents[0];
                break :blk v.vec3(0.0, 0.0, hz) + dn * v.splat3(self.extents[1]);
            },
            .cylinder => blk: {
                // Aligned along local Z with half-height extents[0] and radius extents[1]
                const hz = if (d[2] >= 0.0) self.extents[0] else -self.extents[0];
                const r2 = d[0] * d[0] + d[1] * d[1];
                if (r2 > 1e-16) {
                    const s = self.extents[1] / @sqrt(r2);
                    break :blk v.vec3(d[0] * s, d[1] * s, hz);
                }
                break :blk v.vec3(0.0, 0.0, hz);
            },
            .polyhedron => blk: {
                var best_dot: f32 = -1e30;
                var best_v = self.verts[0];
                var i: u32 = 0;
                while (i < self.num_verts) : (i += 1) {
                    const dp = v.dot3(self.verts[i], d);
                    if (dp > best_dot) {
                        best_dot = dp;
                        best_v = self.verts[i];
                    }
                }
                break :blk best_v;
            },
        };
        return self.center + self.rot.rotate(local_sup);
    }
};

pub fn makeBox(center: Vec4, half_ext: Vec4, rot: Quat) ConvexShape {
    return .{
        .kind = .box,
        .center = center,
        .rot = rot,
        .extents = half_ext,
        .verts = undefined,
        .num_verts = 0,
    };
}

pub fn makeEllipsoid(center: Vec4, radii: Vec4, rot: Quat) ConvexShape {
    return .{
        .kind = .ellipsoid,
        .center = center,
        .rot = rot,
        .extents = radii,
        .verts = undefined,
        .num_verts = 0,
    };
}

pub fn makeCapsule(center: Vec4, half_len: f32, radius: f32, rot: Quat) ConvexShape {
    return .{
        .kind = .capsule,
        .center = center,
        .rot = rot,
        .extents = v.vec3(half_len, radius, 0.0),
        .verts = undefined,
        .num_verts = 0,
    };
}

pub fn makeCylinder(center: Vec4, half_h: f32, radius: f32, rot: Quat) ConvexShape {
    return .{
        .kind = .cylinder,
        .center = center,
        .rot = rot,
        .extents = v.vec3(half_h, radius, 0.0),
        .verts = undefined,
        .num_verts = 0,
    };
}

pub fn makeIcosahedron(center: Vec4, radius: f32, rot: Quat) ConvexShape {
    const phi: f32 = (1.0 + @sqrt(5.0)) * 0.5;
    const inv = radius / @sqrt(1.0 + phi * phi);
    const a = inv;
    const b = phi * inv;

    var s = ConvexShape{
        .kind = .polyhedron,
        .center = center,
        .rot = rot,
        .extents = v.vec3(radius, radius, radius),
        .verts = undefined,
        .num_verts = 12,
    };
    const raw = [12]Vec4{
        v.vec3(-a, b, 0.0),  v.vec3(a, b, 0.0),  v.vec3(-a, -b, 0.0), v.vec3(a, -b, 0.0),
        v.vec3(0.0, -a, b),  v.vec3(0.0, a, b),  v.vec3(0.0, -a, -b), v.vec3(0.0, a, -b),
        v.vec3(b, 0.0, -a),  v.vec3(b, 0.0, a),  v.vec3(-b, 0.0, -a), v.vec3(-b, 0.0, a),
    };
    for (raw, 0..) |pt, idx| {
        s.verts[idx] = pt;
    }
    return s;
}
