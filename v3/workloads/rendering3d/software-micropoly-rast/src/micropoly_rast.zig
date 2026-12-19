const std = @import("std");
const m = @import("math3d.zig");
const bin = @import("tile_bin.zig");

const F32x4 = m.F32x4;
const TileBinGrid = bin.TileBinGrid;
const TILE_SIZE = bin.TILE_SIZE;

pub const RasterStats = struct {
    tiles_processed: u64,
    quads_tested: u64,
    pixels_stamped: u64,
    atomic_updates: u64,
};

pub const VisBuffer = struct {
    width: u32,
    height: u32,
    // 64-bit packed visibility pixel:
    //   bits 32..63: depth (u32)
    //   bits 24..31: instance_id
    //   bits 12..23: cluster_id
    //   bits  0..11: tri_id
    vis: []u64,
    rgba: []u8,

    pub fn init(alloc: std.mem.Allocator, width: u32, height: u32) !VisBuffer {
        const n = width * height;
        const vis = try alloc.alloc(u64, n);
        const rgba = try alloc.alloc(u8, n * 4);
        @memset(vis, 0xFFFFFFFF_FFFFFFFF);
        @memset(rgba, 0);
        return .{
            .width = width,
            .height = height,
            .vis = vis,
            .rgba = rgba,
        };
    }

    pub fn clear(self: *VisBuffer) void {
        @memset(self.vis, 0xFFFFFFFF_FFFFFFFF);
    }
};

inline fn edgeFunc(ax: f32, ay: f32, bx: f32, by: f32, px: f32, py: f32) f32 {
    return (px - ax) * (by - ay) - (py - ay) * (bx - ax);
}

const RastCtx = struct {
    grid: *const TileBinGrid,
    vb: *VisBuffer,
    stats: *RasterStats,
    total_tiles: u32,
};

/// Tail-recursive tile rasterizer executing Wasm 3.0 return_call across 8x8 tiles
/// and relaxed-SIMD 4-pixel-wide FMA edge evaluation + 64-bit atomic min vis-buffer stamping.
fn rasterTileTail(ctx: *const RastCtx, tile_id: u32) void {
    if (tile_id >= ctx.total_tiles) return;

    const grid = ctx.grid;
    const vb = ctx.vb;
    const tx = tile_id % grid.tiles_x;
    const ty = tile_id / grid.tiles_x;
    const tile_x0 = tx * TILE_SIZE;
    const tile_y0 = ty * TILE_SIZE;
    const tile_x1 = @min(tile_x0 + TILE_SIZE - 1, vb.width - 1);
    const tile_y1 = @min(tile_y0 + TILE_SIZE - 1, vb.height - 1);

    ctx.stats.tiles_processed += 1;

    const dx_offsets = F32x4{ 0.5, 1.5, 2.5, 3.5 };
    const zero4: F32x4 = @splat(0.0);

    var node = grid.tile_heads[tile_id];
    while (node >= 0) {
        const nid: u32 = @intCast(node);
        const tri = &grid.tris[grid.node_tri[nid]];
        node = grid.node_next[nid];

        const x0 = @max(tile_x0, @as(u32, tri.x0));
        const x1 = @min(tile_x1, @as(u32, tri.x1));
        const y0 = @max(tile_y0, @as(u32, tri.y0));
        const y1 = @min(tile_y1, @as(u32, tri.y1));
        if (x0 > x1 or y0 > y1) continue;

        const va01: F32x4 = @splat(tri.by - tri.ay);
        const va12: F32x4 = @splat(tri.cy - tri.by);
        const va20: F32x4 = @splat(tri.ay - tri.cy);
        const v_inv_area: F32x4 = @splat(tri.inv_area);
        const vz0: F32x4 = @splat(tri.az);
        const vz1: F32x4 = @splat(tri.bz);
        const vz2: F32x4 = @splat(tri.cz);

        var py: u32 = y0;
        while (py <= y1) : (py += 1) {
            const fy: f32 = @as(f32, @floatFromInt(py)) + 0.5;
            const row_off = py * vb.width;

            var px: u32 = x0;
            while (px <= x1) : (px += 4) {
                const fx_base: f32 = @floatFromInt(px);
                const e01_b = edgeFunc(tri.ax, tri.ay, tri.bx, tri.by, fx_base, fy);
                const e12_b = edgeFunc(tri.bx, tri.by, tri.cx, tri.cy, fx_base, fy);
                const e20_b = edgeFunc(tri.cx, tri.cy, tri.ax, tri.ay, fx_base, fy);

                // Relaxed-SIMD FMA edge evaluation across 4 pixels simultaneously
                const w2 = @mulAdd(F32x4, va01, dx_offsets, @splat(e01_b));
                const w0 = @mulAdd(F32x4, va12, dx_offsets, @splat(e12_b));
                const w1 = @mulAdd(F32x4, va20, dx_offsets, @splat(e20_b));

                const inside4 = (w0 >= zero4) & (w1 >= zero4) & (w2 >= zero4);
                ctx.stats.quads_tested += 1;
                if (!@reduce(.Or, inside4)) continue;

                const b0 = w0 * v_inv_area;
                const b1 = w1 * v_inv_area;
                const b2 = w2 * v_inv_area;
                const z4 = @mulAdd(F32x4, b0, vz0, @mulAdd(F32x4, b1, vz1, b2 * vz2));

                const mask_arr: [4]bool = inside4;
                const z_arr: [4]f32 = z4;

                inline for (0..4) |lane| {
                    const cur_x = px + lane;
                    if (cur_x <= x1 and mask_arr[lane]) {
                        const z = z_arr[lane];
                        if (z >= 0.0 and z <= 1.0) {
                            const z_u32: u32 = @intFromFloat(std.math.clamp(z, 0.0, 1.0) * 4294967294.0);
                            const packed_vis: u64 = (@as(u64, z_u32) << 32) | tri.payload;
                            const idx = row_off + cur_x;
                            const prev = @atomicRmw(u64, &vb.vis[idx], .Min, packed_vis, .monotonic);
                            ctx.stats.pixels_stamped += 1;
                            if (packed_vis < prev) {
                                ctx.stats.atomic_updates += 1;
                            }
                        }
                    }
                }
            }
        }
    }

    @call(.always_tail, rasterTileTail, .{ ctx, tile_id + 1 });
}

pub fn rasterizeTiles(grid: *const TileBinGrid, vb: *VisBuffer, stats: *RasterStats) void {
    const ctx = RastCtx{
        .grid = grid,
        .vb = vb,
        .stats = stats,
        .total_tiles = grid.tiles_x * grid.tiles_y,
    };
    rasterTileTail(&ctx, 0);
}
