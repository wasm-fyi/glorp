pub const Aabb2 = struct {
    xmin: f64,
    ymin: f64,
    xmax: f64,
    ymax: f64,
};

pub const Seg2 = struct {
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
};

pub const Clipped2 = struct {
    accepted: bool,
    t0: f64,
    t1: f64,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
};

inline fn clipTest(p: f64, q: f64, t0: *f64, t1: *f64) bool {
    if (p == 0.0) {
        return q >= 0.0;
    }
    const r = q / p;
    if (p < 0.0) {
        if (r > t1.*) return false;
        if (r > t0.*) t0.* = r;
    } else {
        if (r < t0.*) return false;
        if (r < t1.*) t1.* = r;
    }
    return true;
}

pub fn clipSegment2D(box: Aabb2, seg: Seg2) Clipped2 {
    const dx = seg.x1 - seg.x0;
    const dy = seg.y1 - seg.y0;
    var t0: f64 = 0.0;
    var t1: f64 = 1.0;

    if (clipTest(-dx, seg.x0 - box.xmin, &t0, &t1) and
        clipTest(dx, box.xmax - seg.x0, &t0, &t1) and
        clipTest(-dy, seg.y0 - box.ymin, &t0, &t1) and
        clipTest(dy, box.ymax - seg.y0, &t0, &t1))
    {
        return .{
            .accepted = true,
            .t0 = t0,
            .t1 = t1,
            .x0 = seg.x0 + t0 * dx,
            .y0 = seg.y0 + t0 * dy,
            .x1 = seg.x0 + t1 * dx,
            .y1 = seg.y0 + t1 * dy,
        };
    }
    return .{
        .accepted = false,
        .t0 = 0.0,
        .t1 = 0.0,
        .x0 = 0.0,
        .y0 = 0.0,
        .x1 = 0.0,
        .y1 = 0.0,
    };
}

pub fn verifyClipped2D(box: Aabb2, c: Clipped2) bool {
    if (!c.accepted) return true;
    const eps = 1e-9;
    if (c.t0 < -eps or c.t1 > 1.0 + eps or c.t0 > c.t1 + eps) return false;
    if (c.x0 < box.xmin - eps or c.x0 > box.xmax + eps) return false;
    if (c.x1 < box.xmin - eps or c.x1 > box.xmax + eps) return false;
    if (c.y0 < box.ymin - eps or c.y0 > box.ymax + eps) return false;
    if (c.y1 < box.ymin - eps or c.y1 > box.ymax + eps) return false;
    return true;
}
