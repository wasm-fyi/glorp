const std = @import("std");
const octree_mod = @import("octree.zig");

pub const MAX_VERTICES: usize = 32768;
pub const MAX_TRIANGLES: usize = 65536;
pub const EDGE_HASH_CAP: usize = 65536; // power of 2
const EMPTY_EDGE: u64 = 0xFFFF_FFFF_FFFF_FFFF;

pub const Vertex = struct {
    pos: [3]f32,
};

pub const Triangle = struct {
    i0: u32,
    i1: u32,
    i2: u32,
};

pub const MeshStats = struct {
    vertex_count: usize,
    triangle_count: usize,
    active_cells: usize,
    surface_area: f32,
    signed_volume: f32,
    euler_characteristic: i64,
};

/// 6 Kuhn tetrahedra decomposing the unit cube [0,1]^3 along the main diagonal (0 -> 7).
/// Every shared cube face uses the same diagonal, guaranteeing a crack-free watertight mesh!
/// Corner bit numbering: bit0=x, bit1=y, bit2=z.
const KUHN_TETS: [6][4]u3 = .{
    .{ 0, 1, 3, 7 },
    .{ 0, 1, 5, 7 },
    .{ 0, 4, 5, 7 },
    .{ 0, 4, 6, 7 },
    .{ 0, 2, 6, 7 },
    .{ 0, 2, 3, 7 },
};

pub const MeshBuilder = struct {
    vertices: [MAX_VERTICES]Vertex,
    triangles: [MAX_TRIANGLES]Triangle,
    edge_keys: [EDGE_HASH_CAP]u64,
    edge_vals: [EDGE_HASH_CAP]u32,
    vertex_count: usize,
    triangle_count: usize,

    pub fn reset(self: *MeshBuilder) void {
        self.vertex_count = 0;
        self.triangle_count = 0;
        @memset(&self.edge_keys, EMPTY_EDGE);
    }

    inline fn cornerKey(cx: u32, cy: u32, cz: u32) u32 {
        return cx | (cy << 10) | (cz << 20);
    }

    inline fn makeEdgeKey(ka: u32, kb: u32) u64 {
        const lo: u64 = @min(ka, kb);
        const hi: u64 = @max(ka, kb);
        return (hi << 32) | lo;
    }

    fn getOrCreateEdgeVertex(
        self: *MeshBuilder,
        ka: u32,
        kb: u32,
        pa: [3]f32,
        pb: [3]f32,
        va: f32,
        vb: f32,
    ) ?u32 {
        const key = makeEdgeKey(ka, kb);
        var h = key ^ (key >> 33);
        h *%= 0xFF51_AFD7_ED55_8CCD;
        h ^= h >> 33;

        const mask: usize = EDGE_HASH_CAP - 1;
        var slot: usize = @intCast(h & mask);
        var probes: usize = 0;
        while (probes < EDGE_HASH_CAP) : (probes += 1) {
            const cur = self.edge_keys[slot];
            if (cur == key) {
                @branchHint(.likely);
                return self.edge_vals[slot];
            }
            if (cur == EMPTY_EDGE) {
                if (self.vertex_count >= MAX_VERTICES) return null;
                const denom = vb - va;
                const t = if (@abs(denom) > 1e-8) std.math.clamp(-va / denom, 0.0, 1.0) else 0.5;
                const idx: u32 = @intCast(self.vertex_count);
                self.vertices[idx] = .{
                    .pos = .{
                        pa[0] + t * (pb[0] - pa[0]),
                        pa[1] + t * (pb[1] - pa[1]),
                        pa[2] + t * (pb[2] - pa[2]),
                    },
                };
                self.vertex_count += 1;
                self.edge_keys[slot] = key;
                self.edge_vals[slot] = idx;
                return idx;
            }
            slot = (slot + 1) & mask;
        }
        return null;
    }

    fn emitOrientedTriangle(
        self: *MeshBuilder,
        v0: u32,
        v1: u32,
        v2: u32,
        grad_hint: [3]f32,
    ) void {
        if (v0 == v1 or v1 == v2 or v2 == v0) return;
        if (self.triangle_count >= MAX_TRIANGLES) return;
        const p0 = self.vertices[v0].pos;
        const p1 = self.vertices[v1].pos;
        const p2 = self.vertices[v2].pos;
        const e1 = [3]f32{ p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2] };
        const e2 = [3]f32{ p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2] };
        const n = [3]f32{
            e1[1] * e2[2] - e1[2] * e2[1],
            e1[2] * e2[0] - e1[0] * e2[2],
            e1[0] * e2[1] - e1[1] * e2[0],
        };
        // Indicator function is positive inside, negative outside => outward normal points along -grad(phi)
        const dot = n[0] * grad_hint[0] + n[1] * grad_hint[1] + n[2] * grad_hint[2];
        if (dot > 0.0) {
            self.triangles[self.triangle_count] = .{ .i0 = v0, .i1 = v2, .i2 = v1 };
        } else {
            self.triangles[self.triangle_count] = .{ .i0 = v0, .i1 = v1, .i2 = v2 };
        }
        self.triangle_count += 1;
    }

    /// Extract watertight iso-surface mesh from the solved adaptive octree at `iso_value`.
    pub fn extractIsoSurface(self: *MeshBuilder, tree: *const octree_mod.Octree, iso_value: f32) MeshStats {
        self.reset();
        const res_u: u32 = @intCast(octree_mod.FINEST_RES);
        const inv_res: f32 = 1.0 / @as(f32, @floatFromInt(res_u));

        const cnt = tree.level_counts[octree_mod.MAX_DEPTH];
        var active_cells: usize = 0;

        var ci: usize = 0;
        while (ci < cnt) : (ci += 1) {
            const cell = tree.level_lists[octree_mod.MAX_DEPTH][ci].?;
            const bx: u32 = cell.ix;
            const by: u32 = cell.iy;
            const bz: u32 = cell.iz;

            var c_pos: [8][3]f32 = undefined;
            var c_key: [8]u32 = undefined;
            var c_val: [8]f32 = undefined;
            var pos_cnt: u32 = 0;

            var k: u4 = 0;
            while (k < 8) : (k += 1) {
                const cx = bx + (k & 1);
                const cy = by + ((k >> 1) & 1);
                const cz = bz + ((k >> 2) & 1);
                const px = @as(f32, @floatFromInt(cx)) * inv_res;
                const py = @as(f32, @floatFromInt(cy)) * inv_res;
                const pz = @as(f32, @floatFromInt(cz)) * inv_res;
                c_pos[k] = .{ px, py, pz };
                c_key[k] = cornerKey(cx, cy, cz);
                const val = tree.evaluateIndicator(px, py, pz) - iso_value;
                c_val[k] = val;
                if (val >= 0.0) pos_cnt += 1;
            }

            // Skip cells completely inside or completely outside the iso-surface
            if (pos_cnt == 0 or pos_cnt == 8) {
                @branchHint(.likely);
                continue;
            }
            active_cells += 1;

            // Cell-level indicator gradient for consistent outward triangle winding
            const grad_x = (c_val[1] - c_val[0]) + (c_val[3] - c_val[2]) + (c_val[5] - c_val[4]) + (c_val[7] - c_val[6]);
            const grad_y = (c_val[2] - c_val[0]) + (c_val[3] - c_val[1]) + (c_val[6] - c_val[4]) + (c_val[7] - c_val[5]);
            const grad_z = (c_val[4] - c_val[0]) + (c_val[5] - c_val[1]) + (c_val[6] - c_val[2]) + (c_val[7] - c_val[3]);
            const grad = [3]f32{ grad_x, grad_y, grad_z };

            for (KUHN_TETS) |tet| {
                var ins: [4]u3 = undefined;
                var outs: [4]u3 = undefined;
                var n_in: usize = 0;
                var n_out: usize = 0;

                for (tet) |v_idx| {
                    if (c_val[v_idx] >= 0.0) {
                        ins[n_in] = v_idx;
                        n_in += 1;
                    } else {
                        outs[n_out] = v_idx;
                        n_out += 1;
                    }
                }

                if (n_in == 0 or n_out == 0) continue;

                if (n_in == 1) {
                    const a = ins[0];
                    const v0 = self.getOrCreateEdgeVertex(c_key[a], c_key[outs[0]], c_pos[a], c_pos[outs[0]], c_val[a], c_val[outs[0]]) orelse continue;
                    const v1 = self.getOrCreateEdgeVertex(c_key[a], c_key[outs[1]], c_pos[a], c_pos[outs[1]], c_val[a], c_val[outs[1]]) orelse continue;
                    const v2 = self.getOrCreateEdgeVertex(c_key[a], c_key[outs[2]], c_pos[a], c_pos[outs[2]], c_val[a], c_val[outs[2]]) orelse continue;
                    self.emitOrientedTriangle(v0, v1, v2, grad);
                } else if (n_out == 1) {
                    const a = outs[0];
                    const v0 = self.getOrCreateEdgeVertex(c_key[a], c_key[ins[0]], c_pos[a], c_pos[ins[0]], c_val[a], c_val[ins[0]]) orelse continue;
                    const v1 = self.getOrCreateEdgeVertex(c_key[a], c_key[ins[1]], c_pos[a], c_pos[ins[1]], c_val[a], c_val[ins[1]]) orelse continue;
                    const v2 = self.getOrCreateEdgeVertex(c_key[a], c_key[ins[2]], c_pos[a], c_pos[ins[2]], c_val[a], c_val[ins[2]]) orelse continue;
                    self.emitOrientedTriangle(v0, v1, v2, grad);
                } else {
                    // n_in == 2, n_out == 2 -> quad split into 2 triangles
                    const in0 = ins[0];
                    const in1 = ins[1];
                    const o0 = outs[0];
                    const o1 = outs[1];
                    const v00 = self.getOrCreateEdgeVertex(c_key[in0], c_key[o0], c_pos[in0], c_pos[o0], c_val[in0], c_val[o0]) orelse continue;
                    const v01 = self.getOrCreateEdgeVertex(c_key[in0], c_key[o1], c_pos[in0], c_pos[o1], c_val[in0], c_val[o1]) orelse continue;
                    const v10 = self.getOrCreateEdgeVertex(c_key[in1], c_key[o0], c_pos[in1], c_pos[o0], c_val[in1], c_val[o0]) orelse continue;
                    const v11 = self.getOrCreateEdgeVertex(c_key[in1], c_key[o1], c_pos[in1], c_pos[o1], c_val[in1], c_val[o1]) orelse continue;
                    self.emitOrientedTriangle(v00, v01, v11, grad);
                    self.emitOrientedTriangle(v00, v11, v10, grad);
                }
            }
        }

        // Compute total surface area and signed enclosed volume (6*V = sum v0 . (v1 x v2))
        var area_sum: f64 = 0.0;
        var vol6_sum: f64 = 0.0;
        var ti: usize = 0;
        while (ti < self.triangle_count) : (ti += 1) {
            const tri = self.triangles[ti];
            const p0 = self.vertices[tri.i0].pos;
            const p1 = self.vertices[tri.i1].pos;
            const p2 = self.vertices[tri.i2].pos;

            const e1 = [3]f64{ p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2] };
            const e2 = [3]f64{ p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2] };
            const cx = e1[1] * e2[2] - e1[2] * e2[1];
            const cy = e1[2] * e2[0] - e1[0] * e2[2];
            const cz = e1[0] * e2[1] - e1[1] * e2[0];
            area_sum += 0.5 * @sqrt(cx * cx + cy * cy + cz * cz);

            const c12x = @as(f64, p1[1]) * @as(f64, p2[2]) - @as(f64, p1[2]) * @as(f64, p2[1]);
            const c12y = @as(f64, p1[2]) * @as(f64, p2[0]) - @as(f64, p1[0]) * @as(f64, p2[2]);
            const c12z = @as(f64, p1[0]) * @as(f64, p2[1]) - @as(f64, p1[1]) * @as(f64, p2[0]);
            vol6_sum += @as(f64, p0[0]) * c12x + @as(f64, p0[1]) * c12y + @as(f64, p0[2]) * c12z;
        }

        // For closed manifold triangle mesh, E = 3*F/2, so chi = V - E + F = V - F/2
        const v_i: i64 = @intCast(self.vertex_count);
        const f_i: i64 = @intCast(self.triangle_count);
        const euler: i64 = v_i - @divTrunc(f_i, 2);

        return .{
            .vertex_count = self.vertex_count,
            .triangle_count = self.triangle_count,
            .active_cells = active_cells,
            .surface_area = @floatCast(area_sum),
            .signed_volume = @floatCast(vol6_sum / 6.0),
            .euler_characteristic = euler,
        };
    }
};
