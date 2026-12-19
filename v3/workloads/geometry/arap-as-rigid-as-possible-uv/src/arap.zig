const std = @import("std");
const math3d = @import("math3d.zig");
const mesh_mod = @import("mesh.zig");
const chol_mod = @import("sparse_cholesky.zig");

const Vec2 = math3d.Vec2;
const Mat2 = math3d.Mat2;
const F64x2 = math3d.F64x2;
const Mesh = mesh_mod.Mesh;
const SparseCholesky = chol_mod.SparseCholesky;

pub const ArapMetrics = struct {
    initial_energy: f64,
    final_energy: f64,
    isometric_l2: f64,
    mean_conformal: f64,
    max_stretch: f64,
    area_ratio: f64,
    flipped_tris: u32,
    iterations_run: u32,
    nnz_l: usize,
};

fn computeTriJacobian(uv: []const Vec2, tri: [3]u32, ref: *const mesh_mod.TriRef) Mat2 {
    const uv0 = uv[tri[0]];
    const du1 = uv[tri[1]].sub(uv0);
    const du2 = uv[tri[2]].sub(uv0);

    const inv_x1 = 1.0 / ref.x1x;
    const inv_y2 = 1.0 / ref.x2y;
    const shear = -ref.x2x * inv_x1 * inv_y2;

    return .{
        .m00 = du1.x * inv_x1,
        .m01 = @mulAdd(f64, du1.x, shear, du2.x * inv_y2),
        .m10 = du1.y * inv_x1,
        .m11 = @mulAdd(f64, du1.y, shear, du2.y * inv_y2),
    };
}

/// Local step: compute optimal SO(2) rotation R_t for every triangle via exact 2x2 SVD
/// of the cotangent-weighted edge covariance matrix S_t, and evaluate current ARAP energy.
fn localStep(m: *const Mesh, uv: []const Vec2, rots: []Mat2) f64 {
    var total_energy: f64 = 0.0;
    for (0..m.nt) |t| {
        const tri = m.tris[t];
        const ref = &m.tri_refs[t];

        const x0 = Vec2.init(0.0, 0.0);
        const x1 = Vec2.init(ref.x1x, 0.0);
        const x2 = Vec2.init(ref.x2x, ref.x2y);
        const xs = [3]Vec2{ x0, x1, x2 };
        const us = [3]Vec2{ uv[tri[0]], uv[tri[1]], uv[tri[2]] };

        // Edges opposite local vertices 0, 1, 2
        const edges = [3][2]usize{
            .{ 1, 2 },
            .{ 2, 0 },
            .{ 0, 1 },
        };

        var s00: f64 = 0.0;
        var s01: f64 = 0.0;
        var s10: f64 = 0.0;
        var s11: f64 = 0.0;

        inline for (0..3) |e| {
            const a = edges[e][0];
            const b = edges[e][1];
            const w = ref.half_cot[e];
            const du = us[a].sub(us[b]);
            const dx = xs[a].sub(xs[b]);
            const wdu_x = w * du.x;
            const wdu_y = w * du.y;
            s00 = @mulAdd(f64, wdu_x, dx.x, s00);
            s01 = @mulAdd(f64, wdu_x, dx.y, s01);
            s10 = @mulAdd(f64, wdu_y, dx.x, s10);
            s11 = @mulAdd(f64, wdu_y, dx.y, s11);
        }

        const svd = math3d.svd2x2(.{
            .m00 = s00,
            .m01 = s01,
            .m10 = s10,
            .m11 = s11,
        });
        rots[t] = svd.rot;

        // Evaluate exact weighted ARAP energy with the newly fitted R_t
        var tri_e: f64 = 0.0;
        inline for (0..3) |e| {
            const a = edges[e][0];
            const b = edges[e][1];
            const w = ref.half_cot[e];
            const du = us[a].sub(us[b]);
            const rdx = svd.rot.mulVec(xs[a].sub(xs[b]));
            const diff = du.sub(rdx);
            tri_e = @mulAdd(f64, w, diff.normSq(), tri_e);
        }
        total_energy += 0.5 * tri_e;
    }
    return total_energy;
}

/// Global step: assemble cotangent-weighted rotated-edge RHS and solve with prefactored Cholesky.
fn globalStep(m: *const Mesh, chol: *const SparseCholesky, rots: []const Mat2, rhs: []Vec2, uv: []Vec2) void {
    @memset(rhs, Vec2.init(0.0, 0.0));
    const pin = chol.pin_vid;
    const pin_uv = uv[pin];

    const edges = [3][2]usize{
        .{ 1, 2 },
        .{ 2, 0 },
        .{ 0, 1 },
    };

    for (0..m.nt) |t| {
        const tri = m.tris[t];
        const ref = &m.tri_refs[t];
        const rot = rots[t];

        const xs = [3]Vec2{
            Vec2.init(0.0, 0.0),
            Vec2.init(ref.x1x, 0.0),
            Vec2.init(ref.x2x, ref.x2y),
        };

        inline for (0..3) |e| {
            const la = edges[e][0];
            const lb = edges[e][1];
            const va = tri[la];
            const vb = tri[lb];
            const w = ref.half_cot[e];

            const rdx = rot.mulVec(xs[la].sub(xs[lb]));
            const contrib = rdx.scale(w);

            // Equation for va: +w*(u_a - u_b) = +w*R*(x_a - x_b)
            // Equation for vb: +w*(u_b - u_a) = -w*R*(x_a - x_b)
            if (va != pin) {
                rhs[va] = rhs[va].add(contrib);
                if (vb == pin) {
                    rhs[va] = rhs[va].add(pin_uv.scale(w));
                }
            }
            if (vb != pin) {
                rhs[vb] = rhs[vb].sub(contrib);
                if (va == pin) {
                    rhs[vb] = rhs[vb].add(pin_uv.scale(w));
                }
            }
        }
    }

    chol.solveUV(rhs, uv);
}

/// Evaluate geometric quality metrics of the UV parameterization using per-triangle 2x2 SVD.
fn evaluateDistortion(m: *const Mesh, uv: []const Vec2) struct {
    isometric_l2: f64,
    mean_conformal: f64,
    max_stretch: f64,
    area_ratio: f64,
    flipped_tris: u32,
} {
    var iso_acc: f64 = 0.0;
    var conf_acc: f64 = 0.0;
    var uv_area_sum: f64 = 0.0;
    var max_s: f64 = 0.0;
    var flipped: u32 = 0;

    for (0..m.nt) |t| {
        const tri = m.tris[t];
        const ref = &m.tri_refs[t];
        const j = computeTriJacobian(uv, tri, ref);
        const svd = math3d.svd2x2(j);

        if (j.det() <= 0.0) {
            flipped += 1;
        }

        const d1 = svd.s1 - 1.0;
        const d2 = svd.s2 - 1.0;
        iso_acc += ref.area * (d1 * d1 + d2 * d2);

        const s2_pos = @max(1e-9, @abs(svd.s2));
        const conf = 0.5 * (svd.s1 / s2_pos + s2_pos / @max(1e-9, svd.s1));
        conf_acc += ref.area * conf;

        const tri_uv_area = 0.5 * uv[tri[1]].sub(uv[tri[0]]).cross(uv[tri[2]].sub(uv[tri[0]]));
        uv_area_sum += tri_uv_area;

        if (svd.s1 > max_s) max_s = svd.s1;
    }

    return .{
        .isometric_l2 = @sqrt(iso_acc / m.total_area),
        .mean_conformal = conf_acc / m.total_area,
        .max_stretch = max_s,
        .area_ratio = uv_area_sum / m.total_area,
        .flipped_tris = flipped,
    };
}

pub fn solveArap(
    alloc: std.mem.Allocator,
    m: *const Mesh,
    uv: []Vec2,
    pin_vid: usize,
    max_iters: u32,
) !ArapMetrics {
    // 1. Prefactor the cotangent Laplacian ONCE with sparse Cholesky
    const chol = try SparseCholesky.buildFromMesh(alloc, m, pin_vid);

    const rots = try alloc.alloc(Mat2, m.nt);
    const rhs = try alloc.alloc(Vec2, m.nv);

    // 2. Initial local step to measure starting ARAP energy
    const init_energy = localStep(m, uv, rots);
    var prev_energy = init_energy;
    var iters: u32 = 0;

    // 3. Alternating Local-Global iterations
    for (0..max_iters) |_| {
        globalStep(m, &chol, rots, rhs, uv);
        const cur_energy = localStep(m, uv, rots);
        iters += 1;

        // Monotonic energy decrease invariant (tiny numerical slack for FP rounding)
        if (cur_energy > prev_energy + 1e-8) {
            return error.NonMonotonicEnergy;
        }
        const rel_drop = (prev_energy - cur_energy) / @max(1e-12, prev_energy);
        prev_energy = cur_energy;
        if (rel_drop < 1e-7) break;
    }

    const q = evaluateDistortion(m, uv);
    return .{
        .initial_energy = init_energy,
        .final_energy = prev_energy,
        .isometric_l2 = q.isometric_l2,
        .mean_conformal = q.mean_conformal,
        .max_stretch = q.max_stretch,
        .area_ratio = q.area_ratio,
        .flipped_tris = q.flipped_tris,
        .iterations_run = iters,
        .nnz_l = chol.nnz_l,
    };
}
