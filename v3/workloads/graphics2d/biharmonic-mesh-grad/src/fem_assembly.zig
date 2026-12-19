const std = @import("std");
const mg = @import("mesh_gen.zig");

pub const FemSystem = struct {
    num_verts: usize,
    nnz: usize,
    row_ptr: []u32,
    col_idx: []u32,
    val: []f64,
    inv_mass: []f64,
    jacobi_diag: []f64,
};

fn cotAngle(a: mg.Vec2, b: mg.Vec2, opp: mg.Vec2) f64 {
    const ux = a.x - opp.x;
    const uy = a.y - opp.y;
    const vx = b.x - opp.x;
    const vy = b.y - opp.y;
    const dot = ux * vx + uy * vy;
    const cr = @abs(ux * vy - uy * vx);
    if (cr < 1e-12) return 0.1;
    return std.math.clamp(dot / cr, -0.25, 10.0);
}

fn triArea(a: mg.Vec2, b: mg.Vec2, c: mg.Vec2) f64 {
    return 0.5 * @abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x));
}

pub fn assembleBiLaplacianFem(
    alloc: std.mem.Allocator,
    dom: mg.GradDomain,
    pin_weight: f64,
) !FemSystem {
    const n = dom.verts.len;
    const max_deg: usize = 16;

    const nbr_cols = try alloc.alloc(u32, n * max_deg);
    const nbr_vals = try alloc.alloc(f64, n * max_deg);
    const deg = try alloc.alloc(usize, n);
    const mass = try alloc.alloc(f64, n);
    @memset(deg, 0);
    @memset(mass, 0.0);

    const addWeight = struct {
        fn call(cols: []u32, vals: []f64, d: []usize, u: usize, v: u32, w: f64) void {
            const base = u * max_deg;
            const len = d[u];
            for (0..len) |k| {
                if (cols[base + k] == v) {
                    vals[base + k] += w;
                    return;
                }
            }
            if (len < max_deg) {
                cols[base + len] = v;
                vals[base + len] = w;
                d[u] = len + 1;
            }
        }
    }.call;

    // Reserve slot 0 in every row for diagonal entry (self-loop)
    for (0..n) |i| {
        nbr_cols[i * max_deg] = @intCast(i);
        nbr_vals[i * max_deg] = 0.0;
        deg[i] = 1;
    }

    for (dom.tris) |t| {
        const v0 = t.v[0];
        const v1 = t.v[1];
        const v2 = t.v[2];
        const p0 = dom.verts[v0];
        const p1 = dom.verts[v1];
        const p2 = dom.verts[v2];

        const area = @max(triArea(p0, p1, p2), 1e-6);
        const third_area = area / 3.0;
        mass[v0] += third_area;
        mass[v1] += third_area;
        mass[v2] += third_area;

        const w01 = @max(0.05, 0.5 * cotAngle(p0, p1, p2));
        const w12 = @max(0.05, 0.5 * cotAngle(p1, p2, p0));
        const w20 = @max(0.05, 0.5 * cotAngle(p2, p0, p1));

        // Symmetric cotangent Laplacian L: off-diag = -w_ij, diag = +sum w_ij
        addWeight(nbr_cols, nbr_vals, deg, v0, v1, -w01);
        addWeight(nbr_cols, nbr_vals, deg, v1, v0, -w01);
        addWeight(nbr_cols, nbr_vals, deg, v0, v0, w01);
        addWeight(nbr_cols, nbr_vals, deg, v1, v1, w01);

        addWeight(nbr_cols, nbr_vals, deg, v1, v2, -w12);
        addWeight(nbr_cols, nbr_vals, deg, v2, v1, -w12);
        addWeight(nbr_cols, nbr_vals, deg, v1, v1, w12);
        addWeight(nbr_cols, nbr_vals, deg, v2, v2, w12);

        addWeight(nbr_cols, nbr_vals, deg, v2, v0, -w20);
        addWeight(nbr_cols, nbr_vals, deg, v0, v2, -w20);
        addWeight(nbr_cols, nbr_vals, deg, v2, v2, w20);
        addWeight(nbr_cols, nbr_vals, deg, v0, v0, w20);
    }

    var nnz: usize = 0;
    for (0..n) |i| nnz += deg[i];

    const row_ptr = try alloc.alloc(u32, n + 1);
    const col_idx = try alloc.alloc(u32, nnz);
    const val = try alloc.alloc(f64, nnz);
    const inv_mass = try alloc.alloc(f64, n);
    const jacobi_diag = try alloc.alloc(f64, n);

    var cursor: usize = 0;
    for (0..n) |i| {
        row_ptr[i] = @intCast(cursor);
        const m = @max(mass[i], 1e-4);
        inv_mass[i] = 1.0 / m;
        const base = i * max_deg;
        for (0..deg[i]) |k| {
            col_idx[cursor] = nbr_cols[base + k];
            val[cursor] = nbr_vals[base + k];
            cursor += 1;
        }
    }
    row_ptr[n] = @intCast(cursor);

    // Diagonal of (L * M^-1 * L + pin_weight * P): D_i = sum_j L_{j,i}^2 * M_j^{-1} + pin
    for (0..n) |i| {
        var diag_b: f64 = if (dom.pin_mask[i] != 0) pin_weight else 0.0;
        for (row_ptr[i]..row_ptr[i + 1]) |e| {
            const j = col_idx[e];
            const lij = val[e];
            diag_b += lij * lij * inv_mass[j];
        }
        jacobi_diag[i] = @max(diag_b, 1e-6);
    }

    return .{
        .num_verts = n,
        .nnz = nnz,
        .row_ptr = row_ptr,
        .col_idx = col_idx,
        .val = val,
        .inv_mass = inv_mass,
        .jacobi_diag = jacobi_diag,
    };
}
