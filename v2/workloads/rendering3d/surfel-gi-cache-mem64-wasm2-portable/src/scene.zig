const std = @import("std");
const m = @import("math3d.zig");

const Vec3 = m.Vec3;

pub const SpherePrim = struct {
    center: Vec3,
    radius: f32,
    albedo: Vec3,
};

pub const BoxPrim = struct {
    bmin: Vec3,
    bmax: Vec3,
    albedo: Vec3,
    checker: bool,
};

pub const Hit = struct {
    hit: bool,
    t: f32,
    pos: Vec3,
    normal: Vec3,
    albedo: Vec3,
    is_light: bool,
};

pub const Scene = struct {
    spheres: [3]SpherePrim,
    boxes: [7]BoxPrim,
    light_pos: Vec3,
    light_radius: f32,
    light_emit: Vec3,

    pub fn forFrame(frame: u32) Scene {
        const t = @as(f32, @floatFromInt(frame)) * 0.25;
        return .{
            .spheres = .{
                .{ .center = Vec3.init(-0.72, 0.52, -1.35), .radius = 0.52, .albedo = Vec3.init(0.86, 0.36, 0.28) },
                .{ .center = Vec3.init(0.75, 0.58 + 0.08 * @sin(t), -1.85), .radius = 0.58, .albedo = Vec3.init(0.32, 0.72, 0.88) },
                .{ .center = Vec3.init(0.05, 0.30, -0.78), .radius = 0.30, .albedo = Vec3.init(0.88, 0.82, 0.44) },
            },
            .boxes = .{
                // Floor
                .{ .bmin = Vec3.init(-2.8, -0.2, -4.0), .bmax = Vec3.init(2.8, 0.0, 1.5), .albedo = Vec3.init(0.76, 0.74, 0.70), .checker = true },
                // Ceiling
                .{ .bmin = Vec3.init(-2.8, 2.8, -4.0), .bmax = Vec3.init(2.8, 3.0, 1.5), .albedo = Vec3.init(0.74, 0.74, 0.72), .checker = false },
                // Back wall
                .{ .bmin = Vec3.init(-2.8, 0.0, -4.1), .bmax = Vec3.init(2.8, 2.8, -3.9), .albedo = Vec3.init(0.75, 0.73, 0.69), .checker = false },
                // Left red wall
                .{ .bmin = Vec3.init(-2.9, 0.0, -4.0), .bmax = Vec3.init(-2.7, 2.8, 1.5), .albedo = Vec3.init(0.85, 0.22, 0.20), .checker = false },
                // Right blue-green wall
                .{ .bmin = Vec3.init(2.7, 0.0, -4.0), .bmax = Vec3.init(2.9, 2.8, 1.5), .albedo = Vec3.init(0.20, 0.76, 0.42), .checker = false },
                // Architectural pillar 1
                .{ .bmin = Vec3.init(-1.55, 0.0, -2.85), .bmax = Vec3.init(-0.95, 1.65, -2.25), .albedo = Vec3.init(0.82, 0.78, 0.72), .checker = false },
                // Architectural block 2
                .{ .bmin = Vec3.init(1.10, 0.0, -3.15), .bmax = Vec3.init(1.85, 0.95, -2.35), .albedo = Vec3.init(0.78, 0.72, 0.64), .checker = false },
            },
            .light_pos = Vec3.init(0.45 * @sin(t * 1.3), 2.55, -1.75 + 0.3 * @cos(t)),
            .light_radius = 0.42,
            .light_emit = Vec3.init(16.0, 14.0, 11.5),
        };
    }

    pub fn trace(self: *const Scene, orig: Vec3, dir: Vec3, t_max: f32) Hit {
        var best_t = t_max;
        var best_n = Vec3.init(0, 1, 0);
        var best_alb = Vec3.zero();
        var hit_found = false;
        var is_light = false;

        // Light proxy sphere
        {
            const oc = orig.sub(self.light_pos);
            const b = oc.dot(dir);
            const r = self.light_radius * 0.45;
            const c = oc.dot(oc) - r * r;
            const disc = b * b - c;
            if (disc > 0.0) {
                const t = -b - @sqrt(disc);
                if (t > 1e-4 and t < best_t) {
                    best_t = t;
                    best_n = orig.add(dir.scale(t)).sub(self.light_pos).normalize();
                    best_alb = self.light_emit;
                    hit_found = true;
                    is_light = true;
                }
            }
        }

        for (self.spheres) |s| {
            const oc = orig.sub(s.center);
            const b = oc.dot(dir);
            const c = oc.dot(oc) - s.radius * s.radius;
            const disc = b * b - c;
            if (disc > 0.0) {
                const sq = @sqrt(disc);
                var t = -b - sq;
                if (t <= 1e-4) t = -b + sq;
                if (t > 1e-4 and t < best_t) {
                    best_t = t;
                    best_n = orig.add(dir.scale(t)).sub(s.center).normalize();
                    best_alb = s.albedo;
                    hit_found = true;
                    is_light = false;
                }
            }
        }

        for (self.boxes) |bx| {
            var tmin: f32 = 1e-4;
            var tmax: f32 = best_t;
            var hit_axis: u32 = 0;
            var hit_sign: f32 = 1.0;
            var ok = true;

            inline for (0..3) |ax| {
                const o = switch (ax) {
                    0 => orig.x,
                    1 => orig.y,
                    else => orig.z,
                };
                const d = switch (ax) {
                    0 => dir.x,
                    1 => dir.y,
                    else => dir.z,
                };
                const mn = switch (ax) {
                    0 => bx.bmin.x,
                    1 => bx.bmin.y,
                    else => bx.bmin.z,
                };
                const mx = switch (ax) {
                    0 => bx.bmax.x,
                    1 => bx.bmax.y,
                    else => bx.bmax.z,
                };
                if (@abs(d) < 1e-8) {
                    if (o < mn or o > mx) ok = false;
                } else {
                    const inv = 1.0 / d;
                    var t1 = (mn - o) * inv;
                    var t2 = (mx - o) * inv;
                    var sgn: f32 = -1.0;
                    if (t1 > t2) {
                        const tmp = t1;
                        t1 = t2;
                        t2 = tmp;
                        sgn = 1.0;
                    }
                    if (t1 > tmin) {
                        tmin = t1;
                        hit_axis = ax;
                        hit_sign = sgn;
                    }
                    if (t2 < tmax) tmax = t2;
                    if (tmin > tmax) ok = false;
                }
            }

            if (ok and tmin > 1e-4 and tmin < best_t) {
                best_t = tmin;
                best_n = switch (hit_axis) {
                    0 => Vec3.init(hit_sign, 0, 0),
                    1 => Vec3.init(0, hit_sign, 0),
                    else => Vec3.init(0, 0, hit_sign),
                };
                const p = orig.add(dir.scale(best_t));
                if (bx.checker) {
                    const cx: i32 = @as(i32, @intFromFloat(@floor(p.x * 2.0))) + @as(i32, @intFromFloat(@floor(p.z * 2.0)));
                    best_alb = if ((cx & 1) == 0) Vec3.init(0.80, 0.78, 0.74) else Vec3.init(0.32, 0.34, 0.38);
                } else {
                    best_alb = bx.albedo;
                }
                hit_found = true;
                is_light = false;
            }
        }

        if (!hit_found) {
            return .{
                .hit = false,
                .t = t_max,
                .pos = Vec3.zero(),
                .normal = Vec3.init(0, 1, 0),
                .albedo = Vec3.init(0.06, 0.08, 0.12),
                .is_light = false,
            };
        }
        return .{
            .hit = true,
            .t = best_t,
            .pos = orig.add(dir.scale(best_t)),
            .normal = best_n,
            .albedo = best_alb,
            .is_light = is_light,
        };
    }

    pub fn evalDirectLight(self: *const Scene, pos: Vec3, n: Vec3, rng: *m.Pcg32) Vec3 {
        const u = rng.nextF32() * 2.0 - 1.0;
        const phi = m.TAU * rng.nextF32();
        const rxy = @sqrt(@max(0.0, 1.0 - u * u));
        const lp = self.light_pos.add(Vec3.init(rxy * @cos(phi), u, rxy * @sin(phi)).scale(self.light_radius * 0.42));
        const to_l = lp.sub(pos);
        const d2 = to_l.lenSq();
        const dist = @sqrt(@max(d2, 1e-6));
        const ldir = to_l.scale(1.0 / dist);
        const cos_n = n.dot(ldir);
        if (cos_n <= 1e-4) return Vec3.zero();

        const sh = self.trace(pos.add(n.scale(1e-3)), ldir, dist - 0.02);
        if (sh.hit and !sh.is_light) return Vec3.zero();
        return self.light_emit.scale(cos_n / (d2 + 0.18) * 0.35);
    }
};
