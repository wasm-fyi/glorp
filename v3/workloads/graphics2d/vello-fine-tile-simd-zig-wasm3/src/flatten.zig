const std = @import("std");

pub const Vec2 = struct {
    x: f32,
    y: f32,
};

pub const Segment = struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
};

pub const FillRule = enum(u8) {
    non_zero = 0,
    even_odd = 1,
};

pub const PathCmd = union(enum) {
    move_to: Vec2,
    line_to: Vec2,
    quad_to: struct { c: Vec2, p: Vec2 },
    cubic_to: struct { c1: Vec2, c2: Vec2, p: Vec2 },
    close: void,
};

pub const Affine = struct {
    m00: f32 = 1.0,
    m01: f32 = 0.0,
    m10: f32 = 0.0,
    m11: f32 = 1.0,
    tx: f32 = 0.0,
    ty: f32 = 0.0,

    pub inline fn apply(self: Affine, p: Vec2) Vec2 {
        return .{
            .x = self.m00 * p.x + self.m01 * p.y + self.tx,
            .y = self.m10 * p.x + self.m11 * p.y + self.ty,
        };
    }

    pub fn rotationAround(cx: f32, cy: f32, angle: f32, dx: f32, dy: f32) Affine {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{
            .m00 = c,
            .m01 = -s,
            .m10 = s,
            .m11 = c,
            .tx = cx - c * cx + s * cy + dx,
            .ty = cy - s * cx - c * cy + dy,
        };
    }
};

pub const PathBuilder = struct {
    allocator: std.mem.Allocator,
    cmds: std.ArrayListUnmanaged(PathCmd) = .empty,

    pub fn init(allocator: std.mem.Allocator) PathBuilder {
        return .{ .allocator = allocator };
    }

    pub fn clear(self: *PathBuilder) void {
        self.cmds.items.len = 0;
    }

    pub fn moveTo(self: *PathBuilder, x: f32, y: f32) !void {
        try self.cmds.append(self.allocator, .{ .move_to = .{ .x = x, .y = y } });
    }

    pub fn lineTo(self: *PathBuilder, x: f32, y: f32) !void {
        try self.cmds.append(self.allocator, .{ .line_to = .{ .x = x, .y = y } });
    }

    pub fn quadTo(self: *PathBuilder, cx: f32, cy: f32, x: f32, y: f32) !void {
        try self.cmds.append(self.allocator, .{ .quad_to = .{
            .c = .{ .x = cx, .y = cy },
            .p = .{ .x = x, .y = y },
        } });
    }

    pub fn cubicTo(self: *PathBuilder, c1x: f32, c1y: f32, c2x: f32, c2y: f32, x: f32, y: f32) !void {
        try self.cmds.append(self.allocator, .{ .cubic_to = .{
            .c1 = .{ .x = c1x, .y = c1y },
            .c2 = .{ .x = c2x, .y = c2y },
            .p = .{ .x = x, .y = y },
        } });
    }

    pub fn close(self: *PathBuilder) !void {
        try self.cmds.append(self.allocator, .close);
    }

    pub fn addRect(self: *PathBuilder, x0: f32, y0: f32, x1: f32, y1: f32) !void {
        try self.moveTo(x0, y0);
        try self.lineTo(x1, y0);
        try self.lineTo(x1, y1);
        try self.lineTo(x0, y1);
        try self.close();
    }

    pub fn addCircle(self: *PathBuilder, cx: f32, cy: f32, r: f32) !void {
        // 4-cubic circle approximation (kappa = 0.5522847498)
        const k: f32 = 0.55228475 * r;
        try self.moveTo(cx + r, cy);
        try self.cubicTo(cx + r, cy + k, cx + k, cy + r, cx, cy + r);
        try self.cubicTo(cx - k, cy + r, cx - r, cy + k, cx - r, cy);
        try self.cubicTo(cx - r, cy - k, cx - k, cy - r, cx, cy - r);
        try self.cubicTo(cx + k, cy - r, cx + r, cy - k, cx + r, cy);
        try self.close();
    }
};

fn emitSeg(allocator: std.mem.Allocator, out: *std.ArrayListUnmanaged(Segment), a: Vec2, b: Vec2) !void {
    // Horizontal segments contribute zero vertical winding
    if (@abs(b.y - a.y) < 1e-6) return;
    try out.append(allocator, .{ .x0 = a.x, .y0 = a.y, .x1 = b.x, .y1 = b.y });
}

/// Wang's formula adaptive flattening for quadratic Bézier curves.
fn flattenQuad(
    allocator: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(Segment),
    p0: Vec2,
    p1: Vec2,
    p2: Vec2,
    tol: f32,
) !void {
    const ddx = p0.x - 2.0 * p1.x + p2.x;
    const ddy = p0.y - 2.0 * p1.y + p2.y;
    const err = @sqrt(ddx * ddx + ddy * ddy);
    const n_f = @ceil(@sqrt(err / (4.0 * tol)));
    const steps: usize = @intFromFloat(@min(@max(n_f, 1.0), 48.0));
    const inv_n = 1.0 / @as(f32, @floatFromInt(steps));

    var prev = p0;
    var i: usize = 1;
    while (i <= steps) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) * inv_n;
        const u = 1.0 - t;
        const cur = Vec2{
            .x = u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x,
            .y = u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y,
        };
        try emitSeg(allocator, out, prev, cur);
        prev = cur;
    }
}

/// Wang's formula adaptive flattening for cubic Bézier curves.
fn flattenCubic(
    allocator: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(Segment),
    p0: Vec2,
    p1: Vec2,
    p2: Vec2,
    p3: Vec2,
    tol: f32,
) !void {
    const a1x = p0.x - 2.0 * p1.x + p2.x;
    const a1y = p0.y - 2.0 * p1.y + p2.y;
    const a2x = p1.x - 2.0 * p2.x + p3.x;
    const a2y = p1.y - 2.0 * p2.y + p3.y;
    const err = @max(@sqrt(a1x * a1x + a1y * a1y), @sqrt(a2x * a2x + a2y * a2y));
    const n_f = @ceil(@sqrt(0.75 * err / tol));
    const steps: usize = @intFromFloat(@min(@max(n_f, 1.0), 64.0));
    const inv_n = 1.0 / @as(f32, @floatFromInt(steps));

    var prev = p0;
    var i: usize = 1;
    while (i <= steps) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) * inv_n;
        const u = 1.0 - t;
        const u_sq = u * u;
        const t_sq = t * t;
        const cur = Vec2{
            .x = u_sq * u * p0.x + 3.0 * u_sq * t * p1.x + 3.0 * u * t_sq * p2.x + t_sq * t * p3.x,
            .y = u_sq * u * p0.y + 3.0 * u_sq * t * p1.y + 3.0 * u * t_sq * p2.y + t_sq * t * p3.y,
        };
        try emitSeg(allocator, out, prev, cur);
        prev = cur;
    }
}

/// Flatten a PathBuilder under `xform` into screen-space line segments.
pub fn flattenPath(
    allocator: std.mem.Allocator,
    cmds: []const PathCmd,
    xform: Affine,
    tol: f32,
    out: *std.ArrayListUnmanaged(Segment),
) !void {
    out.items.len = 0;
    var cur = Vec2{ .x = 0, .y = 0 };
    var start = Vec2{ .x = 0, .y = 0 };
    var has_subpath = false;

    for (cmds) |cmd| {
        switch (cmd) {
            .move_to => |p| {
                if (has_subpath) {
                    try emitSeg(allocator, out, cur, start);
                }
                cur = xform.apply(p);
                start = cur;
                has_subpath = true;
            },
            .line_to => |p| {
                const np = xform.apply(p);
                try emitSeg(allocator, out, cur, np);
                cur = np;
            },
            .quad_to => |q| {
                const c = xform.apply(q.c);
                const np = xform.apply(q.p);
                try flattenQuad(allocator, out, cur, c, np, tol);
                cur = np;
            },
            .cubic_to => |cb| {
                const c1 = xform.apply(cb.c1);
                const c2 = xform.apply(cb.c2);
                const np = xform.apply(cb.p);
                try flattenCubic(allocator, out, cur, c1, c2, np, tol);
                cur = np;
            },
            .close => {
                if (has_subpath) {
                    try emitSeg(allocator, out, cur, start);
                    cur = start;
                    has_subpath = false;
                }
            },
        }
    }
    if (has_subpath) {
        try emitSeg(allocator, out, cur, start);
    }
}

/// Expand a closed polyline into a filled stroke ribbon (width `stroke_w`) with miter/bevel joins.
pub fn expandStrokedPolyline(
    allocator: std.mem.Allocator,
    pts: []const Vec2,
    stroke_w: f32,
    xform: Affine,
    out: *std.ArrayListUnmanaged(Segment),
) !void {
    out.items.len = 0;
    if (pts.len < 2) return;
    const hw = 0.5 * stroke_w;

    var i: usize = 0;
    while (i < pts.len) : (i += 1) {
        const a = xform.apply(pts[i]);
        const b = xform.apply(pts[(i + 1) % pts.len]);
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 1e-4) continue;
        const nx = -dy / len * hw;
        const ny = dx / len * hw;

        // Emit oriented capsule quad for each stroke segment (unioned by NonZero fill rule!)
        const q0 = Vec2{ .x = a.x + nx, .y = a.y + ny };
        const q1 = Vec2{ .x = b.x + nx, .y = b.y + ny };
        const q2 = Vec2{ .x = b.x - nx, .y = b.y - ny };
        const q3 = Vec2{ .x = a.x - nx, .y = a.y - ny };
        try emitSeg(allocator, out, q0, q1);
        try emitSeg(allocator, out, q1, q2);
        try emitSeg(allocator, out, q2, q3);
        try emitSeg(allocator, out, q3, q0);

        // Emit octagonal round-join cap at vertex `a`
        const cap_n: usize = 8;
        var k: usize = 0;
        while (k < cap_n) : (k += 1) {
            const ang0 = @as(f32, @floatFromInt(k)) * (2.0 * std.math.pi / @as(f32, @floatFromInt(cap_n)));
            const ang1 = @as(f32, @floatFromInt(k + 1)) * (2.0 * std.math.pi / @as(f32, @floatFromInt(cap_n)));
            const p0 = Vec2{ .x = a.x + hw * @cos(ang0), .y = a.y + hw * @sin(ang0) };
            const p1 = Vec2{ .x = a.x + hw * @cos(ang1), .y = a.y + hw * @sin(ang1) };
            try emitSeg(allocator, out, p0, p1);
        }
    }
}
