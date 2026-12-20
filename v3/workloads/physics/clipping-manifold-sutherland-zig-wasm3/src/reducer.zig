const m = @import("math3d.zig");
const suth = @import("sutherland.zig");
const Vec4 = m.Vec4;
const RawContact = suth.RawContact;

pub const ReducedManifold = struct {
    count: usize = 0,
    pts: [4]RawContact = @splat(.{}),
    normal: Vec4 = m.vec3(0, 1, 0),
    area: f32 = 0.0,
};

fn orderPointsCCW(pts: []RawContact, count: usize, normal: Vec4) void {
    if (count < 3) return;
    var centroid = m.vec3(0, 0, 0);
    for (0..count) |i| centroid += pts[i].point;
    centroid = centroid * m.splat3(1.0 / @as(f32, @floatFromInt(count)));

    const ref_dir = m.norm3(pts[0].point - centroid);
    const ortho_dir = m.cross3(normal, ref_dir);

    var angles: [4]f32 = .{ 0, 0, 0, 0 };
    for (0..count) |i| {
        const d = pts[i].point - centroid;
        const x = m.dot3(d, ref_dir);
        const y = m.dot3(d, ortho_dir);
        angles[i] = @import("std").math.atan2(y, x);
    }

    // Insertion sort by angle
    for (1..count) |i| {
        const key_ang = angles[i];
        const key_pt = pts[i];
        var j: usize = i;
        while (j > 0 and angles[j - 1] > key_ang) {
            angles[j] = angles[j - 1];
            pts[j] = pts[j - 1];
            j -= 1;
        }
        angles[j] = key_ang;
        pts[j] = key_pt;
    }
}

fn computeQuadArea(pts: []const RawContact, count: usize, normal: Vec4) f32 {
    if (count < 3) return 0.0;
    var area_vec = m.vec3(0, 0, 0);
    const p0 = pts[0].point;
    for (1..count - 1) |i| {
        const e1 = pts[i].point - p0;
        const e2 = pts[i + 1].point - p0;
        area_vec += m.cross3(e1, e2);
    }
    return @abs(m.dot3(area_vec, normal)) * 0.5;
}

/// Reduces up to 16 clipped contact points down to <= 4 points maximizing
/// support area and preserving deepest penetration (Bullet/Box2D 4-point reducer).
pub fn reduceManifold4(clip: *const suth.ClipResult) ReducedManifold {
    var out: ReducedManifold = .{ .normal = clip.normal };
    if (!clip.hit or clip.point_count == 0) return out;

    if (clip.point_count <= 4) {
        out.count = clip.point_count;
        for (0..clip.point_count) |i| out.pts[i] = clip.points[i];
        out.area = computeQuadArea(&out.pts, out.count, out.normal);
        return out;
    }

    const n = clip.point_count;
    const pts = clip.points[0..n];

    // 1. Deepest point
    var idx0: usize = 0;
    var max_depth: f32 = -1e30;
    for (0..n) |i| {
        if (pts[i].depth > max_depth) {
            max_depth = pts[i].depth;
            idx0 = i;
        }
    }

    // 2. Furthest point from idx0
    var idx1: usize = idx0;
    var max_d2: f32 = -1.0;
    for (0..n) |i| {
        const d2 = m.lenSq3(pts[i].point - pts[idx0].point);
        if (d2 > max_d2) {
            max_d2 = d2;
            idx1 = i;
        }
    }

    // 3. Point maximizing triangle area (idx0, idx1, idx2) along normal
    var idx2: usize = idx1;
    var best_tri: f32 = 0.0;
    var best_sign: f32 = 1.0;
    const e01 = pts[idx1].point - pts[idx0].point;
    for (0..n) |i| {
        if (i == idx0 or i == idx1) continue;
        const c = m.dot3(m.cross3(e01, pts[i].point - pts[idx0].point), clip.normal);
        if (@abs(c) > best_tri) {
            best_tri = @abs(c);
            best_sign = if (c >= 0.0) 1.0 else -1.0;
            idx2 = i;
        }
    }

    // 4. Point maximizing outward area across the 3 edges of triangle (idx0, idx1, idx2)
    var idx3: usize = idx2;
    var best_quad: f32 = 0.0;
    const tri = [3]Vec4{ pts[idx0].point, pts[idx1].point, pts[idx2].point };
    for (0..n) |i| {
        if (i == idx0 or i == idx1 or i == idx2) continue;
        const q = pts[i].point;
        for (0..3) |e| {
            const a = tri[e];
            const b = tri[(e + 1) % 3];
            // Outward side relative to triangle winding
            const signed_area = -best_sign * m.dot3(m.cross3(b - a, q - a), clip.normal);
            if (signed_area > best_quad) {
                best_quad = signed_area;
                idx3 = i;
            }
        }
    }

    out.pts[0] = pts[idx0];
    out.pts[1] = pts[idx1];
    out.pts[2] = pts[idx2];
    out.pts[3] = pts[idx3];
    out.count = if (idx3 != idx2) 4 else 3;
    orderPointsCCW(out.pts[0..out.count], out.count, out.normal);
    out.area = computeQuadArea(&out.pts, out.count, out.normal);
    return out;
}
