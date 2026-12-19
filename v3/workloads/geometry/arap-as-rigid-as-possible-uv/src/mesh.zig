const std = @import("std");
const math3d = @import("math3d.zig");
const Vec2 = math3d.Vec2;
const Vec3 = math3d.Vec3;

pub const SurfaceKind = enum(u8) {
    bumpy_dome,
    hyperbolic_saddle,
    organic_peaks,
};

pub const TriRef = struct {
    /// Local isometric 2D reference coordinates of triangle vertices:
    /// x0 = (0, 0), x1 = (x1x, 0), x2 = (x2x, x2y)
    x1x: f64,
    x2x: f64,
    x2y: f64,
    area: f64,
    /// Half-cotangent weights opposite local vertices 0, 1, 2:
    /// w[0] is weight for edge (v1, v2) opposite v0
    /// w[1] is weight for edge (v2, v0) opposite v1
    /// w[2] is weight for edge (v0, v1) opposite v2
    half_cot: [3]f64,
};

pub const Mesh = struct {
    nv: usize,
    nt: usize,
    positions: []Vec3,
    tris: [][3]u32,
    tri_refs: []TriRef,
    is_boundary: []bool,
    boundary_loop: []u32,
    total_area: f64,

    // Vertex-to-neighbor CSR (for Tutte init and Laplacian construction)
    v_rowptr: []usize,
    v_colidx: []u32,

    // Vertex-to-incident-triangle CSR
    vt_rowptr: []usize,
    vt_tris: []u32,
    vt_local_idx: []u8,
};

fn evalSurface(kind: SurfaceKind, u: f64, v: f64) Vec3 {
    // u, v in [-1, 1]
    switch (kind) {
        .bumpy_dome => {
            // High Gaussian curvature spherical cap with radial ridges
            const r2 = u * u + v * v;
            const r = @sqrt(r2);
            const dome = 1.15 * @cos(r * 0.88);
            const ridge = 0.08 * @sin(4.0 * u) * @cos(4.0 * v) * @exp(-0.5 * r2);
            const swirl = 0.05 * @sin(3.0 * (u + v));
            return Vec3.init(u * 1.1, v * 1.1, dome + ridge + swirl);
        },
        .hyperbolic_saddle => {
            // Negative Gaussian curvature saddle with nonlinear wave pinch
            const z = 0.62 * (u * u - v * v) + 0.14 * @sin(2.8 * u) * @sin(2.8 * v);
            const x = u + 0.08 * u * v * v;
            const y = v - 0.06 * v * u * u;
            return Vec3.init(x, y, z);
        },
        .organic_peaks => {
            // Multi-peak organic shell with both positive and negative curvature regions
            const d1 = (u - 0.42) * (u - 0.42) + (v - 0.35) * (v - 0.35);
            const d2 = (u + 0.45) * (u + 0.45) + (v + 0.28) * (v + 0.28);
            const d3 = (u + 0.10) * (u + 0.10) + (v - 0.55) * (v - 0.55);
            const z = 0.82 * @exp(-3.2 * d1) + 0.72 * @exp(-2.8 * d2) - 0.48 * @exp(-3.6 * d3) + 0.07 * @cos(3.5 * u - 2.2 * v);
            return Vec3.init(u * 1.05, v * 1.05, z);
        },
    }
}

pub fn generateGridMesh(alloc: std.mem.Allocator, kind: SurfaceKind, n: usize) !Mesh {
    const nv = n * n;
    const nt = 2 * (n - 1) * (n - 1);

    const positions = try alloc.alloc(Vec3, nv);
    const tris = try alloc.alloc([3]u32, nt);
    const tri_refs = try alloc.alloc(TriRef, nt);
    const is_boundary = try alloc.alloc(bool, nv);
    @memset(is_boundary, false);

    const inv_nm1 = 2.0 / @as(f64, @floatFromInt(n - 1));
    for (0..n) |iy| {
        const v = -1.0 + @as(f64, @floatFromInt(iy)) * inv_nm1;
        for (0..n) |ix| {
            const u = -1.0 + @as(f64, @floatFromInt(ix)) * inv_nm1;
            const vid = iy * n + ix;
            positions[vid] = evalSurface(kind, u, v);
            if (ix == 0 or iy == 0 or ix == n - 1 or iy == n - 1) {
                is_boundary[vid] = true;
            }
        }
    }

    // Build CCW boundary loop of length 4*(n-1)
    const b_len = 4 * (n - 1);
    const boundary_loop = try alloc.alloc(u32, b_len);
    var bi: usize = 0;
    // Bottom edge: ix = 0..n-2, iy = 0
    for (0..n - 1) |ix| {
        boundary_loop[bi] = @intCast(ix);
        bi += 1;
    }
    // Right edge: ix = n-1, iy = 0..n-2
    for (0..n - 1) |iy| {
        boundary_loop[bi] = @intCast(iy * n + (n - 1));
        bi += 1;
    }
    // Top edge: ix = n-1..1, iy = n-1
    for (0..n - 1) |k| {
        const ix = (n - 1) - k;
        boundary_loop[bi] = @intCast((n - 1) * n + ix);
        bi += 1;
    }
    // Left edge: ix = 0, iy = n-1..1
    for (0..n - 1) |k| {
        const iy = (n - 1) - k;
        boundary_loop[bi] = @intCast(iy * n);
        bi += 1;
    }

    // Alternate diagonal triangulation for isotropic mesh symmetry
    var ti: usize = 0;
    for (0..n - 1) |iy| {
        for (0..n - 1) |ix| {
            const v00: u32 = @intCast(iy * n + ix);
            const v10: u32 = @intCast(iy * n + ix + 1);
            const v01: u32 = @intCast((iy + 1) * n + ix);
            const v11: u32 = @intCast((iy + 1) * n + ix + 1);
            if (((ix + iy) & 1) == 0) {
                tris[ti] = .{ v00, v10, v11 };
                ti += 1;
                tris[ti] = .{ v00, v11, v01 };
                ti += 1;
            } else {
                tris[ti] = .{ v00, v10, v01 };
                ti += 1;
                tris[ti] = .{ v10, v11, v01 };
                ti += 1;
            }
        }
    }

    // Precompute local isometric 2D reference frames and half-cotangent weights
    var total_area: f64 = 0.0;
    for (0..nt) |t| {
        const idx = tris[t];
        const p0 = positions[idx[0]];
        const p1 = positions[idx[1]];
        const p2 = positions[idx[2]];

        const e01 = p1.sub(p0);
        const e02 = p2.sub(p0);
        const e12 = p2.sub(p1);

        const len01 = e01.norm();
        const x_axis = e01.scale(1.0 / len01);
        const cross_n = e01.cross(e02);
        const dbl_area = cross_n.norm();
        const area = 0.5 * dbl_area;
        total_area += area;

        const n_hat = cross_n.scale(1.0 / dbl_area);
        const y_axis = n_hat.cross(x_axis);

        const x2x = e02.dot(x_axis);
        const x2y = e02.dot(y_axis);

        // Cotangents at vertices 0, 1, 2:
        // cot(theta_0) = (e01 . e02) / |e01 x e02| -> opposite edge (1, 2) -> half_cot[0]
        // cot(theta_1) = ((-e01) . e12) / dbl_area -> opposite edge (2, 0) -> half_cot[1]
        // cot(theta_2) = ((-e02) . (-e12)) / dbl_area -> opposite edge (0, 1) -> half_cot[2]
        const inv_2dbl = 0.5 / dbl_area;
        const c0 = @max(1e-6, e01.dot(e02) * inv_2dbl);
        const c1 = @max(1e-6, (-e01.dot(e12)) * inv_2dbl);
        const c2 = @max(1e-6, e02.dot(e12) * inv_2dbl);

        tri_refs[t] = .{
            .x1x = len01,
            .x2x = x2x,
            .x2y = x2y,
            .area = area,
            .half_cot = .{ c0, c1, c2 },
        };
    }

    // Build vertex-to-incident-triangle CSR
    const vt_rowptr = try alloc.alloc(usize, nv + 1);
    @memset(vt_rowptr, 0);
    for (0..nt) |t| {
        vt_rowptr[tris[t][0] + 1] += 1;
        vt_rowptr[tris[t][1] + 1] += 1;
        vt_rowptr[tris[t][2] + 1] += 1;
    }
    for (0..nv) |v| {
        vt_rowptr[v + 1] += vt_rowptr[v];
    }
    const vt_tris = try alloc.alloc(u32, vt_rowptr[nv]);
    const vt_local_idx = try alloc.alloc(u8, vt_rowptr[nv]);
    const cursor = try alloc.alloc(usize, nv);
    @memcpy(cursor, vt_rowptr[0..nv]);
    for (0..nt) |t| {
        inline for (0..3) |li| {
            const v = tris[t][li];
            const pos = cursor[v];
            vt_tris[pos] = @intCast(t);
            vt_local_idx[pos] = @intCast(li);
            cursor[v] = pos + 1;
        }
    }

    // Build unique sorted vertex-to-neighbor adjacency CSR
    const v_rowptr = try alloc.alloc(usize, nv + 1);
    v_rowptr[0] = 0;
    // Upper bound on degree per vertex in our mesh is <= 16
    var tmp_nbrs: [32]u32 = undefined;
    var total_edges: usize = 0;
    for (0..nv) |v| {
        var cnt: usize = 0;
        for (vt_rowptr[v]..vt_rowptr[v + 1]) |k| {
            const t = vt_tris[k];
            const tri = tris[t];
            inline for (0..3) |li| {
                const u = tri[li];
                if (u != v) {
                    var exists = false;
                    for (0..cnt) |j| {
                        if (tmp_nbrs[j] == u) {
                            exists = true;
                            break;
                        }
                    }
                    if (!exists) {
                        tmp_nbrs[cnt] = u;
                        cnt += 1;
                    }
                }
            }
        }
        total_edges += cnt;
        v_rowptr[v + 1] = total_edges;
    }

    const v_colidx = try alloc.alloc(u32, total_edges);
    for (0..nv) |v| {
        var cnt: usize = 0;
        for (vt_rowptr[v]..vt_rowptr[v + 1]) |k| {
            const t = vt_tris[k];
            const tri = tris[t];
            inline for (0..3) |li| {
                const u = tri[li];
                if (u != v) {
                    var exists = false;
                    for (0..cnt) |j| {
                        if (tmp_nbrs[j] == u) {
                            exists = true;
                            break;
                        }
                    }
                    if (!exists) {
                        tmp_nbrs[cnt] = u;
                        cnt += 1;
                    }
                }
            }
        }
        std.sort.pdq(u32, tmp_nbrs[0..cnt], {}, std.sort.asc(u32));
        @memcpy(v_colidx[v_rowptr[v]..v_rowptr[v + 1]], tmp_nbrs[0..cnt]);
    }

    return .{
        .nv = nv,
        .nt = nt,
        .positions = positions,
        .tris = tris,
        .tri_refs = tri_refs,
        .is_boundary = is_boundary,
        .boundary_loop = boundary_loop,
        .total_area = total_area,
        .v_rowptr = v_rowptr,
        .v_colidx = v_colidx,
        .vt_rowptr = vt_rowptr,
        .vt_tris = vt_tris,
        .vt_local_idx = vt_local_idx,
    };
}
