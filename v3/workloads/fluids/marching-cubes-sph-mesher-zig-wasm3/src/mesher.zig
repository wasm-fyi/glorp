const std = @import("std");
const sph = @import("sph.zig");
const mc = @import("mc_tables.zig");

pub const GRID_N: usize = 26;
pub const GRID_CELLS: usize = GRID_N * GRID_N * GRID_N;
pub const ISO_LEVEL: f32 = 0.28;

pub const MeshStats = struct {
    vertex_count: u32,
    triangle_count: u32,
    boundary_edges: u32,
    surface_area: f32,
    signed_volume: f32,
    mesh_hash: u64,
};

fn v3cross(a: sph.Vec4, b: sph.Vec4) sph.Vec4 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0,
    };
}

fn v3len(a: sph.Vec4) f32 {
    return @sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
}

fn v3dot(a: sph.Vec4, b: sph.Vec4) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

pub fn buildColorField(alloc: std.mem.Allocator, sys: *sph.SphSystem) ![]f32 {
    const field = try alloc.alloc(f32, GRID_CELLS);
    @memset(field, 0.0);

    sys.buildHash();
    const inv_gn: f32 = 1.0 / @as(f32, @floatFromInt(GRID_N - 1));
    const splat_r: f32 = sph.H_RADIUS * 1.15;
    const splat_r2: f32 = splat_r * splat_r;

    for (0..GRID_N) |gz| {
        const pz = @as(f32, @floatFromInt(gz)) * inv_gn;
        for (0..GRID_N) |gy| {
            const py = @as(f32, @floatFromInt(gy)) * inv_gn;
            for (0..GRID_N) |gx| {
                const px = @as(f32, @floatFromInt(gx)) * inv_gn;
                const vp: sph.Vec4 = .{ px, py, pz, 0.0 };

                const cx = sph.SphSystem.gridCoord(px);
                const cy = sph.SphSystem.gridCoord(py);
                const cz = sph.SphSystem.gridCoord(pz);

                var cval: f32 = 0.0;
                var dz: i32 = -1;
                while (dz <= 1) : (dz += 1) {
                    var dy: i32 = -1;
                    while (dy <= 1) : (dy += 1) {
                        var dx: i32 = -1;
                        while (dx <= 1) : (dx += 1) {
                            const h = sph.SphSystem.hashCell(cx + dx, cy + dy, cz + dz);
                            var j_idx = sys.cell_head[h];
                            while (j_idx >= 0) {
                                const j: usize = @intCast(j_idx);
                                const diff = vp - sys.pos[j];
                                const r2 = diff[0] * diff[0] + diff[1] * diff[1] + diff[2] * diff[2];
                                if (r2 < splat_r2) {
                                    const q = 1.0 - r2 / splat_r2;
                                    cval += q * q * q * (sph.REST_DENSITY / sys.density[j]);
                                }
                                j_idx = sys.next_p[j];
                            }
                        }
                    }
                }
                field[(gz * GRID_N + gy) * GRID_N + gx] = cval;
            }
        }
    }
    return field;
}

fn fieldIdx(x: usize, y: usize, z: usize) usize {
    return (z * GRID_N + y) * GRID_N + x;
}

fn sampleGrad(field: []const f32, x: usize, y: usize, z: usize) sph.Vec4 {
    const xm = if (x > 0) x - 1 else 0;
    const xp = if (x + 1 < GRID_N) x + 1 else GRID_N - 1;
    const ym = if (y > 0) y - 1 else 0;
    const yp = if (y + 1 < GRID_N) y + 1 else GRID_N - 1;
    const zm = if (z > 0) z - 1 else 0;
    const zp = if (z + 1 < GRID_N) z + 1 else GRID_N - 1;
    return .{
        field[fieldIdx(xm, y, z)] - field[fieldIdx(xp, y, z)],
        field[fieldIdx(x, ym, z)] - field[fieldIdx(x, yp, z)],
        field[fieldIdx(x, y, zm)] - field[fieldIdx(x, y, zp)],
        0.0,
    };
}

fn makeDirectedEdgeKey(a: u32, b: u32) u64 {
    return (@as(u64, a) << 32) | @as(u64, b);
}

fn makeUndirectedEdgeKey(a: u32, b: u32) u64 {
    const lo = @min(a, b);
    const hi = @max(a, b);
    return (@as(u64, lo) << 32) | @as(u64, hi);
}

pub fn extractMesh(alloc: std.mem.Allocator, field: []const f32) !MeshStats {
    var verts = std.ArrayList(sph.Vec4).empty;
    var norms = std.ArrayList(sph.Vec4).empty;
    var indices = std.ArrayList(u32).empty;
    var edge_to_vert = std.AutoHashMap(u64, u32).init(alloc);

    const inv_gn: f32 = 1.0 / @as(f32, @floatFromInt(GRID_N - 1));

    for (0..GRID_N - 1) |gz| {
        for (0..GRID_N - 1) |gy| {
            for (0..GRID_N - 1) |gx| {
                var vals: [8]f32 = undefined;
                var mask: u8 = 0;
                inline for (0..8) |c| {
                    const cx = gx + mc.CORNERS[c][0];
                    const cy = gy + mc.CORNERS[c][1];
                    const cz = gz + mc.CORNERS[c][2];
                    const v = field[fieldIdx(cx, cy, cz)];
                    vals[c] = v;
                    if (v > ISO_LEVEL) {
                        mask |= (@as(u8, 1) << @intCast(c));
                    }
                }
                if (mask == 0 or mask == 255) continue;

                const em = mc.MC_TABLES.edge_table[mask];
                var edge_verts: [12]u32 = undefined;

                inline for (0..12) |ei| {
                    if ((em & (@as(u16, 1) << @intCast(ei))) != 0) {
                        const c0 = mc.EDGES[ei][0];
                        const c1 = mc.EDGES[ei][1];
                        const x0 = gx + mc.CORNERS[c0][0];
                        const y0 = gy + mc.CORNERS[c0][1];
                        const z0 = gz + mc.CORNERS[c0][2];
                        const x1 = gx + mc.CORNERS[c1][0];
                        const y1 = gy + mc.CORNERS[c1][1];
                        const z1 = gz + mc.CORNERS[c1][2];

                        const id0: u32 = @intCast(fieldIdx(x0, y0, z0));
                        const id1: u32 = @intCast(fieldIdx(x1, y1, z1));
                        const ekey = makeUndirectedEdgeKey(id0, id1);

                        if (edge_to_vert.get(ekey)) |existing| {
                            edge_verts[ei] = existing;
                        } else {
                            const v0 = vals[c0];
                            const v1 = vals[c1];
                            const denom = v1 - v0;
                            const mu = if (@abs(denom) > 1e-6) std.math.clamp((ISO_LEVEL - v0) / denom, 0.0, 1.0) else 0.5;

                            const p0: sph.Vec4 = .{ @as(f32, @floatFromInt(x0)) * inv_gn, @as(f32, @floatFromInt(y0)) * inv_gn, @as(f32, @floatFromInt(z0)) * inv_gn, 0.0 };
                            const p1: sph.Vec4 = .{ @as(f32, @floatFromInt(x1)) * inv_gn, @as(f32, @floatFromInt(y1)) * inv_gn, @as(f32, @floatFromInt(z1)) * inv_gn, 0.0 };
                            const pos = p0 + (p1 - p0) * @as(sph.Vec4, @splat(mu));

                            const g0 = sampleGrad(field, x0, y0, z0);
                            const g1 = sampleGrad(field, x1, y1, z1);
                            const g = g0 + (g1 - g0) * @as(sph.Vec4, @splat(mu));
                            const glen = v3len(g);
                            const nrm = if (glen > 1e-6) g / @as(sph.Vec4, @splat(glen)) else sph.Vec4{ 0.0, 1.0, 0.0, 0.0 };

                            const vid: u32 = @intCast(verts.items.len);
                            try verts.append(alloc, pos);
                            try norms.append(alloc, nrm);
                            try edge_to_vert.put(ekey, vid);
                            edge_verts[ei] = vid;
                        }
                    }
                }

                const row = mc.MC_TABLES.tri_table[mask];
                var ti: usize = 0;
                while (row[ti] >= 0) : (ti += 3) {
                    const vi0 = edge_verts[@intCast(row[ti])];
                    const vi1 = edge_verts[@intCast(row[ti + 1])];
                    const vi2 = edge_verts[@intCast(row[ti + 2])];
                    if (vi0 != vi1 and vi1 != vi2 and vi2 != vi0) {
                        try indices.append(alloc, vi0);
                        try indices.append(alloc, vi1);
                        try indices.append(alloc, vi2);
                    }
                }
            }
        }
    }

    // Verify watertightness via undirected edge degree == 2 (or even) and compute area/volume
    var edge_counts = std.AutoHashMap(u64, u32).init(alloc);
    var area: f32 = 0.0;
    var vol6: f32 = 0.0;

    var t: usize = 0;
    while (t + 2 < indices.items.len) : (t += 3) {
        const vi0 = indices.items[t];
        const vi1 = indices.items[t + 1];
        const vi2 = indices.items[t + 2];

        const p0 = verts.items[vi0];
        const p1 = verts.items[vi1];
        const p2 = verts.items[vi2];

        const cr = v3cross(p1 - p0, p2 - p0);
        area += 0.5 * v3len(cr);
        vol6 += v3dot(p0, v3cross(p1, p2));

        const pairs = [3][2]u32{ .{ vi0, vi1 }, .{ vi1, vi2 }, .{ vi2, vi0 } };
        for (pairs) |pr| {
            const uk = makeUndirectedEdgeKey(pr[0], pr[1]);
            const gop = try edge_counts.getOrPut(uk);
            if (!gop.found_existing) gop.value_ptr.* = 0;
            gop.value_ptr.* += 1;
        }
    }

    var boundary_edges: u32 = 0;
    var it = edge_counts.valueIterator();
    while (it.next()) |cnt| {
        if ((cnt.* & 1) != 0) boundary_edges += 1;
    }

    // Fold mesh geometry & topology into FNV-1a 64-bit hash
    var h: u64 = 14695981039346656037;
    for (verts.items, norms.items) |v, n| {
        const qx: i32 = @intFromFloat(v[0] * 10000.0);
        const qy: i32 = @intFromFloat(v[1] * 10000.0);
        const qz: i32 = @intFromFloat(v[2] * 10000.0);
        const qnx: i32 = @intFromFloat(n[0] * 1000.0);
        h = (h ^ @as(u64, @as(u32, @bitCast(qx)))) *% 1099511628211;
        h = (h ^ @as(u64, @as(u32, @bitCast(qy)))) *% 1099511628211;
        h = (h ^ @as(u64, @as(u32, @bitCast(qz)))) *% 1099511628211;
        h = (h ^ @as(u64, @as(u32, @bitCast(qnx)))) *% 1099511628211;
    }
    for (indices.items) |idx_val| {
        h = (h ^ @as(u64, idx_val)) *% 1099511628211;
    }

    return MeshStats{
        .vertex_count = @intCast(verts.items.len),
        .triangle_count = @intCast(indices.items.len / 3),
        .boundary_edges = boundary_edges,
        .surface_area = area,
        .signed_volume = @abs(vol6) / 6.0,
        .mesh_hash = h,
    };
}
