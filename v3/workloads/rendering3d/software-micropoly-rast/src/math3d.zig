const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const I32x4 = @Vector(4, i32);

pub const Vec2 = struct {
    x: f32,
    y: f32,

    pub inline fn init(x: f32, y: f32) Vec2 {
        return .{ .x = x, .y = y };
    }
};

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn zero() Vec3 {
        return .{ .x = 0, .y = 0, .z = 0 };
    }

    pub inline fn add(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x + o.x, .y = self.y + o.y, .z = self.z + o.z };
    }

    pub inline fn sub(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x - o.x, .y = self.y - o.y, .z = self.z - o.z };
    }

    pub inline fn mul(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x * o.x, .y = self.y * o.y, .z = self.z * o.z };
    }

    pub inline fn scale(self: Vec3, s: f32) Vec3 {
        return .{ .x = self.x * s, .y = self.y * s, .z = self.z * s };
    }

    pub inline fn dot(self: Vec3, o: Vec3) f32 {
        return self.x * o.x + self.y * o.y + self.z * o.z;
    }

    pub inline fn cross(self: Vec3, o: Vec3) Vec3 {
        return .{
            .x = self.y * o.z - self.z * o.y,
            .y = self.z * o.x - self.x * o.z,
            .z = self.x * o.y - self.y * o.x,
        };
    }

    pub inline fn normalize(self: Vec3) Vec3 {
        const l2 = self.dot(self);
        if (l2 > 1e-12) {
            return self.scale(1.0 / @sqrt(l2));
        }
        return .{ .x = 0, .y = 1, .z = 0 };
    }
};

pub const Vec4 = struct {
    x: f32,
    y: f32,
    z: f32,
    w: f32,
};

pub const Mat4 = struct {
    m: [16]f32,

    pub fn mul(a: Mat4, b: Mat4) Mat4 {
        var out: Mat4 = undefined;
        for (0..4) |r| {
            for (0..4) |c| {
                var sum: f32 = 0.0;
                for (0..4) |k| {
                    sum += a.m[r * 4 + k] * b.m[k * 4 + c];
                }
                out.m[r * 4 + c] = sum;
            }
        }
        return out;
    }

    pub fn translateScale(tx: f32, ty: f32, tz: f32, sx: f32, sy: f32, sz: f32) Mat4 {
        return .{
            .m = .{
                sx,  0.0, 0.0, tx,
                0.0, sy,  0.0, ty,
                0.0, 0.0, sz,  tz,
                0.0, 0.0, 0.0, 1.0,
            },
        };
    }

    pub fn lookAt(eye: Vec3, target: Vec3, up_in: Vec3) Mat4 {
        const f = target.sub(eye).normalize();
        const s = f.cross(up_in).normalize();
        const u = s.cross(f);
        return .{
            .m = .{
                s.x,  s.y,  s.z,  -s.dot(eye),
                u.x,  u.y,  u.z,  -u.dot(eye),
                -f.x, -f.y, -f.z, f.dot(eye),
                0.0,  0.0,  0.0,  1.0,
            },
        };
    }

    pub fn perspective(fov_y_rad: f32, aspect: f32, znear: f32, zfar: f32) Mat4 {
        const f = 1.0 / @tan(fov_y_rad * 0.5);
        const nf = 1.0 / (znear - zfar);
        return .{
            .m = .{
                f / aspect, 0.0, 0.0,                   0.0,
                0.0,        f,   0.0,                   0.0,
                0.0,        0.0, zfar * nf,             znear * zfar * nf,
                0.0,        0.0, -1.0,                  0.0,
            },
        };
    }

    pub inline fn mulVec3Point(self: Mat4, p: Vec3) Vec4 {
        return .{
            .x = self.m[0] * p.x + self.m[1] * p.y + self.m[2] * p.z + self.m[3],
            .y = self.m[4] * p.x + self.m[5] * p.y + self.m[6] * p.z + self.m[7],
            .z = self.m[8] * p.x + self.m[9] * p.y + self.m[10] * p.z + self.m[11],
            .w = self.m[12] * p.x + self.m[13] * p.y + self.m[14] * p.z + self.m[15],
        };
    }
};
