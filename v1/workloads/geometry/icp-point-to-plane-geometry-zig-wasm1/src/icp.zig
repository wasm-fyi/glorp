const std = @import("std");
const linalg = @import("linalg.zig");
const kd = @import("kdtree.zig");

const Vec4 = linalg.Vec4;
const Transform = linalg.Transform;
const PointNormal = kd.PointNormal;
const KdTree = kd.KdTree;

pub const IcpSummary = struct {
    transform: Transform,
    initial_rms: f64,
    final_rms: f64,
    inliers: u32,
    iterations: u32,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn evalSurface(surface_kind: u32, u: f64, v: f64) PointNormal {
    var z: f64 = 0.0;
    var dz_du: f64 = 0.0;
    var dz_dv: f64 = 0.0;
    switch (surface_kind) {
        0 => {
            // Multi-harmonic wavy surface
            z = 0.35 * @sin(1.8 * u) * @cos(1.6 * v) + 0.14 * @cos(3.1 * u + 0.7 * v);
            dz_du = 0.35 * 1.8 * @cos(1.8 * u) * @cos(1.6 * v) - 0.14 * 3.1 * @sin(3.1 * u + 0.7 * v);
            dz_dv = -0.35 * 1.6 * @sin(1.8 * u) * @sin(1.6 * v) - 0.14 * 0.7 * @sin(3.1 * u + 0.7 * v);
        },
        1 => {
            // Hyperbolic paraboloid + Gaussian bump
            const r2 = u * u + v * v;
            const bump = @exp(-1.5 * r2);
            z = 0.28 * (u * u - v * v) + 0.45 * bump;
            dz_du = 0.56 * u - 1.35 * u * bump;
            dz_dv = -0.56 * v - 1.35 * v * bump;
        },
        else => {
            // Egg-carton dome surface
            z = 0.4 * @cos(1.2 * u) + 0.35 * @sin(1.4 * v) + 0.08 * (u * u + v * v);
            dz_du = -0.48 * @sin(1.2 * u) + 0.16 * u;
            dz_dv = 0.49 * @cos(1.4 * v) + 0.16 * v;
        },
    }
    const nx = -dz_du;
    const ny = -dz_dv;
    const nz: f64 = 1.0;
    const inv_len = 1.0 / @sqrt(nx * nx + ny * ny + nz * nz);
    return .{
        .pos = .{ u, v, z },
        .normal = .{ nx * inv_len, ny * inv_len, nz * inv_len },
    };
}

pub fn generateRefCloud(
    allocator: std.mem.Allocator,
    surface_kind: u32,
    nu: usize,
    nv: usize,
) ![]PointNormal {
    const pts = try allocator.alloc(PointNormal, nu * nv);
    var idx: usize = 0;
    for (0..nu) |iu| {
        const u = -1.6 + 3.2 * (@as(f64, @floatFromInt(iu)) / @as(f64, @floatFromInt(nu - 1)));
        for (0..nv) |iv| {
            const v = -1.6 + 3.2 * (@as(f64, @floatFromInt(iv)) / @as(f64, @floatFromInt(nv - 1)));
            pts[idx] = evalSurface(surface_kind, u, v);
            idx += 1;
        }
    }
    return pts;
}

pub fn generateScanCloud(
    allocator: std.mem.Allocator,
    surface_kind: u32,
    count: usize,
    misalign_inv: Transform,
    seed: u64,
) ![]Vec4 {
    const scan = try allocator.alloc(Vec4, count);
    var st = seed;
    for (0..count) |i| {
        const r1 = splitmix64(&st);
        const r2 = splitmix64(&st);
        const r3 = splitmix64(&st);
        const u = -1.35 + 2.70 * (@as(f64, @floatFromInt(r1 & 0xFFFF)) / 65535.0);
        const v = -1.35 + 2.70 * (@as(f64, @floatFromInt(r2 & 0xFFFF)) / 65535.0);
        const pn = evalSurface(surface_kind, u, v);
        // Small deterministic sensor noise along normal
        const noise = ((@as(f64, @floatFromInt(r3 & 0xFFF)) / 4095.0) - 0.5) * 0.004;
        const p_world = linalg.vec3(
            pn.pos[0] + noise * pn.normal[0],
            pn.pos[1] + noise * pn.normal[1],
            pn.pos[2] + noise * pn.normal[2],
        );
        scan[i] = misalign_inv.apply(p_world);
    }
    return scan;
}

fn evalPointToPlaneRms(
    tree: *const KdTree,
    ref: []const PointNormal,
    scan: []const Vec4,
    t: Transform,
    max_dist2: f64,
) struct { rms: f64, inliers: u32 } {
    var sum_r2: f64 = 0.0;
    var inliers: u32 = 0;
    for (scan) |p_src| {
        const p = t.apply(p_src);
        const nn = tree.nearest(.{ p[0], p[1], p[2] });
        if (nn.dist2 <= max_dist2) {
            const q = ref[nn.pt_idx];
            const q_pos = linalg.vec3(q.pos[0], q.pos[1], q.pos[2]);
            const q_norm = linalg.vec3(q.normal[0], q.normal[1], q.normal[2]);
            const r = linalg.dot3(p - q_pos, q_norm);
            sum_r2 += r * r;
            inliers += 1;
        }
    }
    const rms = if (inliers > 0) @sqrt(sum_r2 / @as(f64, @floatFromInt(inliers))) else 1.0e9;
    return .{ .rms = rms, .inliers = inliers };
}

pub fn runPointToPlaneIcp(
    tree: *const KdTree,
    ref: []const PointNormal,
    scan: []const Vec4,
    max_iters: u32,
) IcpSummary {
    var t = Transform.identity();
    const max_dist2: f64 = 0.85 * 0.85;
    const huber_k: f64 = 0.08;

    const init_eval = evalPointToPlaneRms(tree, ref, scan, t, max_dist2);
    var last_inliers: u32 = init_eval.inliers;
    var iters_done: u32 = 0;

    for (0..max_iters) |iter| {
        iters_done = @intCast(iter + 1);
        var A = std.mem.zeroes([6][6]f64);
        var b = std.mem.zeroes([6]f64);
        var inliers: u32 = 0;

        for (scan) |p_src| {
            const p = t.apply(p_src);
            const nn = tree.nearest(.{ p[0], p[1], p[2] });
            if (nn.dist2 > max_dist2) continue;

            const q = ref[nn.pt_idx];
            const q_pos = linalg.vec3(q.pos[0], q.pos[1], q.pos[2]);
            const q_norm = linalg.vec3(q.normal[0], q.normal[1], q.normal[2]);
            const r = linalg.dot3(p - q_pos, q_norm);
            const abs_r = @abs(r);
            const w: f64 = if (abs_r <= huber_k) 1.0 else huber_k / abs_r;

            // Cross product c = p x n for linearized rotation Jacobian
            const c = linalg.cross3(p, q_norm);
            const j_lo: Vec4 = .{ c[0], c[1], c[2], q_norm[0] };
            const j_hi: Vec4 = .{ q_norm[1], q_norm[2], 0.0, 0.0 };
            const j_arr = [6]f64{ j_lo[0], j_lo[1], j_lo[2], j_lo[3], j_hi[0], j_hi[1] };

            const wj_lo = j_lo * @as(Vec4, @splat(w));
            const wj_hi = j_hi * @as(Vec4, @splat(w));
            const wr = -w * r;

            for (0..6) |row| {
                const jr = @as(Vec4, @splat(j_arr[row]));
                const prod_lo = jr * wj_lo;
                const prod_hi = jr * wj_hi;
                A[row][0] += prod_lo[0];
                A[row][1] += prod_lo[1];
                A[row][2] += prod_lo[2];
                A[row][3] += prod_lo[3];
                A[row][4] += prod_hi[0];
                A[row][5] += prod_hi[1];
                b[row] += wr * j_arr[row];
            }
            inliers += 1;
        }
        last_inliers = inliers;
        if (inliers < 12) break;

        var dx: [6]f64 = undefined;
        if (!linalg.solveCholesky6x6(&A, &b, &dx)) break;

        const delta = linalg.se3Exp(dx);
        t = Transform.mul(delta, t);

        var step_norm2: f64 = 0.0;
        for (dx) |v| step_norm2 += v * v;
        if (step_norm2 < 1.0e-12) break;
    }

    const fin_eval = evalPointToPlaneRms(tree, ref, scan, t, max_dist2);
    return .{
        .transform = t,
        .initial_rms = init_eval.rms,
        .final_rms = fin_eval.rms,
        .inliers = if (fin_eval.inliers > 0) fin_eval.inliers else last_inliers,
        .iterations = iters_done,
    };
}
