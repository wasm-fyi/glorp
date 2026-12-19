const std = @import("std");
const voxelizer = @import("voxelizer.zig");
const hull3d = @import("hull3d.zig");

pub const ClipPlane = struct {
    valid: bool,
    axis: u8, // 0=X, 1=Y, 2=Z
    coord: u16,
    cost: f64,
    left_concavity: f64,
    right_concavity: f64,
    left_count: usize,
    right_count: usize,
    planes_evaluated: u32,
};

const PrincipalInfo = struct {
    centroid: [3]f32,
    axis_weights: [3]f32, // larger eigenvalue => preferred cut normal axis
};

/// Compute SIMD voxel centroid & 3x3 covariance matrix, then run 3x3 symmetric Jacobi
/// eigendecomposition to measure principal inertia axes for Khaled Mamou's symmetry term.
fn computePrincipalAxes(voxels: []const voxelizer.Voxel) PrincipalInfo {
    const n_f: f32 = @floatFromInt(voxels.len);
    var sum_v: @Vector(4, f32) = .{ 0.0, 0.0, 0.0, 0.0 };
    for (voxels) |v| {
        sum_v += @Vector(4, f32){
            @floatFromInt(v.x),
            @floatFromInt(v.y),
            @floatFromInt(v.z),
            0.0,
        };
    }
    const mean = sum_v / @as(@Vector(4, f32), @splat(n_f));

    // Symmetric 3x3 covariance matrix
    var cov: [3][3]f32 = .{
        .{ 0.0, 0.0, 0.0 },
        .{ 0.0, 0.0, 0.0 },
        .{ 0.0, 0.0, 0.0 },
    };
    for (voxels) |v| {
        const d = @Vector(4, f32){
            @floatFromInt(v.x),
            @floatFromInt(v.y),
            @floatFromInt(v.z),
            0.0,
        } - mean;
        cov[0][0] += d[0] * d[0];
        cov[0][1] += d[0] * d[1];
        cov[0][2] += d[0] * d[2];
        cov[1][1] += d[1] * d[1];
        cov[1][2] += d[1] * d[2];
        cov[2][2] += d[2] * d[2];
    }
    const inv_n = 1.0 / n_f;
    cov[0][0] *= inv_n;
    cov[0][1] *= inv_n;
    cov[0][2] *= inv_n;
    cov[1][0] = cov[0][1];
    cov[1][1] *= inv_n;
    cov[1][2] *= inv_n;
    cov[2][0] = cov[0][2];
    cov[2][1] = cov[1][2];
    cov[2][2] *= inv_n;

    // 6-sweep Jacobi diagonalization to extract principal variances & eigenvector alignment
    var evecs: [3][3]f32 = .{
        .{ 1.0, 0.0, 0.0 },
        .{ 0.0, 1.0, 0.0 },
        .{ 0.0, 0.0, 1.0 },
    };
    const pairs = [3][2]usize{ .{ 0, 1 }, .{ 0, 2 }, .{ 1, 2 } };
    var sweep: usize = 0;
    while (sweep < 6) : (sweep += 1) {
        for (pairs) |pr| {
            const p = pr[0];
            const q = pr[1];
            const apq = cov[p][q];
            if (@abs(apq) < 1e-6) continue;
            const tau = (cov[q][q] - cov[p][p]) / (2.0 * apq);
            const t = if (tau >= 0.0)
                1.0 / (tau + @sqrt(1.0 + tau * tau))
            else
                -1.0 / (-tau + @sqrt(1.0 + tau * tau));
            const c = 1.0 / @sqrt(1.0 + t * t);
            const s = t * c;

            const app = cov[p][p];
            const aqq = cov[q][q];
            cov[p][p] = c * c * app - 2.0 * s * c * apq + s * s * aqq;
            cov[q][q] = s * s * app + 2.0 * s * c * apq + c * c * aqq;
            cov[p][q] = 0.0;
            cov[q][p] = 0.0;

            var r: usize = 0;
            while (r < 3) : (r += 1) {
                if (r != p and r != q) {
                    const arp = cov[r][p];
                    const arq = cov[r][q];
                    cov[r][p] = c * arp - s * arq;
                    cov[p][r] = cov[r][p];
                    cov[r][q] = s * arp + c * arq;
                    cov[q][r] = cov[r][q];
                }
                const erp = evecs[r][p];
                const erq = evecs[r][q];
                evecs[r][p] = c * erp - s * erq;
                evecs[r][q] = s * erp + c * erq;
            }
        }
    }

    // Measure how closely each coordinate axis aligns with the dominant eigenvector
    var max_ev: usize = 0;
    if (cov[1][1] > cov[max_ev][max_ev]) max_ev = 1;
    if (cov[2][2] > cov[max_ev][max_ev]) max_ev = 2;

    return .{
        .centroid = .{ mean[0], mean[1], mean[2] },
        .axis_weights = .{
            @abs(evecs[0][max_ev]),
            @abs(evecs[1][max_ev]),
            @abs(evecs[2][max_ev]),
        },
    };
}

/// Partition `src` voxels by axis-aligned plane `coord` into `left_buf` (< coord) and `right_buf` (>= coord).
pub fn partitionVoxels(
    src: []const voxelizer.Voxel,
    axis: u8,
    coord: u16,
    left_buf: []voxelizer.Voxel,
    right_buf: []voxelizer.Voxel,
) [2]usize {
    var l_cnt: usize = 0;
    var r_cnt: usize = 0;
    for (src) |v| {
        const val = switch (axis) {
            0 => v.x,
            1 => v.y,
            else => v.z,
        };
        if (val < coord) {
            left_buf[l_cnt] = v;
            l_cnt += 1;
        } else {
            right_buf[r_cnt] = v;
            r_cnt += 1;
        }
    }
    return .{ l_cnt, r_cnt };
}

/// Khaled Mamou V-HACD Volumetric Clipping Plane Search:
/// Evaluates candidate X, Y, Z planes minimizing:
///   E(S, P) = E_con(S-, S+) + alpha * E_bal(S-, S+) + beta * E_sym(S, P)
pub fn findBestClippingPlane(
    voxels: []const voxelizer.Voxel,
    root_vol: f64,
    scratch_hull: *hull3d.HullScratch,
    left_buf: []voxelizer.Voxel,
    right_buf: []voxelizer.Voxel,
) ClipPlane {
    var bmin = [3]u16{ 65535, 65535, 65535 };
    var bmax = [3]u16{ 0, 0, 0 };
    for (voxels) |v| {
        if (v.x < bmin[0]) bmin[0] = v.x;
        if (v.x > bmax[0]) bmax[0] = v.x;
        if (v.y < bmin[1]) bmin[1] = v.y;
        if (v.y > bmax[1]) bmax[1] = v.y;
        if (v.z < bmin[2]) bmin[2] = v.z;
        if (v.z > bmax[2]) bmax[2] = v.z;
    }

    const principal = computePrincipalAxes(voxels);
    const alpha: f64 = 0.05;
    const beta: f64 = 0.05;

    var best = ClipPlane{
        .valid = false,
        .axis = 0,
        .coord = 0,
        .cost = 1e18,
        .left_concavity = 0.0,
        .right_concavity = 0.0,
        .left_count = 0,
        .right_count = 0,
        .planes_evaluated = 0,
    };

    var axis: u8 = 0;
    while (axis < 3) : (axis += 1) {
        const lo = bmin[axis];
        const hi = bmax[axis];
        if (hi <= lo + 2) continue;

        const span = hi - lo;
        const step: u16 = if (span > 14) 3 else if (span > 8) 2 else 1;
        var coord: u16 = lo + step;
        while (coord < hi) : (coord += step) {
            const counts = partitionVoxels(voxels, axis, coord, left_buf, right_buf);
            const lc = counts[0];
            const rc = counts[1];
            if (lc < 12 or rc < 12) continue;

            best.planes_evaluated += 1;
            const h_left = scratch_hull.computeVoxelHull(left_buf[0..lc]);
            const h_right = scratch_hull.computeVoxelHull(right_buf[0..rc]);

            const left_conc = @max(0.0, h_left.volume - @as(f64, @floatFromInt(lc))) / root_vol;
            const right_conc = @max(0.0, h_right.volume - @as(f64, @floatFromInt(rc))) / root_vol;
            const e_con = left_conc + right_conc;

            const diff_vol: f64 = if (lc > rc) @floatFromInt(lc - rc) else @floatFromInt(rc - lc);
            const e_bal = diff_vol / root_vol;

            // Symmetry preference: favors cutting near centroid along dominant inertia axis
            const c_dist = @abs(@as(f32, @floatFromInt(coord)) - principal.centroid[axis]) / @as(f32, @floatFromInt(span));
            const align_bonus = 1.0 - principal.axis_weights[axis];
            const e_sym: f64 = @as(f64, c_dist) * 0.5 + @as(f64, align_bonus) * 0.5;

            const total_cost = e_con + alpha * e_bal + beta * e_sym;
            if (total_cost < best.cost) {
                best.valid = true;
                best.axis = axis;
                best.coord = coord;
                best.cost = total_cost;
                best.left_concavity = left_conc;
                best.right_concavity = right_conc;
                best.left_count = lc;
                best.right_count = rc;
            }
        }
    }

    return best;
}
