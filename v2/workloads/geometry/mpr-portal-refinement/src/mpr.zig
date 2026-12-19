const v = @import("vec.zig");
const shapes = @import("shapes.zig");
const Vec4 = v.Vec4;
const ConvexShape = shapes.ConvexShape;

pub const SupportPt = struct {
    v: Vec4,
    v1: Vec4,
    v2: Vec4,
};

pub const MprResult = struct {
    hit: bool,
    depth: f32,
    normal: Vec4,
    point_a: Vec4,
    point_b: Vec4,
    iterations: u32,
};

inline fn supportDiff(a: *const ConvexShape, b: *const ConvexShape, dir: Vec4) SupportPt {
    const p1 = a.support(dir);
    const p2 = b.support(-dir);
    return .{
        .v = p1 - p2,
        .v1 = p1,
        .v2 = p2,
    };
}

// Checks whether origin is on the same side of plane (v0, a, b) as c (or outside toward dir).
// Standard portal expand check: returns true if origin is outside face (v0, a, b) relative to normal (b - v0) x (a - v0)?
// Using explicit tetrahedron determinant: origin is inside (v0, v1, v2, v3) ray cone iff
// dot(v0 x v1, v3) >= 0, etc. Here we test each side wall directly against origin!
fn portalReachOrigin(v0: SupportPt, v1_in: *SupportPt, v2_in: *SupportPt, v3_in: *SupportPt, a: *const ConvexShape, b: *const ConvexShape, iters: *u32) bool {
    var iter: u32 = 0;
    while (iter < 32) : (iter += 1) {
        iters.* += 1;
        const v1 = v1_in.*;
        const v2 = v2_in.*;
        const v3 = v3_in.*;

        // Ensure portal normal points away from v0 toward origin (origin side is -v0)
        // Side wall 1: plane through (v0, v1, v3). Outward normal from tetrahedron toward v2's opposite side:
        // n_13 = (v1 - v0) x (v3 - v0) oriented away from v2:
        var n = v.cross3(v1.v - v0.v, v3.v - v0.v);
        if (v.dot3(n, v2.v - v0.v) > 0.0) {
            n = -n;
        }
        // Is origin strictly on the outside of wall (v0, v1, v3)?
        // Since 0 is at `-v0` relative to `v0`, test dot(n, 0 - v0) = -dot(n, v0) > 0  <=> dot(n, v0) < 0
        if (v.dot3(n, v0.v) < -1e-6) {
            // Replace v2 with support in direction n
            const dir = v.norm3(n);
            v2_in.* = supportDiff(a, b, dir);
            if (v.dot3(v2_in.v, dir) < 0.0) return false;
            continue;
        }

        // Side wall 2: plane through (v0, v3, v2)
        n = v.cross3(v3.v - v0.v, v2.v - v0.v);
        if (v.dot3(n, v1.v - v0.v) > 0.0) {
            n = -n;
        }
        if (v.dot3(n, v0.v) < -1e-6) {
            const dir = v.norm3(n);
            v1_in.* = supportDiff(a, b, dir);
            if (v.dot3(v1_in.v, dir) < 0.0) return false;
            continue;
        }

        // Side wall 3: plane through (v0, v2, v1)
        n = v.cross3(v2.v - v0.v, v1.v - v0.v);
        if (v.dot3(n, v3.v - v0.v) > 0.0) {
            n = -n;
        }
        if (v.dot3(n, v0.v) < -1e-6) {
            const dir = v.norm3(n);
            v3_in.* = supportDiff(a, b, dir);
            if (v.dot3(v3_in.v, dir) < 0.0) return false;
            continue;
        }

        // Origin ray (0 - v0) lies inside the cone of portal (v1, v2, v3)!
        return true;
    }
    return true;
}

fn portalNormal(v0: Vec4, v1: Vec4, v2: Vec4, v3: Vec4) Vec4 {
    var n = v.cross3(v2 - v1, v3 - v1);
    if (v.dot3(n, v1 - v0) < 0.0) {
        n = -n;
    }
    return v.norm3(n);
}

fn computeWitnessPoints(v1: SupportPt, v2: SupportPt, v3: SupportPt, normal: Vec4) struct { pa: Vec4, pb: Vec4, depth: f32 } {
    // Project origin onto portal plane (v1, v2, v3) along normal: p = normal * dot(v1, normal)
    const d = v.dot3(v1.v, normal);
    const p = normal * v.splat3(d);
    const n_raw = v.cross3(v2.v - v1.v, v3.v - v1.v);
    const area2 = v.lenSq3(n_raw);
    if (area2 < 1e-12) {
        const pa = (v1.v1 + v2.v1 + v3.v1) * v.splat3(1.0 / 3.0);
        const pb = (v1.v2 + v2.v2 + v3.v2) * v.splat3(1.0 / 3.0);
        return .{ .pa = pa, .pb = pb, .depth = @max(0.0, d) };
    }
    const inv_area2 = 1.0 / area2;
    const b1 = v.dot3(v.cross3(v2.v - p, v3.v - p), n_raw) * inv_area2;
    const b2 = v.dot3(v.cross3(v3.v - p, v1.v - p), n_raw) * inv_area2;
    const b3 = 1.0 - b1 - b2;

    const pa = v1.v1 * v.splat3(b1) + v2.v1 * v.splat3(b2) + v3.v1 * v.splat3(b3);
    const pb = v1.v2 * v.splat3(b1) + v2.v2 * v.splat3(b2) + v3.v2 * v.splat3(b3);
    return .{ .pa = pa, .pb = pb, .depth = @max(0.0, d) };
}

/// Full 3D Minkowski Portal Refinement (Gary Snethen's XenoCollide MPR)
pub fn mprIntersect(a: *const ConvexShape, b: *const ConvexShape) MprResult {
    var iters: u32 = 0;

    // Step 1: Interior origin point v0 = center(A) - center(B)
    var v0 = SupportPt{
        .v = a.center - b.center,
        .v1 = a.center,
        .v2 = b.center,
    };

    // Handle coincident centers cleanly by nudging v0 slightly
    if (v.lenSq3(v0.v) < 1e-10) {
        v0.v = v.vec3(1e-4, 0.0, 0.0);
    }

    // Step 2: Find initial portal points v1, v2, v3
    const d1 = v.norm3(-v0.v);
    var v1 = supportDiff(a, b, d1);
    if (v.dot3(v1.v, d1) < 0.0) {
        return .{ .hit = false, .depth = 0.0, .normal = d1, .point_a = a.center, .point_b = b.center, .iterations = 1 };
    }

    var d2 = v.cross3(v1.v, v0.v);
    if (v.lenSq3(d2) < 1e-12) {
        d2 = v.anyPerp(v1.v - v0.v);
    } else {
        d2 = v.norm3(d2);
    }
    var v2 = supportDiff(a, b, d2);
    if (v.dot3(v2.v, d2) < 0.0) {
        return .{ .hit = false, .depth = 0.0, .normal = d2, .point_a = a.center, .point_b = b.center, .iterations = 2 };
    }

    var d3 = v.cross3(v1.v - v0.v, v2.v - v0.v);
    if (v.lenSq3(d3) < 1e-12) {
        d3 = v.anyPerp(v2.v - v1.v);
    } else {
        d3 = v.norm3(d3);
    }
    // Orient d3 away from v0 toward origin
    if (v.dot3(d3, v0.v) > 0.0) {
        d3 = -d3;
        const tmp = v1;
        v1 = v2;
        v2 = tmp;
    }
    var v3 = supportDiff(a, b, d3);
    if (v.dot3(v3.v, d3) < 0.0) {
        return .{ .hit = false, .depth = 0.0, .normal = d3, .point_a = a.center, .point_b = b.center, .iterations = 3 };
    }

    // Phase 1: Discover a candidate portal containing the origin ray
    if (!portalReachOrigin(v0, &v1, &v2, &v3, a, b, &iters)) {
        return .{ .hit = false, .depth = 0.0, .normal = d1, .point_a = a.center, .point_b = b.center, .iterations = iters };
    }

    // Phase 2: Refine the portal around the origin ray until convergence
    var refine_iter: u32 = 0;
    while (refine_iter < 64) : (refine_iter += 1) {
        iters += 1;
        const n = portalNormal(v0.v, v1.v, v2.v, v3.v);
        const v4 = supportDiff(a, b, n);

        // If origin is outside the supporting plane along n, shapes are separated!
        if (v.dot3(v4.v, n) < -1e-6) {
            return .{ .hit = false, .depth = 0.0, .normal = n, .point_a = v4.v1, .point_b = v4.v2, .iterations = iters };
        }

        // Check if portal is on the boundary of the Minkowski difference
        const delta = v.dot3(v4.v - v1.v, n);
        if (delta < 1e-4) {
            if (v.dot3(v1.v, n) >= -1e-5) {
                const w = computeWitnessPoints(v1, v2, v3, n);
                return .{
                    .hit = true,
                    .depth = w.depth,
                    .normal = n,
                    .point_a = w.pa,
                    .point_b = w.pb,
                    .iterations = iters,
                };
            }
            return .{ .hit = false, .depth = 0.0, .normal = n, .point_a = v4.v1, .point_b = v4.v2, .iterations = iters };
        }

        // Choose which of the 3 sub-tetrahedra (v0, v4, v_i, v_j) contains the origin ray.
        // Test ray-cone split planes (v0, v4, v1), (v0, v4, v2), (v0, v4, v3) via signed triple products:
        // s1 = det(v0, v4, v1) = dot(v4 x v1, v0), wait: origin ray is from v0 through 0,
        // so use vectors relative to v0: a' = v4 - v0, ray = -v0:
        // det(v4 - v0, v_i - v0, -v0) = dot((v4 - v0) x (v_i - v0), -v0) = dot(v0 x v4, v_i)? Wait:
        // Let's use exact triple product relative to v0:
        // Plane (v0, v4, v1): normal n1 = (v4 - v0) x (v1 - v0); origin side is dot(n1, -v0).
        // Let's pick the unique sub-triangle that keeps origin inside all 3 planes!
        const r = -v0.v;
        const a4 = v4.v - v0.v;
        const c1 = v.dot3(v.cross3(a4, v1.v - v0.v), r);
        const c2 = v.dot3(v.cross3(a4, v2.v - v0.v), r);
        const c3 = v.dot3(v.cross3(a4, v3.v - v0.v), r);

        // Determine consistent winding of (v1, v2, v3) around (0 - v0)
        // Origin is in sector (v1, v2) iff c1 and c2 have opposite signs matching (v1, v2, v3) orientation:
        // Wait: simply test which vertex to replace by checking whether origin is on the same side of
        // (v0, v4, v1) as v2 vs v3!
        const d_41_2 = v.dot3(v.cross3(a4, v1.v - v0.v), v2.v - v0.v);
        // Orient (v1, v2, v3) so d_41_2 > 0 means v2 is on + side of (v0, v4, v1).
        // Specifically, origin lies in (v4, v1, v2) if (c1 * d_41_2 >= 0) AND (c2 * d_42_3 >= 0)!
        const d_42_3 = v.dot3(v.cross3(a4, v2.v - v0.v), v3.v - v0.v);
        const d_43_1 = v.dot3(v.cross3(a4, v3.v - v0.v), v1.v - v0.v);

        if (c1 * d_41_2 >= 0.0 and c2 * d_42_3 <= 0.0) {
            // Origin in (v4, v1, v2) -> replace v3
            v3 = v4;
        } else if (c2 * d_42_3 >= 0.0 and c3 * d_43_1 <= 0.0) {
            // Origin in (v4, v2, v3) -> replace v1
            v1 = v4;
        } else {
            // Origin in (v4, v3, v1) -> replace v2
            v2 = v4;
        }
    }

    const n_final = portalNormal(v0.v, v1.v, v2.v, v3.v);
    const w = computeWitnessPoints(v1, v2, v3, n_final);
    return .{
        .hit = v.dot3(v1.v, n_final) >= -1e-5,
        .depth = w.depth,
        .normal = n_final,
        .point_a = w.pa,
        .point_b = w.pb,
        .iterations = iters,
    };
}
