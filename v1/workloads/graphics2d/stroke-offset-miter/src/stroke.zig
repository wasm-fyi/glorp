const std = @import("std");
const geom = @import("geom.zig");
const Vec2 = geom.Vec2;

pub const CapStyle = enum(u8) {
    butt = 0,
    round = 1,
    square = 2,
};

pub const JoinStyle = enum(u8) {
    miter = 0,
    bevel = 1,
    round = 2,
};

pub const StrokeConfig = struct {
    width: f64 = 10.0,
    miter_limit: f64 = 4.0,
    cap: CapStyle = .butt,
    join: JoinStyle = .miter,
    arc_tolerance: f64 = 0.15,
    closed: bool = false,
};

pub const StrokeResult = struct {
    left: std.ArrayListUnmanaged(Vec2) = .empty,
    right: std.ArrayListUnmanaged(Vec2) = .empty,
    /// Combined single-contour outline for open paths, or outer+inner concatenation for closed paths.
    outline: std.ArrayListUnmanaged(Vec2) = .empty,
    miter_count: u32 = 0,
    bevel_fallback_count: u32 = 0,
    round_join_count: u32 = 0,
};

const Segment = struct {
    p0: Vec2,
    p1: Vec2,
    dir: Vec2,
    normal_l: Vec2, // left normal (-dy, dx)
    normal_r: Vec2, // right normal (dy, -dx)
};

fn buildSegments(
    alloc: std.mem.Allocator,
    input: []const Vec2,
    closed: bool,
) !std.ArrayListUnmanaged(Segment) {
    var clean: std.ArrayListUnmanaged(Vec2) = .empty;
    for (input) |p| {
        if (clean.items.len == 0 or p.sub(clean.items[clean.items.len - 1]).lenSq() > 1e-12) {
            try clean.append(alloc, p);
        }
    }
    if (closed and clean.items.len > 1) {
        if (clean.items[0].sub(clean.items[clean.items.len - 1]).lenSq() <= 1e-12) {
            _ = clean.pop();
        }
    }

    var segs: std.ArrayListUnmanaged(Segment) = .empty;
    if (clean.items.len < 2) return segs;

    for (1..clean.items.len) |i| {
        const p0 = clean.items[i - 1];
        const p1 = clean.items[i];
        if (p1.sub(p0).normalize()) |d| {
            try segs.append(alloc, .{
                .p0 = p0,
                .p1 = p1,
                .dir = d,
                .normal_l = d.perpLeft(),
                .normal_r = d.perpRight(),
            });
        }
    }
    if (closed) {
        const p0 = clean.items[clean.items.len - 1];
        const p1 = clean.items[0];
        if (p1.sub(p0).normalize()) |d| {
            try segs.append(alloc, .{
                .p0 = p0,
                .p1 = p1,
                .dir = d,
                .normal_l = d.perpLeft(),
                .normal_r = d.perpRight(),
            });
        }
    }
    return segs;
}

fn emitJoin(
    alloc: std.mem.Allocator,
    res: *StrokeResult,
    s0: Segment,
    s1: Segment,
    half_w: f64,
    cfg: StrokeConfig,
) !void {
    const vertex = s0.p1;
    const l0 = vertex.add(s0.normal_l.scale(half_w));
    const l1 = vertex.add(s1.normal_l.scale(half_w));
    const r0 = vertex.add(s0.normal_r.scale(half_w));
    const r1 = vertex.add(s1.normal_r.scale(half_w));

    const cross_z = s0.dir.cross(s1.dir);
    const dot_d = std.math.clamp(s0.dir.dot(s1.dir), -1.0, 1.0);

    // Nearly collinear continuation
    if (@abs(cross_z) < 1e-8 and dot_d > 0.0) {
        try res.left.append(alloc, l0);
        try res.right.append(alloc, r0);
        return;
    }

    // Check miter ratio: 1 / sin(theta/2) = sqrt(2 / (1 + dot_d))
    // where theta is the exterior turning angle supplement (interior angle).
    const one_plus_dot = 1.0 + dot_d;
    const miter_exceeded = if (one_plus_dot <= 1e-9)
        true
    else
        @sqrt(2.0 / one_plus_dot) > cfg.miter_limit;

    // Turning left (cross_z > 0): right side is OUTER, left side is INNER.
    // Turning right (cross_z < 0): left side is OUTER, right side is INNER.
    const left_is_outer = cross_z < 0.0;

    const effective_join: JoinStyle = if (cfg.join == .miter and miter_exceeded)
        .bevel
    else
        cfg.join;

    if (cfg.join == .miter and miter_exceeded) {
        res.bevel_fallback_count += 1;
    }

    // Outer side
    const outer_buf = if (left_is_outer) &res.left else &res.right;
    const outer_p0 = if (left_is_outer) l0 else r0;
    const outer_p1 = if (left_is_outer) l1 else r1;
    const outer_n0 = if (left_is_outer) s0.normal_l else s0.normal_r;
    const outer_n1 = if (left_is_outer) s1.normal_l else s1.normal_r;

    switch (effective_join) {
        .miter => {
            if (geom.intersectLines(outer_p0, s0.dir, outer_p1, s1.dir)) |apex| {
                try outer_buf.append(alloc, apex);
                res.miter_count += 1;
            } else {
                try outer_buf.append(alloc, outer_p0);
                try outer_buf.append(alloc, outer_p1);
                res.bevel_fallback_count += 1;
            }
        },
        .bevel => {
            try outer_buf.append(alloc, outer_p0);
            try outer_buf.append(alloc, outer_p1);
        },
        .round => {
            try outer_buf.append(alloc, outer_p0);
            // If left is outer (turning right, cross_z < 0), arc sweeps CW (ccw = false).
            // If right is outer (turning left, cross_z > 0), arc sweeps CCW (ccw = true).
            try geom.appendArcInterior(
                alloc,
                outer_buf,
                vertex,
                half_w,
                outer_n0,
                outer_n1,
                !left_is_outer,
                cfg.arc_tolerance,
            );
            try outer_buf.append(alloc, outer_p1);
            res.round_join_count += 1;
        },
    }

    // Inner side: use bevel-to-center-to-bevel or exact inner intersection when well-conditioned
    const inner_buf = if (left_is_outer) &res.right else &res.left;
    const inner_p0 = if (left_is_outer) r0 else l0;
    const inner_p1 = if (left_is_outer) r1 else l1;

    if (one_plus_dot > 0.02) {
        if (geom.intersectLines(inner_p0, s0.dir, inner_p1, s1.dir)) |inner_pt| {
            try inner_buf.append(alloc, inner_pt);
            return;
        }
    }
    try inner_buf.append(alloc, inner_p0);
    try inner_buf.append(alloc, vertex);
    try inner_buf.append(alloc, inner_p1);
}

fn appendCap(
    alloc: std.mem.Allocator,
    out: *std.ArrayListUnmanaged(Vec2),
    center: Vec2,
    out_dir: Vec2,
    from_n: Vec2,
    to_n: Vec2,
    half_w: f64,
    cap: CapStyle,
    tol: f64,
) !void {
    const p_from = center.add(from_n.scale(half_w));
    const p_to = center.add(to_n.scale(half_w));

    switch (cap) {
        .butt => {
            // Direct connection between p_from and p_to
        },
        .square => {
            const ext = out_dir.scale(half_w);
            try out.append(alloc, p_from.add(ext));
            try out.append(alloc, p_to.add(ext));
        },
        .round => {
            // Sweeping from `from_n` across `out_dir` to `to_n`.
            // Check orientation via cross(from_n, out_dir).
            const ccw = from_n.cross(out_dir) > 0.0;
            try geom.appendArcInterior(alloc, out, center, half_w, from_n, to_n, ccw, tol);
        },
    }
}

pub fn expandStroke(
    alloc: std.mem.Allocator,
    input: []const Vec2,
    cfg: StrokeConfig,
) !StrokeResult {
    var res = StrokeResult{};
    const half_w = cfg.width * 0.5;
    if (half_w <= 1e-9 or input.len < 2) return res;

    const segs = try buildSegments(alloc, input, cfg.closed);
    if (segs.items.len == 0) return res;

    const n = segs.items.len;

    if (cfg.closed) {
        // Joins at every vertex 0..n-1 (between seg[i] and seg[(i+1)%n])
        for (0..n) |i| {
            const next_i = (i + 1) % n;
            try emitJoin(alloc, &res, segs.items[i], segs.items[next_i], half_w, cfg);
        }

        // Assemble outline: left contour forward, then right contour backward
        for (res.left.items) |p| {
            try res.outline.append(alloc, p);
        }
        var ri = res.right.items.len;
        while (ri > 0) {
            ri -= 1;
            try res.outline.append(alloc, res.right.items[ri]);
        }
        return res;
    }

    // Open polyline:
    // Start endpoints
    const s_first = segs.items[0];
    try res.left.append(alloc, s_first.p0.add(s_first.normal_l.scale(half_w)));
    try res.right.append(alloc, s_first.p0.add(s_first.normal_r.scale(half_w)));

    // Interior joins
    for (0..n - 1) |i| {
        try emitJoin(alloc, &res, segs.items[i], segs.items[i + 1], half_w, cfg);
    }

    // End endpoints
    const s_last = segs.items[n - 1];
    try res.left.append(alloc, s_last.p1.add(s_last.normal_l.scale(half_w)));
    try res.right.append(alloc, s_last.p1.add(s_last.normal_r.scale(half_w)));

    // Assemble single closed CCW/CW outline:
    // Left forward -> end cap -> right backward -> start cap
    for (res.left.items) |p| {
        try res.outline.append(alloc, p);
    }
    try appendCap(
        alloc,
        &res.outline,
        s_last.p1,
        s_last.dir,
        s_last.normal_l,
        s_last.normal_r,
        half_w,
        cfg.cap,
        cfg.arc_tolerance,
    );
    var ri = res.right.items.len;
    while (ri > 0) {
        ri -= 1;
        try res.outline.append(alloc, res.right.items[ri]);
    }
    try appendCap(
        alloc,
        &res.outline,
        s_first.p0,
        s_first.dir.scale(-1.0),
        s_first.normal_r,
        s_first.normal_l,
        half_w,
        cfg.cap,
        cfg.arc_tolerance,
    );

    return res;
}
