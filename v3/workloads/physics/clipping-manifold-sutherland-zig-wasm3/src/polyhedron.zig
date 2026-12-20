const std = @import("std");
const m = @import("math3d.zig");
const Vec4 = m.Vec4;

pub const MAX_VERTS = 20;
pub const MAX_FACES = 12;
pub const MAX_FACE_VERTS = 8;

pub const PolyFace = struct {
    vert_count: u8 = 0,
    verts: [MAX_FACE_VERTS]u8 = @splat(0),
    normal: Vec4 = m.vec3(0, 1, 0),
    center: Vec4 = m.vec3(0, 0, 0),
};

pub const ConvexPolyhedron = struct {
    vert_count: u8 = 0,
    face_count: u8 = 0,
    verts: [MAX_VERTS]Vec4 = @splat(m.vec3(0, 0, 0)),
    faces: [MAX_FACES]PolyFace = @splat(.{}),
    centroid: Vec4 = m.vec3(0, 0, 0),

    pub fn finalizeFaces(self: *ConvexPolyhedron) void {
        var csum = m.vec3(0, 0, 0);
        for (0..self.vert_count) |i| {
            csum += self.verts[i];
        }
        self.centroid = csum * m.splat3(1.0 / @as(f32, @floatFromInt(self.vert_count)));

        for (0..self.face_count) |fi| {
            var f = &self.faces[fi];
            var fc = m.vec3(0, 0, 0);
            for (0..f.vert_count) |k| {
                fc += self.verts[f.verts[k]];
            }
            fc = fc * m.splat3(1.0 / @as(f32, @floatFromInt(f.vert_count)));
            f.center = fc;

            const p0 = self.verts[f.verts[0]];
            const p1 = self.verts[f.verts[1]];
            const p2 = self.verts[f.verts[2]];
            var n = m.norm3(m.cross3(p1 - p0, p2 - p0));
            if (m.dot3(n, fc - self.centroid) < 0.0) {
                n = -n;
                // Reverse winding so normal is CCW outward
                var lo: usize = 0;
                var hi: usize = f.vert_count - 1;
                while (lo < hi) {
                    const tmp = f.verts[lo];
                    f.verts[lo] = f.verts[hi];
                    f.verts[hi] = tmp;
                    lo += 1;
                    hi -= 1;
                }
            }
            f.normal = n;
        }
    }

    pub fn makeBox(hx: f32, hy: f32, hz: f32, xf: m.Transform) ConvexPolyhedron {
        var p: ConvexPolyhedron = .{};
        p.vert_count = 8;
        p.face_count = 6;
        const local = [8]Vec4{
            m.vec3(-hx, -hy, -hz), m.vec3(hx, -hy, -hz),
            m.vec3(hx, hy, -hz),   m.vec3(-hx, hy, -hz),
            m.vec3(-hx, -hy, hz),  m.vec3(hx, -hy, hz),
            m.vec3(hx, hy, hz),    m.vec3(-hx, hy, hz),
        };
        for (0..8) |i| p.verts[i] = xf.applyPoint(local[i]);

        const quads = [6][4]u8{
            .{ 0, 3, 2, 1 }, // -Z
            .{ 4, 5, 6, 7 }, // +Z
            .{ 0, 1, 5, 4 }, // -Y
            .{ 2, 3, 7, 6 }, // +Y
            .{ 0, 4, 7, 3 }, // -X
            .{ 1, 2, 6, 5 }, // +X
        };
        for (0..6) |fi| {
            p.faces[fi].vert_count = 4;
            for (0..4) |k| p.faces[fi].verts[k] = quads[fi][k];
        }
        p.finalizeFaces();
        return p;
    }

    pub fn makeOctagonalPrism(rx: f32, rz: f32, hy: f32, xf: m.Transform) ConvexPolyhedron {
        var p: ConvexPolyhedron = .{};
        p.vert_count = 16;
        p.face_count = 10;

        for (0..8) |i| {
            const ang = @as(f32, @floatFromInt(i)) * (std.math.pi * 0.25) + 0.1963495;
            const cx = rx * std.math.cos(ang);
            const cz = rz * std.math.sin(ang);
            p.verts[i] = xf.applyPoint(m.vec3(cx, -hy, cz));
            p.verts[i + 8] = xf.applyPoint(m.vec3(cx, hy, cz));
        }

        // Bottom octagon (0..7) & Top octagon (8..15)
        p.faces[0].vert_count = 8;
        p.faces[1].vert_count = 8;
        for (0..8) |k| {
            p.faces[0].verts[k] = @intCast(7 - k);
            p.faces[1].verts[k] = @intCast(8 + k);
        }

        // 8 side quads
        for (0..8) |s| {
            const next = (s + 1) & 7;
            p.faces[2 + s].vert_count = 4;
            p.faces[2 + s].verts[0] = @intCast(s);
            p.faces[2 + s].verts[1] = @intCast(next);
            p.faces[2 + s].verts[2] = @intCast(8 + next);
            p.faces[2 + s].verts[3] = @intCast(8 + s);
        }

        p.finalizeFaces();
        return p;
    }

    pub fn makeFrustumWedge(bx: f32, bz: f32, tx: f32, tz: f32, hy: f32, xf: m.Transform) ConvexPolyhedron {
        var p: ConvexPolyhedron = .{};
        p.vert_count = 8;
        p.face_count = 6;
        const local = [8]Vec4{
            m.vec3(-bx, -hy, -bz), m.vec3(bx, -hy, -bz),
            m.vec3(bx, -hy, bz),   m.vec3(-bx, -hy, bz),
            m.vec3(-tx, hy, -tz),  m.vec3(tx, hy, -tz),
            m.vec3(tx, hy, tz),    m.vec3(-tx, hy, tz),
        };
        for (0..8) |i| p.verts[i] = xf.applyPoint(local[i]);

        const quads = [6][4]u8{
            .{ 0, 3, 2, 1 }, // bottom
            .{ 4, 5, 6, 7 }, // top
            .{ 0, 1, 5, 4 }, // -Z
            .{ 2, 3, 7, 6 }, // +Z
            .{ 0, 4, 7, 3 }, // -X
            .{ 1, 2, 6, 5 }, // +X
        };
        for (0..6) |fi| {
            p.faces[fi].vert_count = 4;
            for (0..4) |k| p.faces[fi].verts[k] = quads[fi][k];
        }
        p.finalizeFaces();
        return p;
    }

    pub fn supportInterval(self: *const ConvexPolyhedron, axis: Vec4) struct { min: f32, max: f32 } {
        var mn: f32 = 1e30;
        var mx: f32 = -1e30;
        for (0..self.vert_count) |i| {
            const d = m.dot3(self.verts[i], axis);
            if (d < mn) mn = d;
            if (d > mx) mx = d;
        }
        return .{ .min = mn, .max = mx };
    }
};
