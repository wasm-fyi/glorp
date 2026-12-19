const m = @import("math3d.zig");
const poly = @import("polyhedron.zig");
const Vec4 = m.Vec4;
const ConvexPolyhedron = poly.ConvexPolyhedron;

pub const MAX_CLIP_VERTS = 16;

pub const RawContact = struct {
    point: Vec4 = m.vec3(0, 0, 0),
    depth: f32 = 0.0,
};

pub const ClipResult = struct {
    hit: bool = false,
    normal: Vec4 = m.vec3(0, 1, 0),
    point_count: usize = 0,
    points: [MAX_CLIP_VERTS]RawContact = @splat(.{}),
};

fn clipAgainstPlane(
    in_pts: []const Vec4,
    out_pts: []Vec4,
    plane_normal: Vec4,
    plane_d: f32,
) usize {
    if (in_pts.len == 0) return 0;
    var out_count: usize = 0;

    var prev = in_pts[in_pts.len - 1];
    var prev_dist = m.dot3(plane_normal, prev) - plane_d;

    for (in_pts) |cur| {
        const cur_dist = m.dot3(plane_normal, cur) - plane_d;
        const prev_in = prev_dist >= -1e-5;
        const cur_in = cur_dist >= -1e-5;

        if (cur_in) {
            if (!prev_in) {
                const denom = prev_dist - cur_dist;
                const t = if (@abs(denom) > 1e-7) prev_dist / denom else 0.5;
                if (out_count < out_pts.len) {
                    out_pts[out_count] = prev + (cur - prev) * m.splat3(t);
                    out_count += 1;
                }
            }
            if (out_count < out_pts.len) {
                out_pts[out_count] = cur;
                out_count += 1;
            }
        } else if (prev_in) {
            const denom = prev_dist - cur_dist;
            const t = if (@abs(denom) > 1e-7) prev_dist / denom else 0.5;
            if (out_count < out_pts.len) {
                out_pts[out_count] = prev + (cur - prev) * m.splat3(t);
                out_count += 1;
            }
        }

        prev = cur;
        prev_dist = cur_dist;
    }
    return out_count;
}

/// Runs SAT face-axis separation, picks reference & incident faces,
/// and performs Sutherland-Hodgman polygon clipping against all side planes.
pub fn computeClippedContacts(a: *const ConvexPolyhedron, b: *const ConvexPolyhedron) ClipResult {
    var best_pen: f32 = 1e30;
    var ref_is_a = true;
    var ref_face_idx: usize = 0;

    // 1. Test A's face normals
    for (0..a.face_count) |fi| {
        const n = a.faces[fi].normal;
        const ia = a.supportInterval(n);
        const ib = b.supportInterval(n);
        // Signed penetration depth along outward normal of A
        const pen = ia.max - ib.min;
        if (pen < -0.02) return .{}; // Separated
        if (pen < best_pen) {
            best_pen = pen;
            ref_is_a = true;
            ref_face_idx = fi;
        }
    }

    // 2. Test B's face normals
    for (0..b.face_count) |fi| {
        const n = b.faces[fi].normal;
        const ia = a.supportInterval(n);
        const ib = b.supportInterval(n);
        const pen = ib.max - ia.min;
        if (pen < -0.02) return .{}; // Separated
        if (pen < best_pen) {
            best_pen = pen;
            ref_is_a = false;
            ref_face_idx = fi;
        }
    }

    const ref_poly = if (ref_is_a) a else b;
    const inc_poly = if (ref_is_a) b else a;
    const ref_face = &ref_poly.faces[ref_face_idx];
    const ref_normal = ref_face.normal;

    // 3. Pick incident face most anti-parallel to ref_normal
    var inc_face_idx: usize = 0;
    var min_dot: f32 = 1e30;
    for (0..inc_poly.face_count) |fi| {
        const d = m.dot3(ref_normal, inc_poly.faces[fi].normal);
        if (d < min_dot) {
            min_dot = d;
            inc_face_idx = fi;
        }
    }
    const inc_face = &inc_poly.faces[inc_face_idx];

    // 4. Copy incident face polygon into ping-pong clipping buffers
    var buf0: [MAX_CLIP_VERTS]Vec4 = @splat(m.vec3(0, 0, 0));
    var buf1: [MAX_CLIP_VERTS]Vec4 = @splat(m.vec3(0, 0, 0));
    var count: usize = inc_face.vert_count;
    for (0..count) |k| {
        buf0[k] = inc_poly.verts[inc_face.verts[k]];
    }

    var use_buf0 = true;
    const rv_count = ref_face.vert_count;

    // 5. Sutherland-Hodgman clip against every side plane of ref_face
    for (0..rv_count) |ei| {
        const v0 = ref_poly.verts[ref_face.verts[ei]];
        const v1 = ref_poly.verts[ref_face.verts[(ei + 1) % rv_count]];
        const edge = v1 - v0;
        // Inward side normal: cross(ref_normal, edge) for CCW outward face
        var side_n = m.norm3(m.cross3(ref_normal, edge));
        if (m.dot3(side_n, ref_face.center - v0) < 0.0) {
            side_n = -side_n;
        }
        const side_d = m.dot3(side_n, v0);

        if (use_buf0) {
            count = clipAgainstPlane(buf0[0..count], &buf1, side_n, side_d);
            use_buf0 = false;
        } else {
            count = clipAgainstPlane(buf1[0..count], &buf0, side_n, side_d);
            use_buf0 = true;
        }
        if (count == 0) return .{};
    }

    const clipped = if (use_buf0) buf0[0..count] else buf1[0..count];
    const ref_plane_d = m.dot3(ref_normal, ref_poly.verts[ref_face.verts[0]]);

    var res: ClipResult = .{
        .hit = false,
        .normal = if (ref_is_a) ref_normal else -ref_normal,
    };

    for (clipped) |pt| {
        const signed_dist = m.dot3(ref_normal, pt) - ref_plane_d;
        const pen_depth = -signed_dist;
        if (pen_depth >= -0.02 and res.point_count < MAX_CLIP_VERTS) {
            res.points[res.point_count] = .{
                .point = pt,
                .depth = if (pen_depth > 0.0) pen_depth else 0.0,
            };
            res.point_count += 1;
        }
    }

    res.hit = res.point_count > 0;
    return res;
}
