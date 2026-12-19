const std = @import("std");
const bspline = @import("bspline.zig");
const octree_mod = @import("octree.zig");
const cloud = @import("point_cloud.zig");

pub const SolveReport = struct {
    initial_residual: f32,
    final_residual: f32,
    iso_value: f32,
    sample_std_dev: f32,
    total_relaxations: u64,
    v_cycles: u32,
};

/// Perform `iters` Gauss-Seidel SOR smoothing sweeps at `depth` for:
///   (A_lap + screen_diag) * chi = rhs
fn smoothLevel(tree: *octree_mod.Octree, depth: usize, iters: usize, omega: f32) u64 {
    const cnt = tree.level_counts[depth];
    const lap_scale: f32 = @floatFromInt(@as(u32, 1) << @intCast(depth));
    const diag_lap = bspline.LAPLACIAN_27[13] * lap_scale;
    const reg_eps: f32 = 1e-3 * lap_scale; // tiny weak Dirichlet stabilizer for zero-mean mode

    var relax_ops: u64 = 0;
    var iter: usize = 0;
    while (iter < iters) : (iter += 1) {
        // Alternate forward/backward Gauss-Seidel sweep (symmetric SOR smoother)
        const reverse = (iter & 1) == 1;
        var k: usize = 0;
        while (k < cnt) : (k += 1) {
            const idx = if (reverse) (cnt - 1 - k) else k;
            const node = tree.level_lists[depth][idx].?;

            var off_diag: f32 = 0.0;
            var n_idx: usize = 0;
            while (n_idx < 27) : (n_idx += 1) {
                if (n_idx == 13) continue;
                if (node.neighbors[n_idx]) |nbr| {
                    @branchHint(.likely);
                    off_diag += bspline.LAPLACIAN_27[n_idx] * nbr.solution;
                }
            }
            const diag = diag_lap + node.screen_weight + reg_eps;
            const target = (node.rhs - off_diag * lap_scale) / diag;
            node.solution = node.solution + omega * (target - node.solution);
            relax_ops += 1;
        }
    }
    return relax_ops;
}

/// Compute nodal residual r = rhs - A * chi at `depth` and return its L2 norm.
fn computeResidual(tree: *octree_mod.Octree, depth: usize) f32 {
    const cnt = tree.level_counts[depth];
    const lap_scale: f32 = @floatFromInt(@as(u32, 1) << @intCast(depth));
    const reg_eps: f32 = 1e-3 * lap_scale;
    var norm_sq: f64 = 0.0;

    var i: usize = 0;
    while (i < cnt) : (i += 1) {
        const node = tree.level_lists[depth][i].?;
        var a_chi: f32 = (node.screen_weight + reg_eps) * node.solution;
        var n_idx: usize = 0;
        while (n_idx < 27) : (n_idx += 1) {
            if (node.neighbors[n_idx]) |nbr| {
                @branchHint(.likely);
                a_chi += (bspline.LAPLACIAN_27[n_idx] * lap_scale) * nbr.solution;
            }
        }
        const r = node.rhs - a_chi;
        node.residual = r;
        norm_sq += @as(f64, r) * @as(f64, r);
    }
    return @floatCast(@sqrt(norm_sq));
}

/// Prolongate coarse-level solution (or correction) from `coarse_depth` to `coarse_depth + 1`
/// using trilinear 27-neighbor B-spline weights (`3/4` near parent, `1/4` adjacent parent per axis).
fn prolongateLevel(tree: *octree_mod.Octree, coarse_depth: usize, additive: bool) void {
    const fine_depth = coarse_depth + 1;
    const cnt = tree.level_counts[fine_depth];
    var i: usize = 0;
    while (i < cnt) : (i += 1) {
        const child = tree.level_lists[fine_depth][i].?;
        const p = child.parent.?;

        const sx: i32 = if ((child.child_idx & 1) != 0) 1 else -1;
        const sy: i32 = if (((child.child_idx >> 1) & 1) != 0) 1 else -1;
        const sz: i32 = if (((child.child_idx >> 2) & 1) != 0) 1 else -1;

        var interp: f32 = 0.0;
        var w_sum: f32 = 0.0;
        var kz: usize = 0;
        while (kz < 2) : (kz += 1) {
            const pz_off: i32 = if (kz == 0) 1 else (1 + sz);
            const wz: f32 = if (kz == 0) 0.75 else 0.25;
            var ky: usize = 0;
            while (ky < 2) : (ky += 1) {
                const py_off: i32 = if (ky == 0) 1 else (1 + sy);
                const wy: f32 = if (ky == 0) 0.75 else 0.25;
                var kx: usize = 0;
                while (kx < 2) : (kx += 1) {
                    const px_off: i32 = if (kx == 0) 1 else (1 + sx);
                    const wx: f32 = if (kx == 0) 0.75 else 0.25;
                    const p_nidx: usize = @intCast(pz_off * 9 + py_off * 3 + px_off);
                    if (p.neighbors[p_nidx]) |p_nbr| {
                        @branchHint(.likely);
                        const w = wx * wy * wz;
                        interp += p_nbr.solution * w;
                        w_sum += w;
                    }
                }
            }
        }
        const val = if (w_sum > 1e-6) interp / w_sum else p.solution;
        if (additive) {
            child.solution += val;
        } else {
            child.solution = val;
        }
    }
}

/// Restrict fine-level residuals from `fine_depth` onto `fine_depth - 1` RHS for V-cycle correction.
fn restrictResidual(tree: *octree_mod.Octree, fine_depth: usize) void {
    const coarse_depth = fine_depth - 1;
    const coarse_cnt = tree.level_counts[coarse_depth];
    var ci: usize = 0;
    while (ci < coarse_cnt) : (ci += 1) {
        const cn = tree.level_lists[coarse_depth][ci].?;
        cn.rhs = 0.0;
        cn.solution = 0.0;
    }

    const fine_cnt = tree.level_counts[fine_depth];
    var fi: usize = 0;
    while (fi < fine_cnt) : (fi += 1) {
        const fn_node = tree.level_lists[fine_depth][fi].?;
        const p = fn_node.parent.?;
        p.rhs += fn_node.residual * 0.25;
    }
}

/// Cascadic + V-Cycle Multigrid Screened Poisson Solver across octree depths 1..MAX_DEPTH.
pub fn solvePoissonMultigrid(
    tree: *octree_mod.Octree,
    samples: []const cloud.OrientedSample,
) SolveReport {
    var total_ops: u64 = 0;

    // Measure initial residual at finest level (chi = 0)
    const initial_residual = computeResidual(tree, octree_mod.MAX_DEPTH);

    // Stage 1: Cascadic coarse-to-fine solve (Kazhdan 2006 / 2013)
    total_ops += smoothLevel(tree, 1, 16, 1.15);
    var d: usize = 1;
    while (d < octree_mod.MAX_DEPTH) : (d += 1) {
        prolongateLevel(tree, d, false);
        const iters: usize = if (d + 1 == octree_mod.MAX_DEPTH) 6 else 8;
        total_ops += smoothLevel(tree, d + 1, iters, 1.15);
    }

    // Save original fine-level RHS so V-cycle residual-correction passes can overwrite coarse RHS cleanly
    // Stage 2: 3 Multigrid V-cycles (fine -> coarse -> fine) for rapid global error damping
    const n_cycles: u32 = 3;
    var cyc: u32 = 0;
    while (cyc < n_cycles) : (cyc += 1) {
        // Downward sweep: pre-smooth + restrict residual
        var lvl: usize = octree_mod.MAX_DEPTH;
        while (lvl > 1) : (lvl -= 1) {
            total_ops += smoothLevel(tree, lvl, 3, 1.10);
            _ = computeResidual(tree, lvl);
            restrictResidual(tree, lvl);
        }

        // Direct coarse solve at depth 1
        total_ops += smoothLevel(tree, 1, 16, 1.15);

        // Upward sweep: prolongate error correction + post-smooth
        var up: usize = 1;
        while (up < octree_mod.MAX_DEPTH) : (up += 1) {
            prolongateLevel(tree, up, true);
            total_ops += smoothLevel(tree, up + 1, 3, 1.10);
        }
    }

    // Final fine-level polish
    total_ops += smoothLevel(tree, octree_mod.MAX_DEPTH, 4, 1.05);
    const final_residual = computeResidual(tree, octree_mod.MAX_DEPTH);

    // Compute Kazhdan-Hoppe area-weighted iso-value gamma = sum(w_p * chi(p)) / sum(w_p)
    var weighted_sum: f64 = 0.0;
    var weight_total: f64 = 0.0;
    for (samples) |s| {
        const v = tree.evaluateIndicator(s.pos[0], s.pos[1], s.pos[2]);
        weighted_sum += @as(f64, s.weight) * @as(f64, v);
        weight_total += @as(f64, s.weight);
    }
    const iso_value: f32 = @floatCast(if (weight_total > 1e-9) weighted_sum / weight_total else 0.0);

    // Compute sample iso-value standard deviation (surface tightness metric)
    var var_sum: f64 = 0.0;
    for (samples) |s| {
        const diff = @as(f64, tree.evaluateIndicator(s.pos[0], s.pos[1], s.pos[2]) - iso_value);
        var_sum += @as(f64, s.weight) * diff * diff;
    }
    const std_dev: f32 = @floatCast(@sqrt(if (weight_total > 1e-9) var_sum / weight_total else 0.0));

    return .{
        .initial_residual = initial_residual,
        .final_residual = final_residual,
        .iso_value = iso_value,
        .sample_std_dev = std_dev,
        .total_relaxations = total_ops,
        .v_cycles = n_cycles,
    };
}
