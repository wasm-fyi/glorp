const std = @import("std");
const sdf = @import("sdf.zig");

pub const OctreeLeaf = struct {
    ix: u32,
    iy: u32,
    iz: u32,
    level: u8, // 0 = coarsest, higher = finer
    min_pt: sdf.Vec3,
    size: f64,
    // Neighbor LOD level difference (>= 0 means neighbor is coarser, needs transition cell on that face)
    // Faces: 0=-X, 1=+X, 2=-Y, 3=+Y, 4=-Z, 5=+Z
    coarser_face: [6]bool,
};

const OctreeNode = struct {
    ix: u32,
    iy: u32,
    iz: u32,
    level: u8,
    min_pt: sdf.Vec3,
    size: f64,
    is_leaf: bool,
    children: [8]i32,
};

pub const VoxelOctree = struct {
    nodes: std.ArrayListUnmanaged(OctreeNode) = .empty,
    leaves: std.ArrayListUnmanaged(OctreeLeaf) = .empty,
    max_level: u8,
    focus: sdf.Vec3,

    pub fn build(
        alloc: std.mem.Allocator,
        kind: sdf.FieldKind,
        origin: sdf.Vec3,
        root_size: f64,
        max_level: u8,
        focus: sdf.Vec3,
    ) !VoxelOctree {
        var tree = VoxelOctree{
            .max_level = max_level,
            .focus = focus,
        };
        _ = try tree.subdivide(alloc, kind, 0, 0, 0, 0, origin, root_size);

        // Collect leaves & detect coarse-neighbor transitions across all 6 faces
        for (tree.nodes.items) |n| {
            if (!n.is_leaf) continue;
            var leaf = OctreeLeaf{
                .ix = n.ix,
                .iy = n.iy,
                .iz = n.iz,
                .level = n.level,
                .min_pt = n.min_pt,
                .size = n.size,
                .coarser_face = @splat(false),
            };
            const dim: i32 = @as(i32, 1) << @intCast(n.level);
            const dirs = [6][3]i32{
                .{ -1, 0, 0 }, .{ 1, 0, 0 },
                .{ 0, -1, 0 }, .{ 0, 1, 0 },
                .{ 0, 0, -1 }, .{ 0, 0, 1 },
            };
            for (dirs, 0..) |d, face_idx| {
                const nx: i32 = @as(i32, @intCast(n.ix)) + d[0];
                const ny: i32 = @as(i32, @intCast(n.iy)) + d[1];
                const nz: i32 = @as(i32, @intCast(n.iz)) + d[2];
                if (nx < 0 or ny < 0 or nz < 0 or nx >= dim or ny >= dim or nz >= dim) continue;
                const nbr_lvl = tree.findLeafLevelAt(
                    @intCast(nx),
                    @intCast(ny),
                    @intCast(nz),
                    n.level,
                );
                if (nbr_lvl < n.level) {
                    leaf.coarser_face[face_idx] = true;
                }
            }
            try tree.leaves.append(alloc, leaf);
        }

        return tree;
    }

    fn subdivide(
        self: *VoxelOctree,
        alloc: std.mem.Allocator,
        kind: sdf.FieldKind,
        ix: u32,
        iy: u32,
        iz: u32,
        level: u8,
        min_pt: sdf.Vec3,
        size: f64,
    ) !i32 {
        const idx: i32 = @intCast(self.nodes.items.len);
        try self.nodes.append(alloc, .{
            .ix = ix,
            .iy = iy,
            .iz = iz,
            .level = level,
            .min_pt = min_pt,
            .size = size,
            .is_leaf = true,
            .children = @splat(-1),
        });

        if (level >= self.max_level) return idx;

        // Check if cell straddles isosurface and is within LOD focus radius
        const half = size * 0.5;
        const center = sdf.Vec3{
            .x = min_pt.x + half,
            .y = min_pt.y + half,
            .z = min_pt.z + half,
        };
        const d_center = sdf.evalSdf(kind, center);
        const diag = size * 1.15;
        const dist_focus = center.sub(self.focus).norm();

        // Adaptive multi-resolution criterion: refine closer to focus & near zero-levelset
        const want_level: u8 = if (dist_focus < 1.35) self.max_level else if (dist_focus < 2.25) self.max_level -| 1 else 1;
        const near_surface = @abs(d_center) <= diag or level < 1;

        if (level < want_level and near_surface) {
            self.nodes.items[@intCast(idx)].is_leaf = false;
            var ci: usize = 0;
            for (0..2) |oz| {
                for (0..2) |oy| {
                    for (0..2) |ox| {
                        const c_min = sdf.Vec3{
                            .x = min_pt.x + @as(f64, @floatFromInt(ox)) * half,
                            .y = min_pt.y + @as(f64, @floatFromInt(oy)) * half,
                            .z = min_pt.z + @as(f64, @floatFromInt(oz)) * half,
                        };
                        const child_idx = try self.subdivide(
                            alloc,
                            kind,
                            ix * 2 + @as(u32, @intCast(ox)),
                            iy * 2 + @as(u32, @intCast(oy)),
                            iz * 2 + @as(u32, @intCast(oz)),
                            level + 1,
                            c_min,
                            half,
                        );
                        self.nodes.items[@intCast(idx)].children[ci] = child_idx;
                        ci += 1;
                    }
                }
            }
        }

        return idx;
    }

    fn findLeafLevelAt(self: *const VoxelOctree, tx: u32, ty: u32, tz: u32, target_lvl: u8) u8 {
        var node_idx: usize = 0;
        while (true) {
            const n = self.nodes.items[node_idx];
            if (n.is_leaf or n.level == target_lvl) return n.level;
            const shift: u5 = @intCast(target_lvl - n.level - 1);
            const bx = (tx >> shift) & 1;
            const by = (ty >> shift) & 1;
            const bz = (tz >> shift) & 1;
            const ci: usize = @intCast((bz << 2) | (by << 1) | bx);
            const ch = n.children[ci];
            if (ch < 0) return n.level;
            node_idx = @intCast(ch);
        }
    }
};
