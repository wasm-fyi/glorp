const std = @import("std");
const math3d = @import("math3d.zig");
const mesh_mod = @import("mesh.zig");
const Vec2 = math3d.Vec2;
const F64x2 = math3d.F64x2;
const Mesh = mesh_mod.Mesh;

/// Compute a guaranteed fold-free initial UV parameterization using
/// arc-length boundary circle mapping + Tutte / Floater Mean-Value Coordinate
/// interior harmonic relaxation (SOR).
pub fn computeTutteInitUV(alloc: std.mem.Allocator, m: *const Mesh) ![]Vec2 {
    const uv = try alloc.alloc(Vec2, m.nv);
    @memset(uv, Vec2.init(0.0, 0.0));

    // 1. Compute total 3D boundary perimeter and map boundary onto a circle
    // whose area equals the 3D surface area: R = sqrt(Area / pi)
    const b = m.boundary_loop;
    const blen = b.len;
    const arc = try alloc.alloc(f64, blen + 1);
    arc[0] = 0.0;
    for (0..blen) |i| {
        const v0 = b[i];
        const v1 = b[(i + 1) % blen];
        arc[i + 1] = arc[i] + m.positions[v1].sub(m.positions[v0]).norm();
    }
    const perim = arc[blen];
    const radius = @sqrt(m.total_area / std.math.pi);
    const two_pi = 2.0 * std.math.pi;

    for (0..blen) |i| {
        const theta = two_pi * (arc[i] / perim);
        uv[b[i]] = Vec2.init(radius * @cos(theta), radius * @sin(theta));
    }

    // 2. Compute positive Floater Mean-Value Coordinates weights for interior vertices
    // w_ij = (tan(alpha_ij/2) + tan(beta_ij/2)) / ||p_j - p_i||
    // Using half-angle identity: tan(theta/2) = |a x b| / (|a||b| + a.b)
    const total_adj = m.v_rowptr[m.nv];
    const mvc_w = try alloc.alloc(f64, total_adj);
    @memset(mvc_w, 0.0);

    for (0..m.nt) |t| {
        const tri = m.tris[t];
        inline for (0..3) |ci| {
            const vi = tri[ci];
            if (!m.is_boundary[vi]) {
                const vj = tri[(ci + 1) % 3];
                const vk = tri[(ci + 2) % 3];
                const pi = m.positions[vi];
                const e_j = m.positions[vj].sub(pi);
                const e_k = m.positions[vk].sub(pi);
                const lj = e_j.norm();
                const lk = e_k.norm();
                const cross_norm = e_j.cross(e_k).norm();
                const dot_jk = e_j.dot(e_k);
                const tan_half = cross_norm / (@max(1e-15, lj * lk + dot_jk));
                // Add tan(angle/2)/lj to edge (vi, vj) and tan(angle/2)/lk to edge (vi, vk)
                addAdjWeight(m.v_rowptr, m.v_colidx, mvc_w, vi, vj, tan_half / lj);
                addAdjWeight(m.v_rowptr, m.v_colidx, mvc_w, vi, vk, tan_half / lk);
            }
        }
    }

    // Normalize weights per interior vertex
    for (0..m.nv) |v| {
        if (m.is_boundary[v]) continue;
        var sum: f64 = 0.0;
        for (m.v_rowptr[v]..m.v_rowptr[v + 1]) |k| {
            sum += mvc_w[k];
        }
        const inv_sum = 1.0 / @max(1e-15, sum);
        for (m.v_rowptr[v]..m.v_rowptr[v + 1]) |k| {
            mvc_w[k] *= inv_sum;
        }
    }

    // 3. Solve interior convex combination via Red-Black / Gauss-Seidel SOR (omega = 1.65)
    const omega: f64 = 1.65;
    const one_m_omega: f64 = 1.0 - omega;
    const v_omega: F64x2 = @splat(omega);
    const v_omo: F64x2 = @splat(one_m_omega);

    for (0..180) |_| {
        var max_delta: f64 = 0.0;
        for (0..m.nv) |v| {
            if (m.is_boundary[v]) continue;
            var acc = F64x2{ 0.0, 0.0 };
            for (m.v_rowptr[v]..m.v_rowptr[v + 1]) |k| {
                const wv: F64x2 = @splat(mvc_w[k]);
                acc = @mulAdd(F64x2, wv, uv[m.v_colidx[k]].toSimd(), acc);
            }
            const old = uv[v].toSimd();
            const nxt = @mulAdd(F64x2, v_omega, acc, v_omo * old);
            const diff = nxt - old;
            const d2 = diff[0] * diff[0] + diff[1] * diff[1];
            if (d2 > max_delta) max_delta = d2;
            uv[v] = Vec2.fromSimd(nxt);
        }
        if (max_delta < 1e-16) break;
    }

    return uv;
}

fn addAdjWeight(rowptr: []const usize, colidx: []const u32, weights: []f64, row: usize, col: u32, val: f64) void {
    var lo = rowptr[row];
    var hi = rowptr[row + 1];
    while (lo < hi) {
        const mid = lo + ((hi - lo) >> 1);
        const c = colidx[mid];
        if (c == col) {
            weights[mid] += val;
            return;
        } else if (c < col) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
}
