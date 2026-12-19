const std = @import("std");
const morton = @import("morton.zig");

pub const MAX_SVO_NODES: usize = 262144;

/// Laine-Karras Sparse Voxel Octree node stored in 64-bit memory64 address space.
/// Uses explicit 64-bit pointer `first_child` to a contiguous block of `popcount(valid_mask)` children.
pub const SvoNode = struct {
    first_child: ?[*]SvoNode,
    voxel_count: u32,
    oct_normal: u16,
    contour: u8,
    valid_mask: u8,
    leaf_mask: u8,
    material: u8,
    level: u8,
    child_count: u8,
};

pub const SvoBuildResult = struct {
    root: *SvoNode,
    node_count: usize,
    leaf_count: usize,
    internal_count: usize,
    far_pointer_blocks: usize,
    level_counts: [morton.MAX_DEPTH + 1]u32,
};

const PendingSlot = struct {
    has_child: [8]bool,
    children: [8]SvoNode,
    norm_sum: @Vector(4, f32),
    dominant_mat: [8]u8,
    voxel_sum: u32,
    contour_acc: u32,
    count: u8,
};

pub const SvoPool = struct {
    nodes: [MAX_SVO_NODES]SvoNode,
    used: usize,
    level_counts: [morton.MAX_DEPTH + 1]u32,
    far_pointer_blocks: usize,

    pub fn reset(self: *SvoPool) void {
        self.used = 0;
        self.far_pointer_blocks = 0;
        @memset(&self.level_counts, 0);
    }

    fn allocBlock(self: *SvoPool, n: usize) ?[*]SvoNode {
        if (self.used + n > MAX_SVO_NODES) return null;
        const base = &self.nodes[self.used];
        // Track Laine-Karras 32 KiB page crossings that require far pointers in 15-bit relative encoding
        const prev_page = self.used >> 11;
        self.used += n;
        const next_page = self.used >> 11;
        if (next_page != prev_page) {
            self.far_pointer_blocks += 1;
        }
        return @ptrCast(base);
    }

    /// Build a Laine-Karras SVO recursively over a sorted Morton range `[start, end)`.
    fn buildRange(
        self: *SvoPool,
        voxels: []const morton.VoxelInput,
        start: usize,
        end: usize,
        level: u5,
    ) ?SvoNode {
        if (start >= end) return null;

        // Leaf voxel at MAX_DEPTH
        if (level == morton.MAX_DEPTH) {
            const v = voxels[start];
            self.level_counts[level] += 1;
            return .{
                .first_child = null,
                .voxel_count = 1,
                .oct_normal = v.oct_normal,
                .contour = v.contour,
                .valid_mask = 0,
                .leaf_mask = 0,
                .material = v.material,
                .level = @intCast(level),
                .child_count = 0,
            };
        }

        // Partition sorted Morton range [start, end) into up to 8 octant sub-ranges
        var sub_starts: [8]usize = @splat(0);
        var sub_ends: [8]usize = @splat(0);
        var valid_mask: u8 = 0;
        var leaf_mask: u8 = 0;
        var child_nodes: [8]SvoNode = undefined;
        var child_count: usize = 0;

        var idx = start;
        while (idx < end) {
            const oct = morton.octantAtLevel(voxels[idx].morton, level);
            const seg_start = idx;
            idx += 1;
            while (idx < end and morton.octantAtLevel(voxels[idx].morton, level) == oct) {
                idx += 1;
            }
            sub_starts[oct] = seg_start;
            sub_ends[oct] = idx;
            valid_mask |= (@as(u8, 1) << oct);
        }

        // Recursively build occupied children in ascending octant order
        var norm_sum: @Vector(4, f32) = .{ 0.0, 0.0, 0.0, 0.0 };
        var voxel_sum: u32 = 0;
        var contour_sum: u32 = 0;
        var mat_hist: [8]u32 = @splat(0);

        var oct_i: u4 = 0;
        while (oct_i < 8) : (oct_i += 1) {
            const bit = @as(u8, 1) << @as(u3, @intCast(oct_i));
            if ((valid_mask & bit) == 0) continue;

            const child = self.buildRange(voxels, sub_starts[oct_i], sub_ends[oct_i], level + 1) orelse return null;
            if (level + 1 == morton.MAX_DEPTH) {
                leaf_mask |= bit;
            }
            child_nodes[child_count] = child;
            child_count += 1;

            // SIMD normal mipmapping weighted by child voxel count
            const cn = morton.decodeOctahedralNormal(child.oct_normal);
            const w: @Vector(4, f32) = @splat(@as(f32, @floatFromInt(child.voxel_count)));
            norm_sum += cn * w;
            voxel_sum += child.voxel_count;
            contour_sum += child.contour;
            mat_hist[child.material & 7] += child.voxel_count;
        }

        // Allocate contiguous child block in memory64 pool
        const block_ptr = self.allocBlock(child_count) orelse return null;
        var c: usize = 0;
        while (c < child_count) : (c += 1) {
            block_ptr[c] = child_nodes[c];
        }

        // Pick dominant material and encode mipmapped normal
        var best_mat: u8 = 0;
        var best_cnt: u32 = 0;
        for (mat_hist, 0..) |cnt, m| {
            if (cnt > best_cnt) {
                best_cnt = cnt;
                best_mat = @intCast(m);
            }
        }

        self.level_counts[level] += 1;
        return .{
            .first_child = block_ptr,
            .voxel_count = voxel_sum,
            .oct_normal = morton.encodeOctahedralNormal(norm_sum[0], norm_sum[1], norm_sum[2]),
            .contour = @intCast(contour_sum / @as(u32, @intCast(child_count))),
            .valid_mask = valid_mask,
            .leaf_mask = leaf_mask,
            .material = best_mat,
            .level = @intCast(level),
            .child_count = @intCast(child_count),
        };
    }

    pub fn build(self: *SvoPool, voxels: []const morton.VoxelInput) ?SvoBuildResult {
        self.reset();
        const root_val = self.buildRange(voxels, 0, voxels.len, 0) orelse return null;
        const root_ptr = self.allocBlock(1) orelse return null;
        root_ptr[0] = root_val;

        const leaf_count = self.level_counts[morton.MAX_DEPTH];
        return .{
            .root = &root_ptr[0],
            .node_count = self.used,
            .leaf_count = leaf_count,
            .internal_count = self.used - leaf_count,
            .far_pointer_blocks = self.far_pointer_blocks,
            .level_counts = self.level_counts,
        };
    }
};

/// Traverse 64-bit pointer SVO to query voxel occupancy and material at (x, y, z).
pub fn lookupVoxel(root: *const SvoNode, x: u32, y: u32, z: u32) ?*const SvoNode {
    const code = morton.encode3D(x, y, z);
    var cur: *const SvoNode = root;
    var level: u5 = 0;
    while (level < morton.MAX_DEPTH) : (level += 1) {
        const oct = morton.octantAtLevel(code, level);
        const bit = @as(u8, 1) << oct;
        if ((cur.valid_mask & bit) == 0) return null;
        const children = cur.first_child orelse return null;
        const below_mask: u8 = bit - 1;
        const offset: usize = @popCount(cur.valid_mask & below_mask);
        cur = &children[offset];
    }
    return cur;
}
