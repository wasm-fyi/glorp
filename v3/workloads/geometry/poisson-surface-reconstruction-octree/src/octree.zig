const std = @import("std");
const bspline = @import("bspline.zig");
const cloud = @import("point_cloud.zig");

pub const MAX_DEPTH: usize = 5; // 32^3 finest virtual resolution
pub const FINEST_RES: usize = 1 << MAX_DEPTH; // 32
pub const MAX_NODES: usize = 32768;

/// Memory64 adaptive octree node with 64-bit parent/child/27-neighbor pointers
/// for Kazhdan-Hoppe Screened Poisson Surface Reconstruction.
pub const OctNode = struct {
    parent: ?*OctNode,
    children: [8]?*OctNode,
    neighbors: [27]?*OctNode,
    vec_field: [3]f32,
    rhs: f32,
    screen_weight: f32,
    solution: f32,
    residual: f32,
    depth: u8,
    child_idx: u8,
    ix: u16,
    iy: u16,
    iz: u16,
    node_id: u32,
};

pub const Octree = struct {
    nodes: [MAX_NODES]OctNode,
    used: usize,
    root: *OctNode,
    level_lists: [MAX_DEPTH + 1][MAX_NODES]?*OctNode,
    level_counts: [MAX_DEPTH + 1]usize,

    pub fn reset(self: *Octree) void {
        self.used = 0;
        @memset(&self.level_counts, 0);
        self.root = self.allocNode(null, 0, 0, 0, 0, 0).?;
    }

    fn allocNode(
        self: *Octree,
        parent: ?*OctNode,
        depth: u8,
        child_idx: u8,
        ix: u16,
        iy: u16,
        iz: u16,
    ) ?*OctNode {
        if (self.used >= MAX_NODES) {
            @branchHint(.unlikely);
            return null;
        }
        const id: u32 = @intCast(self.used);
        const node = &self.nodes[self.used];
        self.used += 1;
        node.* = .{
            .parent = parent,
            .children = @splat(null),
            .neighbors = @splat(null),
            .vec_field = .{ 0.0, 0.0, 0.0 },
            .rhs = 0.0,
            .screen_weight = 0.0,
            .solution = 0.0,
            .residual = 0.0,
            .depth = depth,
            .child_idx = child_idx,
            .ix = ix,
            .iy = iy,
            .iz = iz,
            .node_id = id,
        };
        const lc = self.level_counts[depth];
        self.level_lists[depth][lc] = node;
        self.level_counts[depth] = lc + 1;
        return node;
    }

    /// Ensure the path to grid coordinate (gx, gy, gz) at `target_depth` exists (creating full 8-child blocks
    /// whenever an internal node is subdivided so sibling & multigrid prolongation stencils are complete).
    pub fn ensureCell(self: *Octree, gx: i32, gy: i32, gz: i32, target_depth: usize) ?*OctNode {
        const res: i32 = @as(i32, 1) << @intCast(target_depth);
        if (gx < 0 or gy < 0 or gz < 0 or gx >= res or gy >= res or gz >= res) {
            @branchHint(.unlikely);
            return null;
        }
        var cur = self.root;
        var d: usize = 0;
        while (d < target_depth) : (d += 1) {
            const shift: u5 = @intCast(target_depth - 1 - d);
            const bx: u3 = @intCast((gx >> shift) & 1);
            const by: u3 = @intCast((gy >> shift) & 1);
            const bz: u3 = @intCast((gz >> shift) & 1);
            const c_idx: usize = @as(usize, bx) | (@as(usize, by) << 1) | (@as(usize, bz) << 2);

            if (cur.children[0] == null) {
                // Subdivide into full 8 children for balanced multigrid prolongation
                var ci: usize = 0;
                while (ci < 8) : (ci += 1) {
                    const cx: u16 = cur.ix * 2 + @as(u16, @intCast(ci & 1));
                    const cy: u16 = cur.iy * 2 + @as(u16, @intCast((ci >> 1) & 1));
                    const cz: u16 = cur.iz * 2 + @as(u16, @intCast((ci >> 2) & 1));
                    cur.children[ci] = self.allocNode(cur, @intCast(d + 1), @intCast(ci), cx, cy, cz) orelse return null;
                }
            }
            cur = cur.children[c_idx].?;
        }
        return cur;
    }

    /// Lookup existing node at (gx, gy, gz) at `depth`, or null if outside domain / unrefined.
    pub fn findCell(self: *const Octree, gx: i32, gy: i32, gz: i32, depth: usize) ?*OctNode {
        const res: i32 = @as(i32, 1) << @intCast(depth);
        if (gx < 0 or gy < 0 or gz < 0 or gx >= res or gy >= res or gz >= res) {
            @branchHint(.unlikely);
            return null;
        }
        var cur: *OctNode = self.root;
        var d: usize = 0;
        while (d < depth) : (d += 1) {
            const shift: u5 = @intCast(depth - 1 - d);
            const bx: usize = @intCast((gx >> shift) & 1);
            const by: usize = @intCast((gy >> shift) & 1);
            const bz: usize = @intCast((gz >> shift) & 1);
            const c_idx = bx | (by << 1) | (bz << 2);
            cur = cur.children[c_idx] orelse return null;
        }
        return cur;
    }

    /// Build adaptive octree around oriented point cloud:
    ///  1. Uniformly refine coarse depths 0..3 (8^3 = 512 coarse cells covering global domain)
    ///  2. Adaptively refine 1-ring neighborhood around every point sample down to MAX_DEPTH = 5 (32^3)
    ///  3. Populate exact 27-neighbor pointers at every depth via parent-neighbor propagation.
    pub fn buildAdaptive(self: *Octree, samples: []const cloud.OrientedSample) bool {
        self.reset();

        // 1. Uniform coarse skeleton up to depth 3 so global Laplace harmonic falloff is resolved everywhere
        const coarse_depth: usize = 3;
        const coarse_res: i32 = 1 << coarse_depth;
        var cz: i32 = 0;
        while (cz < coarse_res) : (cz += 1) {
            var cy: i32 = 0;
            while (cy < coarse_res) : (cy += 1) {
                var cx: i32 = 0;
                while (cx < coarse_res) : (cx += 1) {
                    if (self.ensureCell(cx, cy, cz, coarse_depth) == null) return false;
                }
            }
        }

        // 2. Adaptive surface refinement down to MAX_DEPTH = 5 with 1-cell halo for B-spline support
        const f_res: f32 = @floatFromInt(FINEST_RES);
        for (samples) |s| {
            const gx: i32 = @intFromFloat(std.math.clamp(s.pos[0] * f_res, 0.0, f_res - 1.0));
            const gy: i32 = @intFromFloat(std.math.clamp(s.pos[1] * f_res, 0.0, f_res - 1.0));
            const gz: i32 = @intFromFloat(std.math.clamp(s.pos[2] * f_res, 0.0, f_res - 1.0));

            var dz: i32 = -1;
            while (dz <= 1) : (dz += 1) {
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        const nx = gx + dx;
                        const ny = gy + dy;
                        const nz = gz + dz;
                        if (nx >= 0 and ny >= 0 and nz >= 0 and
                            nx < @as(i32, FINEST_RES) and ny < @as(i32, FINEST_RES) and nz < @as(i32, FINEST_RES))
                        {
                            if (self.ensureCell(nx, ny, nz, MAX_DEPTH) == null) return false;
                        }
                    }
                }
            }
        }

        // 3. Populate 27-neighbor pointers level by level (Kazhdan parent-neighbor lookup)
        self.root.neighbors[13] = self.root;
        var d: usize = 1;
        while (d <= MAX_DEPTH) : (d += 1) {
            const cnt = self.level_counts[d];
            var i: usize = 0;
            while (i < cnt) : (i += 1) {
                const node = self.level_lists[d][i].?;
                const p = node.parent.?;
                const lx: i32 = @intCast(node.child_idx & 1);
                const ly: i32 = @intCast((node.child_idx >> 1) & 1);
                const lz: i32 = @intCast((node.child_idx >> 2) & 1);

                var dz: i32 = -1;
                while (dz <= 1) : (dz += 1) {
                    const sum_z = lz + dz;
                    const pz_off: i32 = if (sum_z < 0) 0 else if (sum_z > 1) 2 else 1;
                    const cz_bit: usize = @intCast(sum_z & 1);

                    var dy: i32 = -1;
                    while (dy <= 1) : (dy += 1) {
                        const sum_y = ly + dy;
                        const py_off: i32 = if (sum_y < 0) 0 else if (sum_y > 1) 2 else 1;
                        const cy_bit: usize = @intCast(sum_y & 1);

                        var dx: i32 = -1;
                        while (dx <= 1) : (dx += 1) {
                            const sum_x = lx + dx;
                            const px_off: i32 = if (sum_x < 0) 0 else if (sum_x > 1) 2 else 1;
                            const cx_bit: usize = @intCast(sum_x & 1);

                            const p_nidx: usize = @intCast(pz_off * 9 + py_off * 3 + px_off);
                            const c_nidx: usize = @intCast((dz + 1) * 9 + (dy + 1) * 3 + (dx + 1));
                            if (p.neighbors[p_nidx]) |p_nbr| {
                                const child_slot = cx_bit | (cy_bit << 1) | (cz_bit << 2);
                                node.neighbors[c_nidx] = p_nbr.children[child_slot];
                            } else {
                                node.neighbors[c_nidx] = null;
                            }
                        }
                    }
                }
            }
        }
        return true;
    }

    /// Splat oriented normals and Kazhdan-Hoppe screening weights into quadratic B-spline basis
    /// at finest depth, then restrict down to coarser depths and assemble Galerkin divergence RHS.
    pub fn splatAndAssemble(self: *Octree, samples: []const cloud.OrientedSample, screen_alpha: f32) void {
        // Splat onto finest depth MAX_DEPTH using 3x3x3 B_2 weights
        const f_res: f32 = @floatFromInt(FINEST_RES);
        for (samples) |s| {
            const gx_f = s.pos[0] * f_res - 0.5;
            const gy_f = s.pos[1] * f_res - 0.5;
            const gz_f = s.pos[2] * f_res - 0.5;

            const ix: i32 = @intFromFloat(@round(gx_f));
            const iy: i32 = @intFromFloat(@round(gy_f));
            const iz: i32 = @intFromFloat(@round(gz_f));

            const center = self.findCell(ix, iy, iz, MAX_DEPTH) orelse continue;

            const fx = gx_f - @as(f32, @floatFromInt(ix));
            const fy = gy_f - @as(f32, @floatFromInt(iy));
            const fz = gz_f - @as(f32, @floatFromInt(iz));

            const wx: [3]f32 = .{ bspline.evalB2(fx + 1.0), bspline.evalB2(fx), bspline.evalB2(fx - 1.0) };
            const wy: [3]f32 = .{ bspline.evalB2(fy + 1.0), bspline.evalB2(fy), bspline.evalB2(fy - 1.0) };
            const wz: [3]f32 = .{ bspline.evalB2(fz + 1.0), bspline.evalB2(fz), bspline.evalB2(fz - 1.0) };

            // Normalize weights across existing neighbors
            var dz: usize = 0;
            while (dz < 3) : (dz += 1) {
                var dy: usize = 0;
                while (dy < 3) : (dy += 1) {
                    const wyz = wy[dy] * wz[dz];
                    var dx: usize = 0;
                    while (dx < 3) : (dx += 1) {
                        const n_idx = dz * 9 + dy * 3 + dx;
                        if (center.neighbors[n_idx]) |nbr| {
                            @branchHint(.likely);
                            const w = wx[dx] * wyz;
                            const wn = w * s.weight;
                            nbr.vec_field[0] += s.normal[0] * wn;
                            nbr.vec_field[1] += s.normal[1] * wn;
                            nbr.vec_field[2] += s.normal[2] * wn;
                            nbr.screen_weight += screen_alpha * s.weight * w * w;
                        }
                    }
                }
            }
        }

        // Restrict vector field and screening weights upward from MAX_DEPTH down to depth 1
        var d: usize = MAX_DEPTH;
        while (d > 1) : (d -= 1) {
            const cnt = self.level_counts[d];
            var i: usize = 0;
            while (i < cnt) : (i += 1) {
                const node = self.level_lists[d][i].?;
                const p = node.parent.?;
                // Scale factor 1/4 for 3D vector field restriction across one octree level
                p.vec_field[0] += node.vec_field[0] * 0.25;
                p.vec_field[1] += node.vec_field[1] * 0.25;
                p.vec_field[2] += node.vec_field[2] * 0.25;
                p.screen_weight += node.screen_weight * 0.25;
            }
        }

        // Assemble Galerkin divergence RHS b_o = sum_{o' in N_27(o)} V_{o'} . <grad F_o, F_{o'}>
        // Scaled by 2^d to match the 3D Laplacian scaling.
        var depth: usize = 1;
        while (depth <= MAX_DEPTH) : (depth += 1) {
            const h_scale: f32 = @floatFromInt(@as(u32, 1) << @intCast(depth));
            const cnt = self.level_counts[depth];
            var i: usize = 0;
            while (i < cnt) : (i += 1) {
                const node = self.level_lists[depth][i].?;
                var div_sum: f32 = 0.0;
                var n_idx: usize = 0;
                while (n_idx < 27) : (n_idx += 1) {
                    if (node.neighbors[n_idx]) |nbr| {
                        @branchHint(.likely);
                        // Negative sign matches inward-positive indicator field with outward normals:
                        // grad(chi) ≈ -V => -Delta(chi) = div(V) => <grad chi, grad F_o> = -<V, grad F_o>
                        div_sum -= nbr.vec_field[0] * bspline.DIV_27[0][n_idx] +
                            nbr.vec_field[1] * bspline.DIV_27[1][n_idx] +
                            nbr.vec_field[2] * bspline.DIV_27[2][n_idx];
                    }
                }
                node.rhs = div_sum * h_scale;
            }
        }
    }

    /// Evaluate continuous indicator function chi(x, y, z) at finest available depth using
    /// 3D quadratic B-spline interpolation over the 27-neighbor support.
    pub fn evaluateIndicator(self: *const Octree, px: f32, py: f32, pz: f32) f32 {
        // Walk from finest depth down to coarse depth until we find a populated cell
        var depth: usize = MAX_DEPTH;
        while (true) {
            const f_res: f32 = @floatFromInt(@as(u32, 1) << @intCast(depth));
            const gx_f = px * f_res - 0.5;
            const gy_f = py * f_res - 0.5;
            const gz_f = pz * f_res - 0.5;
            const ix: i32 = @intFromFloat(@round(gx_f));
            const iy: i32 = @intFromFloat(@round(gy_f));
            const iz: i32 = @intFromFloat(@round(gz_f));

            if (self.findCell(ix, iy, iz, depth)) |center| {
                const fx = gx_f - @as(f32, @floatFromInt(ix));
                const fy = gy_f - @as(f32, @floatFromInt(iy));
                const fz = gz_f - @as(f32, @floatFromInt(iz));

                const wx = [3]f32{ bspline.evalB2(fx + 1.0), bspline.evalB2(fx), bspline.evalB2(fx - 1.0) };
                const wy = [3]f32{ bspline.evalB2(fy + 1.0), bspline.evalB2(fy), bspline.evalB2(fy - 1.0) };
                const wz = [3]f32{ bspline.evalB2(fz + 1.0), bspline.evalB2(fz), bspline.evalB2(fz - 1.0) };

                var val: f32 = 0.0;
                var w_sum: f32 = 0.0;
                var dz: usize = 0;
                while (dz < 3) : (dz += 1) {
                    var dy: usize = 0;
                    while (dy < 3) : (dy += 1) {
                        const wyz = wy[dy] * wz[dz];
                        var dx: usize = 0;
                        while (dx < 3) : (dx += 1) {
                            const n_idx = dz * 9 + dy * 3 + dx;
                            if (center.neighbors[n_idx]) |nbr| {
                                const w = wx[dx] * wyz;
                                val += nbr.solution * w;
                                w_sum += w;
                            }
                        }
                    }
                }
                if (w_sum > 1e-6) return val / w_sum;
                return center.solution;
            }
            if (depth <= 1) return 0.0;
            depth -= 1;
        }
    }
};
