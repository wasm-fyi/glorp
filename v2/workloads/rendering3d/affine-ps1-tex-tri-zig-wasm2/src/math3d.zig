const std = @import("std");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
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

    pub inline fn normalize(a: Vec3) Vec3 {
        const l = @sqrt(dot(a, a));
        if (l < 1e-8) return .{ .x = 0.0, .y = 0.0, .z = 1.0 };
        const inv = 1.0 / l;
        return .{ .x = a.x * inv, .y = a.y * inv, .z = a.z * inv };
    }
};

pub const Vec4 = struct {
    x: f32,
    y: f32,
    z: f32,
    w: f32,
};

pub const Mat4 = struct {
    m: [16]f32, // column-major

    pub fn mul(a: Mat4, b: Mat4) Mat4 {
        var r: Mat4 = .{ .m = @splat(0.0) };
        for (0..4) |col| {
            for (0..4) |row| {
                var sum: f32 = 0.0;
                for (0..4) |k| {
                    sum += a.m[k * 4 + row] * b.m[col * 4 + k];
                }
                r.m[col * 4 + row] = sum;
            }
        }
        return r;
    }

    pub fn transformPoint(a: Mat4, v: Vec3) Vec4 {
        return .{
            .x = a.m[0] * v.x + a.m[4] * v.y + a.m[8] * v.z + a.m[12],
            .y = a.m[1] * v.x + a.m[5] * v.y + a.m[9] * v.z + a.m[13],
            .z = a.m[2] * v.x + a.m[6] * v.y + a.m[10] * v.z + a.m[14],
            .w = a.m[3] * v.x + a.m[7] * v.y + a.m[11] * v.z + a.m[15],
        };
    }

    pub fn perspective(fov_y_rad: f32, aspect: f32, near: f32, far: f32) Mat4 {
        const f = 1.0 / @tan(fov_y_rad * 0.5);
        const nf = 1.0 / (near - far);
        return .{
            .m = .{
                f / aspect, 0, 0,                       0,
                0,          f, 0,                       0,
                0,          0, (far + near) * nf,       -1,
                0,          0, (2.0 * far * near) * nf, 0,
            },
        };
    }

    pub fn lookAt(eye: Vec3, target: Vec3, up: Vec3) Mat4 {
        const f = Vec3.sub(target, eye).normalize();
        const s = Vec3.cross(f, up).normalize();
        const u = Vec3.cross(s, f);
        return .{
            .m = .{
                s.x,  u.x,  -f.x, 0,
                s.y,  u.y,  -f.y, 0,
                s.z,  u.z,  -f.z, 0,
                -Vec3.dot(s, eye), -Vec3.dot(u, eye), Vec3.dot(f, eye), 1,
            },
        };
    }

    pub fn rotationY(angle: f32) Mat4 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{
            .m = .{
                c,  0, -s, 0,
                0,  1, 0,  0,
                s,  0, c,  0,
                0,  0, 0,  1,
            },
        };
    }
};
