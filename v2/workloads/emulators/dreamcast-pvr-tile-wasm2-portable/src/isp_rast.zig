// PowerVR2 CLX2 Image Synthesis Processor (ISP):
// Per-tile 32x32 infinite-plane edge-equation rasterizer, Z/punch-through/modifier-volume passes,
// and deferred TSP handoff + back-to-front sorted translucent strip blending.
const std = @import("std");
const ta = @import("ta_binner.zig");
const tsp = @import("tsp_shade.zig");

const Vec4i = @Vector(4, i32);

pub const IspStats = struct {
    opaque_px: u64 = 0,
    deferred_saved_px: u64 = 0,
    punch_px: u64 = 0,
    mod_px: u64 = 0,
    non_bg_px: u64 = 0,
    shadow_px: u64 = 0,
    trans_px: u64 = 0,
    tiles_with_trans: u64 = 0,
};

const TransItem = struct {
    tri_id: u32,
    avg_inv_w: i32,
};

fn transLessThan(_: void, a: TransItem, b: TransItem) bool {
    if (a.avg_inv_w != b.avg_inv_w) return a.avg_inv_w < b.avg_inv_w;
    return a.tri_id < b.tri_id;
}

fn rasterOpaqueOrPunch(
    ta_state: *const ta.TaState,
    tile_idx: usize,
    list_type: u8,
    base_x: i32,
    base_y: i32,
    z_buf: *[1024]i32,
    tag_buf: *[1024]i32,
    stats: *IspStats,
) void {
    const head = @constCast(ta_state).tileListHead(tile_idx, list_type);
    var blk_off = head.head_olb_off;
    const is_punch = (list_type == ta.LIST_PUNCH_THROUGH);

    while (blk_off != 0) {
        const blk: *const ta.OlbBlock = @alignCast(@ptrCast(&ta_state.vram[blk_off]));
        var k: u32 = 0;
        while (k < blk.count) : (k += 1) {
            const tri_id = blk.tri_ids[k];
            const tri = ta_state.triObj(tri_id);

            const dx01 = tri.x1 - tri.x0;
            const dy01 = tri.y1 - tri.y0;
            const dx12 = tri.x2 - tri.x1;
            const dy12 = tri.y2 - tri.y1;
            const dx20 = tri.x0 - tri.x2;
            const dy20 = tri.y0 - tri.y2;

            const step_x0 = -dy12 * (ta.SUBPIX_SCALE * 4);
            const step_x1 = -dy20 * (ta.SUBPIX_SCALE * 4);
            const step_x2 = -dy01 * (ta.SUBPIX_SCALE * 4);

            const x_offsets = Vec4i{ 0, ta.SUBPIX_SCALE, ta.SUBPIX_SCALE * 2, ta.SUBPIX_SCALE * 3 };
            const base_x_sub: Vec4i = @as(Vec4i, @splat((base_x << ta.SUBPIX_SHIFT) + 8)) + x_offsets;
            const v_x0: Vec4i = @splat(tri.x0);
            const v_y0: Vec4i = @splat(tri.y0);
            const v_x1: Vec4i = @splat(tri.x1);
            const v_y1: Vec4i = @splat(tri.y1);
            const v_x2: Vec4i = @splat(tri.x2);
            const v_y2: Vec4i = @splat(tri.y2);

            const v_dx01: Vec4i = @splat(dx01);
            const v_dy01: Vec4i = @splat(dy01);
            const v_dx12: Vec4i = @splat(dx12);
            const v_dy12: Vec4i = @splat(dy12);
            const v_dx20: Vec4i = @splat(dx20);
            const v_dy20: Vec4i = @splat(dy20);

            const v_sx0: Vec4i = @splat(step_x0);
            const v_sx1: Vec4i = @splat(step_x1);
            const v_sx2: Vec4i = @splat(step_x2);

            var ly: i32 = 0;
            while (ly < ta.TILE_SIZE) : (ly += 1) {
                const py_sub: Vec4i = @splat(((base_y + ly) << ta.SUBPIX_SHIFT) + 8);
                var e0 = (py_sub - v_y1) * v_dx12 - (base_x_sub - v_x1) * v_dy12;
                var e1 = (py_sub - v_y2) * v_dx20 - (base_x_sub - v_x2) * v_dy20;
                var e2 = (py_sub - v_y0) * v_dx01 - (base_x_sub - v_x0) * v_dy01;

                var lx: i32 = 0;
                while (lx < ta.TILE_SIZE) : (lx += 4) {
                    const zero: Vec4i = @splat(0);
                    const inside = (e0 >= zero) & (e1 >= zero) & (e2 >= zero);
                    if (@reduce(.Or, inside)) {
                        inline for (0..4) |lane| {
                            if (inside[lane]) {
                                const w0: i64 = e0[lane];
                                const w1: i64 = e1[lane];
                                const w2: i64 = e2[lane];
                                const inv_w: i32 = @intCast(@divTrunc(
                                    w0 * tri.inv_w[0] + w1 * tri.inv_w[1] + w2 * tri.inv_w[2],
                                    tri.area2,
                                ));
                                const p_idx: usize = @intCast(ly * ta.TILE_SIZE + lx + @as(i32, @intCast(lane)));
                                if (inv_w > z_buf[p_idx]) {
                                    var pass = true;
                                    if (is_punch) {
                                        const frag = tsp.evalTriangleFragment(ta_state.vram, tri, w0, w1, w2);
                                        pass = frag[3] >= 128;
                                    }
                                    if (pass) {
                                        if (tag_buf[p_idx] >= 0) {
                                            stats.deferred_saved_px += 1;
                                        }
                                        z_buf[p_idx] = inv_w;
                                        tag_buf[p_idx] = @intCast(tri_id);
                                        if (is_punch) {
                                            stats.punch_px += 1;
                                        } else {
                                            stats.opaque_px += 1;
                                        }
                                    }
                                }
                            }
                        }
                    }
                    e0 += v_sx0;
                    e1 += v_sx1;
                    e2 += v_sx2;
                }
            }
        }
        blk_off = blk.next_off;
    }
}

fn rasterModifierVolumes(
    ta_state: *const ta.TaState,
    tile_idx: usize,
    base_x: i32,
    base_y: i32,
    z_buf: *const [1024]i32,
    stencil_buf: *[1024]u8,
    stats: *IspStats,
) void {
    const head = @constCast(ta_state).tileListHead(tile_idx, ta.LIST_MODIFIER_VOL);
    var blk_off = head.head_olb_off;

    while (blk_off != 0) {
        const blk: *const ta.OlbBlock = @alignCast(@ptrCast(&ta_state.vram[blk_off]));
        var k: u32 = 0;
        while (k < blk.count) : (k += 1) {
            const tri = ta_state.triObj(blk.tri_ids[k]);
            const dx01 = tri.x1 - tri.x0;
            const dy01 = tri.y1 - tri.y0;
            const dx12 = tri.x2 - tri.x1;
            const dy12 = tri.y2 - tri.y1;
            const dx20 = tri.x0 - tri.x2;
            const dy20 = tri.y0 - tri.y2;

            const v_sx0: Vec4i = @splat(-dy12 * (ta.SUBPIX_SCALE * 4));
            const v_sx1: Vec4i = @splat(-dy20 * (ta.SUBPIX_SCALE * 4));
            const v_sx2: Vec4i = @splat(-dy01 * (ta.SUBPIX_SCALE * 4));

            const x_offsets = Vec4i{ 0, ta.SUBPIX_SCALE, ta.SUBPIX_SCALE * 2, ta.SUBPIX_SCALE * 3 };
            const base_x_sub: Vec4i = @as(Vec4i, @splat((base_x << ta.SUBPIX_SHIFT) + 8)) + x_offsets;

            var ly: i32 = 0;
            while (ly < ta.TILE_SIZE) : (ly += 1) {
                const py_sub: Vec4i = @splat(((base_y + ly) << ta.SUBPIX_SHIFT) + 8);
                var e0 = (py_sub - @as(Vec4i, @splat(tri.y1))) * @as(Vec4i, @splat(dx12)) - (base_x_sub - @as(Vec4i, @splat(tri.x1))) * @as(Vec4i, @splat(dy12));
                var e1 = (py_sub - @as(Vec4i, @splat(tri.y2))) * @as(Vec4i, @splat(dx20)) - (base_x_sub - @as(Vec4i, @splat(tri.x2))) * @as(Vec4i, @splat(dy20));
                var e2 = (py_sub - @as(Vec4i, @splat(tri.y0))) * @as(Vec4i, @splat(dx01)) - (base_x_sub - @as(Vec4i, @splat(tri.x0))) * @as(Vec4i, @splat(dy01));

                var lx: i32 = 0;
                while (lx < ta.TILE_SIZE) : (lx += 4) {
                    const zero: Vec4i = @splat(0);
                    const inside = (e0 >= zero) & (e1 >= zero) & (e2 >= zero);
                    if (@reduce(.Or, inside)) {
                        inline for (0..4) |lane| {
                            if (inside[lane]) {
                                const w0: i64 = e0[lane];
                                const w1: i64 = e1[lane];
                                const w2: i64 = e2[lane];
                                const inv_w: i32 = @intCast(@divTrunc(
                                    w0 * tri.inv_w[0] + w1 * tri.inv_w[1] + w2 * tri.inv_w[2],
                                    tri.area2,
                                ));
                                const p_idx: usize = @intCast(ly * ta.TILE_SIZE + lx + @as(i32, @intCast(lane)));
                                // Z-pass modifier volume stencil counting
                                if (inv_w >= z_buf[p_idx]) {
                                    if (tri.is_backface == 0) {
                                        stencil_buf[p_idx] +%= 1;
                                    } else {
                                        stencil_buf[p_idx] -%= 1;
                                    }
                                    stats.mod_px += 1;
                                }
                            }
                        }
                    }
                    e0 += v_sx0;
                    e1 += v_sx1;
                    e2 += v_sx2;
                }
            }
        }
        blk_off = blk.next_off;
    }
}

fn rasterTranslucentSorted(
    ta_state: *const ta.TaState,
    tile_idx: usize,
    base_x: i32,
    base_y: i32,
    z_buf: *const [1024]i32,
    color_buf: *[1024]u32,
    stats: *IspStats,
) void {
    const head = @constCast(ta_state).tileListHead(tile_idx, ta.LIST_TRANSLUCENT);
    if (head.total_tris == 0) return;

    var items: [256]TransItem = undefined;
    var count: usize = 0;
    var blk_off = head.head_olb_off;
    while (blk_off != 0 and count < items.len) {
        const blk: *const ta.OlbBlock = @alignCast(@ptrCast(&ta_state.vram[blk_off]));
        var k: u32 = 0;
        while (k < blk.count and count < items.len) : (k += 1) {
            const tid = blk.tri_ids[k];
            const tri = ta_state.triObj(tid);
            items[count] = .{ .tri_id = tid, .avg_inv_w = tri.avg_inv_w };
            count += 1;
        }
        blk_off = blk.next_off;
    }
    if (count == 0) return;

    stats.tiles_with_trans += 1;
    std.sort.pdq(TransItem, items[0..count], {}, transLessThan);

    for (items[0..count]) |item| {
        const tri = ta_state.triObj(item.tri_id);
        const dx01 = tri.x1 - tri.x0;
        const dy01 = tri.y1 - tri.y0;
        const dx12 = tri.x2 - tri.x1;
        const dy12 = tri.y2 - tri.y1;
        const dx20 = tri.x0 - tri.x2;
        const dy20 = tri.y0 - tri.y2;

        const v_sx0: Vec4i = @splat(-dy12 * (ta.SUBPIX_SCALE * 4));
        const v_sx1: Vec4i = @splat(-dy20 * (ta.SUBPIX_SCALE * 4));
        const v_sx2: Vec4i = @splat(-dy01 * (ta.SUBPIX_SCALE * 4));

        const x_offsets = Vec4i{ 0, ta.SUBPIX_SCALE, ta.SUBPIX_SCALE * 2, ta.SUBPIX_SCALE * 3 };
        const base_x_sub: Vec4i = @as(Vec4i, @splat((base_x << ta.SUBPIX_SHIFT) + 8)) + x_offsets;

        var ly: i32 = 0;
        while (ly < ta.TILE_SIZE) : (ly += 1) {
            const py_sub: Vec4i = @splat(((base_y + ly) << ta.SUBPIX_SHIFT) + 8);
            var e0 = (py_sub - @as(Vec4i, @splat(tri.y1))) * @as(Vec4i, @splat(dx12)) - (base_x_sub - @as(Vec4i, @splat(tri.x1))) * @as(Vec4i, @splat(dy12));
            var e1 = (py_sub - @as(Vec4i, @splat(tri.y2))) * @as(Vec4i, @splat(dx20)) - (base_x_sub - @as(Vec4i, @splat(tri.x2))) * @as(Vec4i, @splat(dy20));
            var e2 = (py_sub - @as(Vec4i, @splat(tri.y0))) * @as(Vec4i, @splat(dx01)) - (base_x_sub - @as(Vec4i, @splat(tri.x0))) * @as(Vec4i, @splat(dy01));

            var lx: i32 = 0;
            while (lx < ta.TILE_SIZE) : (lx += 4) {
                const zero: Vec4i = @splat(0);
                const inside = (e0 >= zero) & (e1 >= zero) & (e2 >= zero);
                if (@reduce(.Or, inside)) {
                    inline for (0..4) |lane| {
                        if (inside[lane]) {
                            const w0: i64 = e0[lane];
                            const w1: i64 = e1[lane];
                            const w2: i64 = e2[lane];
                            const inv_w: i32 = @intCast(@divTrunc(
                                w0 * tri.inv_w[0] + w1 * tri.inv_w[1] + w2 * tri.inv_w[2],
                                tri.area2,
                            ));
                            const p_idx: usize = @intCast(ly * ta.TILE_SIZE + lx + @as(i32, @intCast(lane)));
                            if (inv_w > z_buf[p_idx]) {
                                const frag = tsp.evalTriangleFragment(ta_state.vram, tri, w0, w1, w2);
                                color_buf[p_idx] = tsp.blendOver(color_buf[p_idx], frag);
                                stats.trans_px += 1;
                            }
                        }
                    }
                }
                e0 += v_sx0;
                e1 += v_sx1;
                e2 += v_sx2;
            }
        }
    }
}

pub fn renderAllTiles(ta_state: *const ta.TaState, framebuffer: []u32) IspStats {
    var stats = IspStats{};
    var z_buf: [1024]i32 = undefined;
    var tag_buf: [1024]i32 = undefined;
    var stencil_buf: [1024]u8 = undefined;
    var color_buf: [1024]u32 = undefined;

    var ty: i32 = 0;
    while (ty < ta.TILES_Y) : (ty += 1) {
        var tx: i32 = 0;
        while (tx < ta.TILES_X) : (tx += 1) {
            const tile_idx: usize = @intCast(ty * ta.TILES_X + tx);
            const base_x = tx * ta.TILE_SIZE;
            const base_y = ty * ta.TILE_SIZE;

            @memset(&z_buf, 0);
            @memset(&tag_buf, -1);
            @memset(&stencil_buf, 0);

            // 1. ISP Opaque pass (infinite-plane depth sort, zero shading)
            rasterOpaqueOrPunch(ta_state, tile_idx, ta.LIST_OPAQUE, base_x, base_y, &z_buf, &tag_buf, &stats);

            // 2. ISP Punch-Through pass (alpha-tested depth write)
            rasterOpaqueOrPunch(ta_state, tile_idx, ta.LIST_PUNCH_THROUGH, base_x, base_y, &z_buf, &tag_buf, &stats);

            // 3. ISP Modifier Volume pass (Z-pass hardware shadow stencil)
            rasterModifierVolumes(ta_state, tile_idx, base_x, base_y, &z_buf, &stencil_buf, &stats);

            // 4. TSP Deferred shading pass (ONLY on frontmost visible pixels!)
            var shade_stats = tsp.ShadeStats{};
            tsp.shadeTileDeferred(ta_state, tx, ty, &tag_buf, &stencil_buf, &color_buf, &shade_stats);
            stats.non_bg_px += shade_stats.non_bg_px;
            stats.shadow_px += shade_stats.shadow_px;

            // 5. TSP Back-to-Front Sorted Translucent pass
            rasterTranslucentSorted(ta_state, tile_idx, base_x, base_y, &z_buf, &color_buf, &stats);

            // 6. Store finished 32x32 tile to 640x480 framebuffer
            var ly: i32 = 0;
            while (ly < ta.TILE_SIZE) : (ly += 1) {
                const fb_row: usize = @intCast((base_y + ly) * ta.SCREEN_W + base_x);
                const tile_row: usize = @intCast(ly * ta.TILE_SIZE);
                @memcpy(framebuffer[fb_row .. fb_row + 32], color_buf[tile_row .. tile_row + 32]);
            }
        }
    }

    return stats;
}
