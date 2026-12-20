pub const Aabb3 = struct {
    xmin: f64,
    ymin: f64,
    zmin: f64,
    xmax: f64,
    ymax: f64,
    zmax: f64,
};

pub const Seg3 = struct {
    x0: f64,
    y0: f64,
    z0: f64,
    x1: f64,
    y1: f64,
    z1: f64,
};

pub const Clipped3 = struct {
    accepted: bool,
    t0: f64,
    t1: f64,
    x0: f64,
    y0: f64,
    z0: f64,
    x1: f64,
    y1: f64,
    z1: f64,
};

inline fn clipTest3(p: f64, q: f64, t0: *f64, t1: *f64) bool {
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

pub fn clipSegment3D(box: Aabb3, seg: Seg3) Clipped3 {
    const dx = seg.x1 - seg.x0;
    const dy = seg.y1 - seg.y0;
    const dz = seg.z1 - seg.z0;
    var t0: f64 = 0.0;
    var t1: f64 = 1.0;

    if (clipTest3(-dx, seg.x0 - box.xmin, &t0, &t1) and
        clipTest3(dx, box.xmax - seg.x0, &t0, &t1) and
        clipTest3(-dy, seg.y0 - box.ymin, &t0, &t1) and
        clipTest3(dy, box.ymax - seg.y0, &t0, &t1) and
        clipTest3(-dz, seg.z0 - box.zmin, &t0, &t1) and
        clipTest3(dz, box.zmax - seg.z0, &t0, &t1))
    {
        return .{
            .accepted = true,
            .t0 = t0,
            .t1 = t1,
            .x0 = seg.x0 + t0 * dx,
            .y0 = seg.y0 + t0 * dy,
            .z0 = seg.z0 + t0 * dz,
            .x1 = seg.x0 + t1 * dx,
            .y1 = seg.y0 + t1 * dy,
            .z1 = seg.z0 + t1 * dz,
        };
    }
    return .{
        .accepted = false,
        .t0 = 0.0,
        .t1 = 0.0,
        .x0 = 0.0,
        .y0 = 0.0,
        .z0 = 0.0,
        .x1 = 0.0,
        .y1 = 0.0,
        .z1 = 0.0,
    };
}

pub fn verifyClipped3D(box: Aabb3, c: Clipped3) bool {
    if (!c.accepted) return true;
    const eps = 1e-9;
    if (c.t0 < -eps or c.t1 > 1.0 + eps or c.t0 > c.t1 + eps) return false;
    if (c.x0 < box.xmin - eps or c.x0 > box.xmax + eps) return false;
    if (c.x1 < box.xmin - eps or c.x1 > box.xmax + eps) return false;
    if (c.y0 < box.ymin - eps or c.y0 > box.ymax + eps) return false;
    if (c.y1 < box.ymin - eps or c.y1 > box.ymax + eps) return false;
    if (c.z0 < box.zmin - eps or c.z0 > box.zmax + eps) return false;
    if (c.z1 < box.zmin - eps or c.z1 > box.zmax + eps) return false;
    return true;
}
