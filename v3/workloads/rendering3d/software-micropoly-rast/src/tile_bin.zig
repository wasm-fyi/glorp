const std = @import("std");
const m = @import("math3d.zig");
const tess = @import("mesh_tess.zig");

const Mat4 = m.Mat4;
const TessMesh = tess.TessMesh;

pub const TILE_SIZE: u32 = 8;

pub const Instance = struct {
    id: u32,
    world: Mat4,
    tint: m.Vec3,
};

pub const ProjectedTri = struct {
    ax: f32,
    ay: f32,
    az: f32,
    bx: f32,
    by: f32,
    bz: f32,
    cx: f32,
    cy: f32,
    cz: f32,
    inv_area: f32,
    x0: u16,
    y0: u16,
    x1: u16,
    y1: u16,
    payload: u64,
};

pub const BinStats = struct {
    tris_submitted: u32,
    tris_backface_culled: u32,
    tris_subpixel_culled: u32,
    tris_binned: u32,
    tile_refs: u32,
};

pub const TileBinGrid = struct {
    width: u32,
    height: u32,
    tiles_x: u32,
    tiles_y: u32,
    tris: []ProjectedTri,
    tri_count: u32,
    tile_heads: []i32,
    node_tri: []u32,
    node_next: []i32,
    node_count: u32,

    pub fn init(alloc: std.mem.Allocator, width: u32, height: u32, max_tris: u32, max_nodes: u32) !TileBinGrid {
        const tx = (width + TILE_SIZE - 1) / TILE_SIZE;
        const ty = (height + TILE_SIZE - 1) / TILE_SIZE;
        const tile_heads = try alloc.alloc(i32, tx * ty);
        @memset(tile_heads, -1);
        return .{
            .width = width,
            .height = height,
            .tiles_x = tx,
            .tiles_y = ty,
            .tris = try alloc.alloc(ProjectedTri, max_tris),
            .tri_count = 0,
            .tile_heads = tile_heads,
            .node_tri = try alloc.alloc(u32, max_nodes),
            .node_next = try alloc.alloc(i32, max_nodes),
            .node_count = 0,
        };
    }

    pub fn reset(self: *TileBinGrid) void {
        self.tri_count = 0;
        self.node_count = 0;
        @memset(self.tile_heads, -1);
    }
};

const ScreenVert = struct {
    sx: f32,
    sy: f32,
    sz: f32,
    valid: bool,
};

pub fn projectAndBinInstances(
    mesh: *const TessMesh,
    instances: []const Instance,
    vp: Mat4,
    grid: *TileBinGrid,
    stats: *BinStats,
) void {
    const fw: f32 = @floatFromInt(grid.width);
    const fh: f32 = @floatFromInt(grid.height);
    const half_w = fw * 0.5;
    const half_h = fh * 0.5;

    var sverts: [256]ScreenVert = undefined;

    for (instances) |inst| {
        const mvp = vp.mul(inst.world);

        for (mesh.clusters, 0..) |cl, cl_id_u| {
            const cl_id: u32 = @intCast(cl_id_u);
            for (0..cl.vert_count) |vi| {
                const v = mesh.verts[cl.vert_offset + @as(u32, @intCast(vi))];
                const clip = mvp.mulVec3Point(v.pos);
                if (clip.w <= 0.05) {
                    sverts[vi] = .{ .sx = 0, .sy = 0, .sz = 1, .valid = false };
                } else {
                    const inv_w = 1.0 / clip.w;
                    sverts[vi] = .{
                        .sx = (clip.x * inv_w + 1.0) * half_w,
                        .sy = (1.0 - clip.y * inv_w) * half_h,
                        .sz = clip.z * inv_w,
                        .valid = true,
                    };
                }
            }

            const payload_base: u64 =
                (@as(u64, inst.id & 0xFF) << 24) |
                (@as(u64, cl_id & 0xFFF) << 12);

            for (0..cl.tri_count) |ti_u| {
                const ti: u32 = @intCast(ti_u);
                stats.tris_submitted += 1;

                const idx0 = mesh.indices[cl.tri_offset + ti * 3 + 0];
                const idx1 = mesh.indices[cl.tri_offset + ti * 3 + 1];
                const idx2 = mesh.indices[cl.tri_offset + ti * 3 + 2];
                const v0 = sverts[idx0];
                const v1 = sverts[idx1];
                const v2 = sverts[idx2];
                if (!v0.valid or !v1.valid or !v2.valid) continue;

                const area = (v2.sx - v0.sx) * (v1.sy - v0.sy) - (v2.sy - v0.sy) * (v1.sx - v0.sx);
                if (area <= 0.0) {
                    stats.tris_backface_culled += 1;
                    continue;
                }
                if (area < 0.02) {
                    stats.tris_subpixel_culled += 1;
                    continue;
                }

                const min_x_f = @min(@min(v0.sx, v1.sx), v2.sx);
                const max_x_f = @max(@max(v0.sx, v1.sx), v2.sx);
                const min_y_f = @min(@min(v0.sy, v1.sy), v2.sy);
                const max_y_f = @max(@max(v0.sy, v1.sy), v2.sy);

                if (max_x_f < 0.5 or max_y_f < 0.5 or min_x_f >= fw or min_y_f >= fh) continue;

                const x0: u32 = @intFromFloat(@max(@floor(min_x_f), 0.0));
                const y0: u32 = @intFromFloat(@max(@floor(min_y_f), 0.0));
                const x1: u32 = @intFromFloat(@min(@ceil(max_x_f), fw - 1.0));
                const y1: u32 = @intFromFloat(@min(@ceil(max_y_f), fh - 1.0));
                if (x0 > x1 or y0 > y1) continue;

                if (grid.tri_count >= grid.tris.len) break;
                const tri_idx = grid.tri_count;
                grid.tri_count += 1;
                stats.tris_binned += 1;

                grid.tris[tri_idx] = .{
                    .ax = v0.sx,
                    .ay = v0.sy,
                    .az = v0.sz,
                    .bx = v1.sx,
                    .by = v1.sy,
                    .bz = v1.sz,
                    .cx = v2.sx,
                    .cy = v2.sy,
                    .cz = v2.sz,
                    .inv_area = 1.0 / area,
                    .x0 = @intCast(x0),
                    .y0 = @intCast(y0),
                    .x1 = @intCast(x1),
                    .y1 = @intCast(y1),
                    .payload = payload_base | @as(u64, ti & 0xFFF),
                };

                const tx0 = x0 / TILE_SIZE;
                const ty0 = y0 / TILE_SIZE;
                const tx1 = x1 / TILE_SIZE;
                const ty1 = y1 / TILE_SIZE;

                var ty = ty0;
                while (ty <= ty1) : (ty += 1) {
                    var tx = tx0;
                    while (tx <= tx1) : (tx += 1) {
                        if (grid.node_count >= grid.node_tri.len) break;
                        const tile_id = ty * grid.tiles_x + tx;
                        const nid = grid.node_count;
                        grid.node_count += 1;
                        grid.node_tri[nid] = tri_idx;
                        grid.node_next[nid] = grid.tile_heads[tile_id];
                        grid.tile_heads[tile_id] = @intCast(nid);
                        stats.tile_refs += 1;
                    }
                }
            }
        }
    }
}
