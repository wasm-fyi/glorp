const std = @import("std");
const math3d = @import("math3d.zig");
const baker = @import("mesh_baker.zig");
const Vec3 = math3d.Vec3;
const Quat = math3d.Quat;
const SdfGridDesc = baker.SdfGridDesc;

pub extern "sdf_bank" fn sdf_sample_trilinear(
    slot: u32,
    nx: u32,
    ny: u32,
    nz: u32,
    gx: f32,
    gy: f32,
    gz: f32,
    margin: f32,
    out_ptr: u64,
) i32;

pub extern "sdf_bank" fn sdf_relaxed_filter_pen4(
    dists_ptr: u64,
    margin: f32,
    out_pen_ptr: u64,
) i32;

pub const ContactSample = struct {
    world_pt: Vec3,
    normal: Vec3,
    penetration: f32,
};

pub const DynamicHull = struct {
    pos: Vec3,
    vel: Vec3,
    rot: Quat,
    omega: Vec3,
    mass: f32,
    inv_mass: f32,
    inv_inertia: f32,
    restitution: f32,
    friction: f32,
    sample_pts: []Vec3,
    contacts_generated: u32,
    max_penetration: f32,
    impulse_sum: f32,
};

/// Generates dense hull surface/edge/vertex sample points on a chamfered polyhedral hull.
pub fn buildChamferHullSamples(
    alloc: std.mem.Allocator,
    hx: f32,
    hy: f32,
    hz: f32,
    rings: u32,
) ![]Vec3 {
    var pts: std.ArrayList(Vec3) = .empty;
    // 8 corners + 12 edge midpoints + stratified face & geodesic points
    const sx = [_]f32{ -1.0, 1.0 };
    for (sx) |ix| {
        for (sx) |iy| {
            for (sx) |iz| {
                try pts.append(alloc, Vec3.init(ix * hx, iy * hy, iz * hz));
            }
        }
    }
    const n_r = @as(f32, @floatFromInt(rings));
    for (0..rings) |ri| {
        const phi = std.math.pi * (@as(f32, @floatFromInt(ri)) + 0.5) / n_r;
        const sp = @sin(phi);
        const cp = @cos(phi);
        const n_lon: u32 = 12;
        for (0..n_lon) |li| {
            const theta = (2.0 * std.math.pi) * @as(f32, @floatFromInt(li)) / @as(f32, @floatFromInt(n_lon));
            const dx = sp * @cos(theta);
            const dy = cp;
            const dz = sp * @sin(theta);
            // Project onto rounded superellipsoid hull surface
            try pts.append(alloc, Vec3.init(dx * hx * 1.08, dy * hy * 1.08, dz * hz * 1.08));
        }
    }
    return pts.toOwnedSlice(alloc);
}

/// Samples all hull vertices against the Memory64 SDF grid, filters active contacts via
/// Wasm 3.0 relaxed-SIMD 4-lane batch filtering, sorts deepest contacts via std.sort,
/// and applies Sequential Impulse contact + Coulomb friction forces.
pub fn sampleAndResolveHullContacts(
    hull: *DynamicHull,
    sdf: SdfGridDesc,
    dt: f32,
    margin: f32,
    scratch_contacts: []ContactSample,
) u32 {
    var raw_count: usize = 0;
    var out4: [4]f32 align(16) = .{ 0, 0, 0, 0 };
    var dist_batch: [4]f32 align(16) = .{ 1.0, 1.0, 1.0, 1.0 };
    var pen_batch: [4]f32 align(16) = .{ 0, 0, 0, 0 };
    var cand_pts: [4]Vec3 = undefined;
    var cand_nrms: [4]Vec3 = undefined;
    var batch_len: usize = 0;

    for (hull.sample_pts) |local_p| {
        const wp = hull.pos.add(hull.rot.rotateVec(local_p));
        const gx = (wp.x - sdf.origin.x) * sdf.inv_voxel;
        const gy = (wp.y - sdf.origin.y) * sdf.inv_voxel;
        const gz = (wp.z - sdf.origin.z) * sdf.inv_voxel;

        if (sdf_sample_trilinear(
            sdf.slot,
            sdf.nx,
            sdf.ny,
            sdf.nz,
            gx,
            gy,
            gz,
            margin,
            @intFromPtr(&out4[0]),
        ) != 0) {
            const grad = Vec3.init(out4[1], out4[2], out4[3]).normalized();
            dist_batch[batch_len] = out4[0];
            cand_pts[batch_len] = wp;
            cand_nrms[batch_len] = grad;
            batch_len += 1;

            if (batch_len == 4) {
                const mask = sdf_relaxed_filter_pen4(@intFromPtr(&dist_batch[0]), margin, @intFromPtr(&pen_batch[0]));
                for (0..4) |bi| {
                    if ((mask & (@as(i32, 1) << @intCast(bi))) != 0 and raw_count < scratch_contacts.len) {
                        scratch_contacts[raw_count] = .{
                            .world_pt = cand_pts[bi],
                            .normal = cand_nrms[bi],
                            .penetration = pen_batch[bi],
                        };
                        raw_count += 1;
                    }
                }
                batch_len = 0;
                dist_batch = .{ 1.0, 1.0, 1.0, 1.0 };
            }
        }
    }
    if (batch_len > 0) {
        const mask = sdf_relaxed_filter_pen4(@intFromPtr(&dist_batch[0]), margin, @intFromPtr(&pen_batch[0]));
        for (0..batch_len) |bi| {
            if ((mask & (@as(i32, 1) << @intCast(bi))) != 0 and raw_count < scratch_contacts.len) {
                scratch_contacts[raw_count] = .{
                    .world_pt = cand_pts[bi],
                    .normal = cand_nrms[bi],
                    .penetration = pen_batch[bi],
                };
                raw_count += 1;
            }
        }
    }

    if (raw_count == 0) return 0;

    // Sort contacts deepest-first using std.sort.pdq
    const active = scratch_contacts[0..raw_count];
    std.sort.pdq(ContactSample, active, {}, struct {
        fn lessThan(_: void, a: ContactSample, b: ContactSample) bool {
            return a.penetration > b.penetration;
        }
    }.lessThan);

    // Keep up to top 16 manifold contacts and resolve Sequential Impulse PGS
    const manifold_len = @min(raw_count, 16);
    hull.contacts_generated += @intCast(manifold_len);
    if (active[0].penetration > hull.max_penetration) {
        hull.max_penetration = active[0].penetration;
    }

    const baumgarte: f32 = 0.24;
    const slop: f32 = 0.004;
    for (0..4) |_| {
        for (active[0..manifold_len]) |c| {
            const r = c.world_pt.sub(hull.pos);
            const v_pt = hull.vel.add(hull.omega.cross(r));
            const vn = v_pt.dot(c.normal);
            const bias = -baumgarte / dt * @max(0.0, c.penetration - slop);
            const e: f32 = if (vn < -0.8) hull.restitution else 0.0;

            const r_x_n = r.cross(c.normal);
            const k_n = hull.inv_mass + hull.inv_inertia * r_x_n.normSq();
            if (k_n <= 1.0e-7) continue;

            const j_n = @max(0.0, -(vn * (1.0 + e) + bias) / k_n);
            if (j_n <= 0.0) continue;
            hull.impulse_sum += j_n;

            const imp = c.normal.scale(j_n);
            hull.vel = hull.vel.add(imp.scale(hull.inv_mass));
            hull.omega = hull.omega.add(r.cross(imp).scale(hull.inv_inertia));

            // Coulomb friction
            const v_after = hull.vel.add(hull.omega.cross(r));
            const vt_vec = v_after.sub(c.normal.scale(v_after.dot(c.normal)));
            const vt_len = vt_vec.norm();
            if (vt_len > 1.0e-5) {
                const t_dir = vt_vec.scale(1.0 / vt_len);
                const r_x_t = r.cross(t_dir);
                const kt = hull.inv_mass + hull.inv_inertia * r_x_t.normSq();
                if (kt > 1.0e-7) {
                    const jt = std.math.clamp(-v_after.dot(t_dir) / kt, -hull.friction * j_n, hull.friction * j_n);
                    const imp_t = t_dir.scale(jt);
                    hull.vel = hull.vel.add(imp_t.scale(hull.inv_mass));
                    hull.omega = hull.omega.add(r.cross(imp_t).scale(hull.inv_inertia));
                }
            }
        }
    }
    return @intCast(manifold_len);
}
