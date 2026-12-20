// Deterministic 3D-Projected Dreamcast Scene Generator (Zero-Float Fixed-Point)
const std = @import("std");
const ta = @import("ta_binner.zig");
const tsp = @import("tsp_shade.zig");

const Vertex = ta.Vertex;

inline fn projectPoint(wx: i32, wy: i32, wz: i32, u: i32, v: i32, r: u8, g: u8, b: u8, a: u8) Vertex {
    const safe_z = @max(@as(i32, 32), wz);
    const sx = 320 + @divTrunc(wx * 420, safe_z);
    const sy = 210 + @divTrunc(wy * 420, safe_z);
    const inv_w = std.math.clamp(@divTrunc(3_200_000, safe_z), 1, 262143);
    return .{
        .x_px = sx,
        .y_px = sy,
        .inv_w = inv_w,
        .u_q8 = u,
        .v_q8 = v,
        .r = r,
        .g = g,
        .b = b,
        .a = a,
    };
}

inline fn makeQuadVert(x: i32, y: i32, inv_w: i32, u: i32, v: i32, r: u8, g: u8, b: u8, a: u8) Vertex {
    return .{
        .x_px = x,
        .y_px = y,
        .inv_w = inv_w,
        .u_q8 = u,
        .v_q8 = v,
        .r = r,
        .g = g,
        .b = b,
        .a = a,
    };
}

pub fn buildDreamcastScene(ta_state: *ta.TaState) void {
    // 1. Perspective Checkered Ground Plane (6 strips x 9 cols = 96 triangles, LIST_OPAQUE)
    const rows: usize = 6;
    const cols: usize = 8;
    var row: usize = 0;
    while (row < rows) : (row += 1) {
        var strip: [(cols + 1) * 2]Vertex = undefined;
        const z0: i32 = 160 + @as(i32, @intCast(row)) * 75;
        const z1: i32 = z0 + 75;
        var col: usize = 0;
        while (col <= cols) : (col += 1) {
            const wx: i32 = (@as(i32, @intCast(col)) - 4) * 95;
            const u_q8: i32 = @as(i32, @intCast(col)) * (32 * 256 / 2);
            const v0_q8: i32 = @as(i32, @intCast(row)) * (32 * 256 / 2);
            const v1_q8: i32 = @as(i32, @intCast(row + 1)) * (32 * 256 / 2);
            const shade: u8 = @intCast(@as(usize, 255) - @min(@as(usize, 110), row * 16));
            strip[col * 2] = projectPoint(wx, 120, z1, u_q8, v1_q8, shade, shade, 245, 255);
            strip[col * 2 + 1] = projectPoint(wx, 120, z0, u_q8, v0_q8, 255, 250, 240, 255);
        }
        // Submit double-sided flag (flags=1) so strip triangles never cull regardless of projection winding
        ta_state.submitStrip(&strip, ta.LIST_OPAQUE, tsp.TEX_CHECKER, 1);
    }

    // 2. Background Brick Pillars & Occluded Wall Strips (creates genuine overdraw for deferred TSP!)
    const pillar_xs = [_]i32{ 110, 260, 410 };
    for (pillar_xs, 0..) |px, idx| {
        const iw: i32 = 7200 + @as(i32, @intCast(idx)) * 900;
        const w: i32 = 120;
        const top_y: i32 = 60 + @as(i32, @intCast(idx)) * 12;
        const bot_y: i32 = 340;
        const quad = [_]Vertex{
            makeQuadVert(px, top_y, iw, 0, 0, 235, 210, 195, 255),
            makeQuadVert(px, bot_y, iw, 0, 64 * 256, 175, 145, 130, 255),
            makeQuadVert(px + w, top_y, iw, 48 * 256, 0, 255, 230, 210, 255),
            makeQuadVert(px + w, bot_y, iw, 48 * 256, 64 * 256, 195, 165, 145, 255),
        };
        ta_state.submitStrip(&quad, ta.LIST_OPAQUE, tsp.TEX_BRICK, 1);
    }

    // 3. Large Mid-Ground Swirl Arch / Occluder Slab overlapping the pillars
    {
        const slab = [_]Vertex{
            makeQuadVert(155, 115, 14500, 0, 0, 255, 240, 215, 255),
            makeQuadVert(140, 310, 16200, 0, 32 * 256, 200, 220, 255, 255),
            makeQuadVert(320, 95, 19500, 32 * 256, 0, 255, 255, 255, 255),
            makeQuadVert(320, 325, 21000, 32 * 256, 32 * 256, 185, 205, 245, 255),
            makeQuadVert(495, 125, 14500, 64 * 256, 0, 255, 220, 190, 255),
            makeQuadVert(505, 305, 16200, 64 * 256, 32 * 256, 175, 195, 235, 255),
        };
        ta_state.submitStrip(&slab, ta.LIST_OPAQUE, tsp.TEX_SWIRL, 1);
    }

    // 4. Foreground Faceted 3D Dreamcast Prism / Octahedron Ring (LIST_OPAQUE, TEX_SWIRL)
    {
        const cx: i32 = 320;
        const cy: i32 = 225;
        const segs: usize = 12;
        var ring_top: [segs + 1]Vertex = undefined;
        var ring_bot: [segs + 1]Vertex = undefined;
        // Deterministic integer 12-gon table (cos/sin * 128)
        const cos12 = [_]i32{ 128, 111, 64, 0, -64, -111, -128, -111, -64, 0, 64, 111, 128 };
        const sin12 = [_]i32{ 0, 64, 111, 128, 111, 64, 0, -64, -111, -128, -111, -64, 0 };

        for (0..segs + 1) |s| {
            const x_off = @divTrunc(cos12[s] * 115, 128);
            const z_off = @divTrunc(sin12[s] * 55, 128);
            const iw = 28000 + z_off * 180; // Closer side has larger inv_w (~37900), far side (~18100)
            const u_q8: i32 = @intCast(s * (16 * 256));
            const r_col: u8 = @intCast(180 + @divTrunc((cos12[s] + 128) * 70, 256));
            const g_col: u8 = @intCast(160 + @divTrunc((sin12[s] + 128) * 85, 256));
            ring_top[s] = makeQuadVert(cx + x_off, cy - 68, iw, u_q8, 0, r_col, g_col, 240, 255);
            ring_bot[s] = makeQuadVert(cx + x_off, cy + 58, iw, u_q8, 32 * 256, 220, r_col, 255, 255);
        }
        var prism_strip: [(segs + 1) * 2]Vertex = undefined;
        for (0..segs + 1) |s| {
            prism_strip[s * 2] = ring_top[s];
            prism_strip[s * 2 + 1] = ring_bot[s];
        }
        ta_state.submitStrip(&prism_strip, ta.LIST_OPAQUE, tsp.TEX_SWIRL, 1);
    }

    // 5. Punch-Through Metallic Lattice Gate (LIST_PUNCH_THROUGH, TEX_GRATE)
    // Placed in front of pillars/ground on the left and right wings
    {
        const gate_l = [_]Vertex{
            makeQuadVert(75, 140, 23500, 0, 0, 240, 245, 255, 255),
            makeQuadVert(75, 365, 23500, 0, 64 * 256, 200, 210, 225, 255),
            makeQuadVert(215, 140, 23500, 48 * 256, 0, 240, 245, 255, 255),
            makeQuadVert(215, 365, 23500, 48 * 256, 64 * 256, 200, 210, 225, 255),
        };
        ta_state.submitStrip(&gate_l, ta.LIST_PUNCH_THROUGH, tsp.TEX_GRATE, 1);

        const gate_r = [_]Vertex{
            makeQuadVert(425, 140, 23500, 0, 0, 240, 245, 255, 255),
            makeQuadVert(425, 365, 23500, 0, 64 * 256, 200, 210, 225, 255),
            makeQuadVert(565, 140, 23500, 48 * 256, 0, 240, 245, 255, 255),
            makeQuadVert(565, 365, 23500, 48 * 256, 64 * 256, 200, 210, 225, 255),
        };
        ta_state.submitStrip(&gate_r, ta.LIST_PUNCH_THROUGH, tsp.TEX_GRATE, 1);
    }

    // 6. Closed Shadow Modifier Volume (LIST_MODIFIER_VOL)
    // Front face CCW (is_backface=0) at inv_w=24000, Back face CW (is_backface=1) at inv_w=2000.
    // Casts a hardware shadow across the ground & lower arch where 2000 <= z_buf <= 24000!
    {
        const sx0: i32 = 160;
        const sy0: i32 = 240;
        const sx1: i32 = 475;
        const sy1: i32 = 420;
        // Front quad: positive screen-space area2 (is_backface=0) at inv_w=24000
        const f0 = makeQuadVert(sx0, sy0, 24000, 0, 0, 255, 255, 255, 255);
        const f1 = makeQuadVert(sx0, sy1, 24000, 0, 0, 255, 255, 255, 255);
        const f2 = makeQuadVert(sx1, sy1, 24000, 0, 0, 255, 255, 255, 255);
        const f3 = makeQuadVert(sx1, sy0, 24000, 0, 0, 255, 255, 255, 255);
        ta_state.submitTriangle(f0, f2, f1, ta.LIST_MODIFIER_VOL, 0, 0);
        ta_state.submitTriangle(f0, f3, f2, ta.LIST_MODIFIER_VOL, 0, 0);

        // Back quad: negative screen-space area2 (is_backface=1) at inv_w=2000
        const b0 = makeQuadVert(sx0, sy0, 2000, 0, 0, 255, 255, 255, 255);
        const b1 = makeQuadVert(sx0, sy1, 2000, 0, 0, 255, 255, 255, 255);
        const b2 = makeQuadVert(sx1, sy1, 2000, 0, 0, 255, 255, 255, 255);
        const b3 = makeQuadVert(sx1, sy0, 2000, 0, 0, 255, 255, 255, 255);
        ta_state.submitTriangle(b0, b1, b2, ta.LIST_MODIFIER_VOL, 0, 0);
        ta_state.submitTriangle(b0, b2, b3, ta.LIST_MODIFIER_VOL, 0, 0);
    }

    // 7. Translucent Overlapping Energy Shields (submitted OUT-OF-ORDER to test TSP pdq sort!)
    // Front-most shield (inv_w=46000) submitted BEFORE mid (inv_w=42000) and back (inv_w=38000)!
    {
        const shield_front = [_]Vertex{
            makeQuadVert(235, 165, 46000, 0, 0, 80, 220, 255, 115),
            makeQuadVert(235, 335, 46000, 0, 32 * 256, 60, 180, 255, 115),
            makeQuadVert(395, 165, 46000, 32 * 256, 0, 110, 240, 255, 115),
            makeQuadVert(395, 335, 46000, 32 * 256, 32 * 256, 80, 200, 255, 115),
        };
        ta_state.submitStrip(&shield_front, ta.LIST_TRANSLUCENT, tsp.TEX_SWIRL, 1);

        const shield_mid = [_]Vertex{
            makeQuadVert(195, 195, 42000, 0, 0, 255, 130, 80, 135),
            makeQuadVert(195, 360, 42000, 0, 32 * 256, 255, 95, 60, 135),
            makeQuadVert(360, 195, 42000, 32 * 256, 0, 255, 160, 110, 135),
            makeQuadVert(360, 360, 42000, 32 * 256, 32 * 256, 245, 120, 90, 135),
        };
        ta_state.submitStrip(&shield_mid, ta.LIST_TRANSLUCENT, tsp.TEX_CHECKER, 1);

        const shield_back = [_]Vertex{
            makeQuadVert(275, 145, 38000, 0, 0, 120, 255, 150, 145),
            makeQuadVert(275, 315, 38000, 0, 32 * 256, 90, 235, 120, 145),
            makeQuadVert(445, 145, 38000, 32 * 256, 0, 150, 255, 180, 145),
            makeQuadVert(445, 315, 38000, 32 * 256, 32 * 256, 110, 235, 145, 145),
        };
        ta_state.submitStrip(&shield_back, ta.LIST_TRANSLUCENT, tsp.TEX_BRICK, 1);
    }
}
