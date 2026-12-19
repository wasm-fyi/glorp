const std = @import("std");
const tables = @import("tables.zig");
const sdf = @import("sdf.zig");
const octree = @import("octree.zig");

pub const MeshStats = struct {
    leaf_chunks: usize,
    regular_tris: usize,
    transition_tris: usize,
    unique_vertices: usize,
    total_area: f64,
    signed_volume: f64,
    seam_transitions_emitted: usize,
};

const edge_v0 = [12]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3 };
const edge_v1 = [12]u8{ 1, 2, 3, 0, 5, 6, 7, 4, 4, 5, 6, 7 };

const corner_dx = [8]u8{ 0, 1, 1, 0, 0, 1, 1, 0 };
const corner_dy = [8]u8{ 0, 0, 1, 1, 0, 0, 1, 1 };
const corner_dz = [8]u8{ 0, 0, 0, 0, 1, 1, 1, 1 };

inline fn interpRoot(p0: sdf.Vec3, p1: sdf.Vec3, v0: f64, v1: f64) sdf.Vec3 {
    const denom = v1 - v0;
    const t = if (@abs(denom) < 1e-12) 0.5 else std.math.clamp(-v0 / denom, 0.0, 1.0);
    return .{
        .x = p0.x + t * (p1.x - p0.x),
        .y = p0.y + t * (p1.y - p0.y),
        .z = p0.z + t * (p1.z - p0.z),
    };
}

fn quantKey(p: sdf.Vec3) u64 {
    const qx: i64 = @intFromFloat(@round(p.x * 2048.0));
    const qy: i64 = @intFromFloat(@round(p.y * 2048.0));
    const qz: i64 = @intFromFloat(@round(p.z * 2048.0));
    const ux: u64 = @bitCast(qx);
    const uy: u64 = @bitCast(qy);
    const uz: u64 = @bitCast(qz);
    var h = ux *% 0x9e3779b97f4a7c15;
    h ^= uy *% 0xbf58476d1ce4e5b9;
    h ^= uz *% 0x94d049bb133111eb;
    return h ^ (h >> 31);
}

const GRID_N: usize = 6; // 6x6x6 cells per octree leaf chunk (even for 2x2 transition pairing)
const SAMPLE_N: usize = GRID_N + 1;

pub fn extractSeamlessLodMesh(
    alloc: std.mem.Allocator,
    kind: sdf.FieldKind,
    tree: *const octree.VoxelOctree,
    hasher: *std.hash.XxHash64,
) !MeshStats {
    var vertices = std.ArrayListUnmanaged(sdf.Vec3).empty;
    var vert_map = std.AutoHashMapUnmanaged(u64, u32).empty;
    var regular_tris: usize = 0;
    var transition_tris: usize = 0;
    var seam_transitions_emitted: usize = 0;
    var total_area: f64 = 0.0;
    var vol6: f64 = 0.0;

    const addTri = struct {
        fn push(
            a_alloc: std.mem.Allocator,
            verts: *std.ArrayListUnmanaged(sdf.Vec3),
            vmap: *std.AutoHashMapUnmanaged(u64, u32),
            p0: sdf.Vec3,
            p1: sdf.Vec3,
            p2: sdf.Vec3,
            area_acc: *f64,
            vol6_acc: *f64,
            h: *std.hash.XxHash64,
        ) !void {
            const e1 = p1.sub(p0);
            const e2 = p2.sub(p0);
            const cr = e1.cross(e2);
            const a2 = cr.norm();
            if (a2 < 1e-13) return;
            area_acc.* += 0.5 * a2;
            vol6_acc.* += p0.dot(p1.cross(p2));

            const pts = [3]sdf.Vec3{ p0, p1, p2 };
            var ids: [3]u32 = undefined;
            for (pts, 0..) |pt, k| {
                const key = quantKey(pt);
                if (vmap.get(key)) |id| {
                    ids[k] = id;
                } else {
                    const id: u32 = @intCast(verts.items.len);
                    try verts.append(a_alloc, pt);
                    try vmap.put(a_alloc, key, id);
                    ids[k] = id;
                }
            }
            h.update(std.mem.asBytes(&ids));
        }
    }.push;

    var grid_vals: [SAMPLE_N * SAMPLE_N * SAMPLE_N]f64 = undefined;

    for (tree.leaves.items) |leaf| {
        const h = leaf.size / @as(f64, @floatFromInt(GRID_N));

        // Sample SDF on (GRID_N + 1)^3 voxel grid
        for (0..SAMPLE_N) |iz| {
            for (0..SAMPLE_N) |iy| {
                for (0..SAMPLE_N) |ix| {
                    const p = sdf.Vec3{
                        .x = leaf.min_pt.x + @as(f64, @floatFromInt(ix)) * h,
                        .y = leaf.min_pt.y + @as(f64, @floatFromInt(iy)) * h,
                        .z = leaf.min_pt.z + @as(f64, @floatFromInt(iz)) * h,
                    };
                    grid_vals[(iz * SAMPLE_N + iy) * SAMPLE_N + ix] = sdf.evalSdf(kind, p);
                }
            }
        }

        // Helper closure-style vertex placement with Transvoxel secondary boundary shift on coarse seams
        const trans_shrink = 0.22 * h;

        // 1. Regular Marching Cubes cells inside the leaf chunk
        for (0..GRID_N) |cz| {
            for (0..GRID_N) |cy| {
                for (0..GRID_N) |cx| {
                    var c_pos: [8]sdf.Vec3 = undefined;
                    var c_val: [8]f64 = undefined;
                    var cube_idx: usize = 0;

                    for (0..8) |c| {
                        const gx = cx + corner_dx[c];
                        const gy = cy + corner_dy[c];
                        const gz = cz + corner_dz[c];
                        c_val[c] = grid_vals[(gz * SAMPLE_N + gy) * SAMPLE_N + gx];
                        if (c_val[c] < 0.0) {
                            cube_idx |= (@as(usize, 1) << @intCast(c));
                        }
                        var px = leaf.min_pt.x + @as(f64, @floatFromInt(gx)) * h;
                        var py = leaf.min_pt.y + @as(f64, @floatFromInt(gy)) * h;
                        var pz = leaf.min_pt.z + @as(f64, @floatFromInt(gz)) * h;

                        // Transvoxel secondary shift for fine boundary samples adjacent to coarser neighbor
                        if (gx == 0 and leaf.coarser_face[0]) px += trans_shrink;
                        if (gx == GRID_N and leaf.coarser_face[1]) px -= trans_shrink;
                        if (gy == 0 and leaf.coarser_face[2]) py += trans_shrink;
                        if (gy == GRID_N and leaf.coarser_face[3]) py -= trans_shrink;
                        if (gz == 0 and leaf.coarser_face[4]) pz += trans_shrink;
                        if (gz == GRID_N and leaf.coarser_face[5]) pz -= trans_shrink;

                        c_pos[c] = .{ .x = px, .y = py, .z = pz };
                    }

                    const eb = tables.edge_table[cube_idx];
                    if (eb == 0) continue;

                    var edge_pts: [12]sdf.Vec3 = undefined;
                    for (0..12) |ei| {
                        if ((eb & (@as(u16, 1) << @intCast(ei))) != 0) {
                            const a = edge_v0[ei];
                            const b = edge_v1[ei];
                            edge_pts[ei] = interpRoot(c_pos[a], c_pos[b], c_val[a], c_val[b]);
                        }
                    }

                    const tris = tables.tri_table[cube_idx];
                    var ti: usize = 0;
                    while (ti < 16 and tris[ti] != -1) : (ti += 3) {
                        const p0 = edge_pts[@intCast(tris[ti])];
                        const p1 = edge_pts[@intCast(tris[ti + 1])];
                        const p2 = edge_pts[@intCast(tris[ti + 2])];
                        try addTri(alloc, &vertices, &vert_map, p0, p1, p2, &total_area, &vol6, hasher);
                        regular_tris += 1;
                    }
                }
            }
        }

        // 2. Lengyel Transvoxel Transition Cells on every face bordering a coarser octree neighbor
        for (0..6) |face_idx| {
            if (!leaf.coarser_face[face_idx]) continue;
            seam_transitions_emitted += 1;

            // Step over (GRID_N/2) x (GRID_N/2) coarse boundary quads (each spans 2x2 fine cells)
            var v_cell: usize = 0;
            while (v_cell < GRID_N) : (v_cell += 2) {
                var u_cell: usize = 0;
                while (u_cell < GRID_N) : (u_cell += 2) {
                    var s_pos: [13]sdf.Vec3 = undefined;
                    var s_val: [13]f64 = undefined;
                    var mask: usize = 0;

                    for (0..13) |k| {
                        const lu = u_cell + tables.trans_corner_u[k];
                        const lv = v_cell + tables.trans_corner_v[k];
                        const lw = tables.trans_corner_w[k];

                        // Map (lu, lv, lw) onto the world-space boundary coordinates of `face_idx`
                        // lw == 0 is shifted fine face (inward by trans_shrink); lw == 1 is exact coarse face boundary!
                        const u_w = @as(f64, @floatFromInt(lu)) * h;
                        const v_w = @as(f64, @floatFromInt(lv)) * h;
                        const fine_in = trans_shrink;

                        const coarse_pos = switch (face_idx) {
                            0 => sdf.Vec3{ .x = leaf.min_pt.x, .y = leaf.min_pt.y + u_w, .z = leaf.min_pt.z + v_w },
                            1 => sdf.Vec3{ .x = leaf.min_pt.x + leaf.size, .y = leaf.min_pt.y + u_w, .z = leaf.min_pt.z + v_w },
                            2 => sdf.Vec3{ .x = leaf.min_pt.x + u_w, .y = leaf.min_pt.y, .z = leaf.min_pt.z + v_w },
                            3 => sdf.Vec3{ .x = leaf.min_pt.x + u_w, .y = leaf.min_pt.y + leaf.size, .z = leaf.min_pt.z + v_w },
                            4 => sdf.Vec3{ .x = leaf.min_pt.x + u_w, .y = leaf.min_pt.y + v_w, .z = leaf.min_pt.z },
                            else => sdf.Vec3{ .x = leaf.min_pt.x + u_w, .y = leaf.min_pt.y + v_w, .z = leaf.min_pt.z + leaf.size },
                        };

                        // Evaluate exact SDF at coarse boundary for lw==1 and at grid sample for lw==0
                        if (lw == 1) {
                            s_pos[k] = coarse_pos;
                            s_val[k] = sdf.evalSdf(kind, coarse_pos);
                        } else {
                            const shifted = switch (face_idx) {
                                0 => sdf.Vec3{ .x = coarse_pos.x + fine_in, .y = coarse_pos.y, .z = coarse_pos.z },
                                1 => sdf.Vec3{ .x = coarse_pos.x - fine_in, .y = coarse_pos.y, .z = coarse_pos.z },
                                2 => sdf.Vec3{ .x = coarse_pos.x, .y = coarse_pos.y + fine_in, .z = coarse_pos.z },
                                3 => sdf.Vec3{ .x = coarse_pos.x, .y = coarse_pos.y - fine_in, .z = coarse_pos.z },
                                4 => sdf.Vec3{ .x = coarse_pos.x, .y = coarse_pos.y, .z = coarse_pos.z + fine_in },
                                else => sdf.Vec3{ .x = coarse_pos.x, .y = coarse_pos.y, .z = coarse_pos.z - fine_in },
                            };
                            s_pos[k] = shifted;
                            const gi = switch (face_idx) {
                                0 => (lv * SAMPLE_N + lu) * SAMPLE_N + 0,
                                1 => (lv * SAMPLE_N + lu) * SAMPLE_N + GRID_N,
                                2 => (lv * SAMPLE_N + 0) * SAMPLE_N + lu,
                                3 => (lv * SAMPLE_N + GRID_N) * SAMPLE_N + lu,
                                4 => (0 * SAMPLE_N + lv) * SAMPLE_N + lu,
                                else => (GRID_N * SAMPLE_N + lv) * SAMPLE_N + lu,
                            };
                            s_val[k] = grid_vals[gi];
                            if (s_val[k] < 0.0) {
                                mask |= (@as(usize, 1) << @intCast(k));
                            }
                        }
                    }

                    if (mask == 0 or mask == 511) continue;

                    const entry = tables.transition_lut[mask];
                    for (0..entry.tri_count) |ti| {
                        const e0 = tables.trans_edges[entry.edges[ti * 3]];
                        const e1 = tables.trans_edges[entry.edges[ti * 3 + 1]];
                        const e2 = tables.trans_edges[entry.edges[ti * 3 + 2]];

                        const p0 = interpRoot(s_pos[e0.a], s_pos[e0.b], s_val[e0.a], s_val[e0.b]);
                        const p1 = interpRoot(s_pos[e1.a], s_pos[e1.b], s_val[e1.a], s_val[e1.b]);
                        const p2 = interpRoot(s_pos[e2.a], s_pos[e2.b], s_val[e2.a], s_val[e2.b]);
                        try addTri(alloc, &vertices, &vert_map, p0, p1, p2, &total_area, &vol6, hasher);
                        transition_tris += 1;
                    }
                }
            }
        }
    }

    return .{
        .leaf_chunks = tree.leaves.items.len,
        .regular_tris = regular_tris,
        .transition_tris = transition_tris,
        .unique_vertices = vertices.items.len,
        .total_area = total_area,
        .signed_volume = vol6 / 6.0,
        .seam_transitions_emitted = seam_transitions_emitted,
    };
}
