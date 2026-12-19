const std = @import("std");
const sdf = @import("sdf.zig");
const qef = @import("qef.zig");

pub extern "hermite_mem" fn hermite_mem_reset() void;
pub extern "hermite_mem" fn hermite_store_sample(slot: u64, px: f32, py: f32, pz: f32, nx: f32, ny: f32, nz: f32) void;
pub extern "hermite_mem" fn hermite_accum_qef(start_slot: u64, count: u64, out_ptr: [*]qef.QefData) void;

pub const NodeKind = enum(u8) {
    empty,
    internal,
    leaf,
};

pub const OctreeNode = struct {
    kind: NodeKind,
    min_pt: sdf.Vec3,
    size: f32,
    corners: u8, // 8-bit sign mask (1 = inside sdf <= 0)
    qef_data: qef.QefData,
    vert_pos: sdf.Vec3,
    qef_error: f32,
    vert_idx: u32,
    children: [8]?*OctreeNode,
};

pub const EDGE_PAIRS = [12][2]u8{
    .{ 0, 1 }, .{ 2, 3 }, .{ 4, 5 }, .{ 6, 7 }, // X edges
    .{ 0, 2 }, .{ 1, 3 }, .{ 4, 6 }, .{ 5, 7 }, // Y edges
    .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 }, // Z edges
};

pub const OctreeBuilder = struct {
    alloc: std.mem.Allocator,
    hermite_cursor: u64,
    leaf_count: u32,
    internal_count: u32,
    collapsed_count: u32,

    pub fn init(alloc: std.mem.Allocator) OctreeBuilder {
        hermite_mem_reset();
        return .{
            .alloc = alloc,
            .hermite_cursor = 0,
            .leaf_count = 0,
            .internal_count = 0,
            .collapsed_count = 0,
        };
    }

    pub fn build(self: *OctreeBuilder, min_pt: sdf.Vec3, size: f32, max_depth: u32) !?*OctreeNode {
        return self.buildNode(min_pt, size, max_depth);
    }

    fn buildNode(self: *OctreeBuilder, min_pt: sdf.Vec3, size: f32, depth: u32) !?*OctreeNode {
        // Lipschitz conservative pruning: if |sdf(center)| > sqrt(3)/2 * size * 1.15, no surface inside
        const half = size * 0.5;
        const center = sdf.Vec3{ .x = min_pt.x + half, .y = min_pt.y + half, .z = min_pt.z + half };
        const fc = sdf.evalSdf(center);
        const bound = half * 1.85;
        if (@abs(fc) > bound and depth > 1) {
            return null;
        }

        if (depth == 0) {
            var corner_vals: [8]f32 = undefined;
            var mask: u8 = 0;
            for (0..8) |ci| {
                const ox: f32 = if ((ci & 1) != 0) size else 0.0;
                const oy: f32 = if ((ci & 2) != 0) size else 0.0;
                const oz: f32 = if ((ci & 4) != 0) size else 0.0;
                const p = sdf.Vec3{ .x = min_pt.x + ox, .y = min_pt.y + oy, .z = min_pt.z + oz };
                const val = sdf.evalSdf(p);
                corner_vals[ci] = val;
                if (val <= 0.0) mask |= @as(u8, 1) << @intCast(ci);
            }
            if (mask == 0 or mask == 0xFF) return null;

            const start_slot = self.hermite_cursor;
            var sample_cnt: u64 = 0;
            for (EDGE_PAIRS) |ep| {
                const a = ep[0];
                const b = ep[1];
                const in_a = (mask & (@as(u8, 1) << @intCast(a))) != 0;
                const in_b = (mask & (@as(u8, 1) << @intCast(b))) != 0;
                if (in_a == in_b) continue;

                const pa = sdf.Vec3{
                    .x = min_pt.x + (if ((a & 1) != 0) size else 0.0),
                    .y = min_pt.y + (if ((a & 2) != 0) size else 0.0),
                    .z = min_pt.z + (if ((a & 4) != 0) size else 0.0),
                };
                const pb = sdf.Vec3{
                    .x = min_pt.x + (if ((b & 1) != 0) size else 0.0),
                    .y = min_pt.y + (if ((b & 2) != 0) size else 0.0),
                    .z = min_pt.z + (if ((b & 4) != 0) size else 0.0),
                };
                const cross = sdf.findCrossing(pa, corner_vals[a], pb, corner_vals[b]);
                const nrm = sdf.evalNormal(cross);
                hermite_store_sample(self.hermite_cursor, cross.x, cross.y, cross.z, nrm.x, nrm.y, nrm.z);
                self.hermite_cursor += 1;
                sample_cnt += 1;
            }

            var qdata = qef.QefData.initZero();
            hermite_accum_qef(start_slot, sample_cnt, @ptrCast(&qdata));
            qdata.count = @intCast(sample_cnt);

            const max_pt = sdf.Vec3{ .x = min_pt.x + size, .y = min_pt.y + size, .z = min_pt.z + size };
            const solved = qdata.solve(min_pt, max_pt);

            const node = try self.alloc.create(OctreeNode);
            node.* = .{
                .kind = .leaf,
                .min_pt = min_pt,
                .size = size,
                .corners = mask,
                .qef_data = qdata,
                .vert_pos = solved.pos,
                .qef_error = solved.err,
                .vert_idx = 0,
                .children = .{ null, null, null, null, null, null, null, null },
            };
            self.leaf_count += 1;
            return node;
        }

        var children: [8]?*OctreeNode = .{ null, null, null, null, null, null, null, null };
        var any_child = false;
        for (0..8) |ci| {
            const ox: f32 = if ((ci & 1) != 0) half else 0.0;
            const oy: f32 = if ((ci & 2) != 0) half else 0.0;
            const oz: f32 = if ((ci & 4) != 0) half else 0.0;
            children[ci] = try self.buildNode(
                .{ .x = min_pt.x + ox, .y = min_pt.y + oy, .z = min_pt.z + oz },
                half,
                depth - 1,
            );
            if (children[ci] != null) any_child = true;
        }
        if (!any_child) return null;

        const node = try self.alloc.create(OctreeNode);
        node.* = .{
            .kind = .internal,
            .min_pt = min_pt,
            .size = size,
            .corners = 0,
            .qef_data = qef.QefData.initZero(),
            .vert_pos = center,
            .qef_error = 0.0,
            .vert_idx = 0,
            .children = children,
        };
        self.internal_count += 1;
        return node;
    }

    /// Ju-Losasso bottom-up QEF simplification: collapses 8-child internal nodes
    /// into a single pseudo-leaf when all children are leaves/empty and QEF residual <= threshold.
    pub fn simplify(self: *OctreeBuilder, maybe_node: ?*OctreeNode, threshold: f32) ?*OctreeNode {
        const node = maybe_node orelse return null;
        if (node.kind != .internal) return node;

        var all_leaves = true;
        var merged_qef = qef.QefData.initZero();
        var signs: [8]i8 = .{ -1, -1, -1, -1, -1, -1, -1, -1 };

        for (0..8) |ci| {
            node.children[ci] = self.simplify(node.children[ci], threshold);
            if (node.children[ci]) |ch| {
                if (ch.kind != .leaf) {
                    all_leaves = false;
                } else {
                    merged_qef.merge(ch.qef_data);
                    signs[ci] = @intCast((ch.corners >> @intCast(ci)) & 1);
                }
            }
        }

        if (!all_leaves or merged_qef.count == 0) return node;

        // Check corner sign consistency among populated children
        var mask: u8 = 0;
        var mid_sign: i8 = -1;
        for (0..8) |ci| {
            if (node.children[ci]) |ch| {
                const c_bit = (ch.corners >> @intCast(ci)) & 1;
                if (c_bit != 0) mask |= @as(u8, 1) << @intCast(ci);
                const opp_bit: i8 = @intCast((ch.corners >> @intCast(7 - ci)) & 1);
                if (mid_sign == -1) {
                    mid_sign = opp_bit;
                } else if (mid_sign != opp_bit) {
                    return node; // interior topology change prevents clean collapse
                }
            } else if (mid_sign != -1) {
                if (mid_sign != 0) mask |= @as(u8, 1) << @intCast(ci);
            }
        }

        const max_pt = sdf.Vec3{
            .x = node.min_pt.x + node.size,
            .y = node.min_pt.y + node.size,
            .z = node.min_pt.z + node.size,
        };
        const solved = merged_qef.solve(node.min_pt, max_pt);
        if (solved.err <= threshold) {
            node.kind = .leaf;
            node.corners = mask;
            node.qef_data = merged_qef;
            node.vert_pos = solved.pos;
            node.qef_error = solved.err;
            node.children = .{ null, null, null, null, null, null, null, null };
            self.collapsed_count += 1;
        }
        return node;
    }
};
