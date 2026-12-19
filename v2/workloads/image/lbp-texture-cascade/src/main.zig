const std = @import("std");
const lbp = @import("lbp.zig");

const WIDTH: usize = 128;
const HEIGHT: usize = 128;
const PIXELS: usize = WIDTH * HEIGHT;
const CELL_SIZE: usize = 16;
const CELLS_X: usize = WIDTH / CELL_SIZE; // 8
const CELLS_Y: usize = HEIGHT / CELL_SIZE; // 8
const TOTAL_CELLS: usize = CELLS_X * CELLS_Y; // 64

var img_buf: [PIXELS]u8 = undefined;
var code_buf: [PIXELS]u8 = undefined;
var cell_hists: [TOTAL_CELLS * lbp.UNIFORM_BINS]u32 = undefined;

fn synthesizeTexture(dst: *[PIXELS]u8, class_id: u32) void {
    var rng: u32 = 0x13572468 +% class_id *% 0x9E3779B9;
    for (0..HEIGHT) |y| {
        for (0..WIDTH) |x| {
            rng = rng *% 1664525 +% 1013904223;
            const noise: i32 = @intCast((rng >> 26) & 0x1F);
            const xi: i32 = @intCast(x);
            const yi: i32 = @intCast(y);

            const pat: i32 = switch (class_id) {
                0 => blk: {
                    // Brick / woven lattice texture
                    const mortar_h = @mod(yi, 16) < 2;
                    const offset: i32 = if ((@divFloor(yi, 16) & 1) == 1) 16 else 0;
                    const mortar_v = @mod(xi + offset, 32) < 2;
                    break :blk if (mortar_h or mortar_v) 65 else 175 + ((xi * 3 + yi * 5) & 31);
                },
                1 => blk: {
                    // Diagonal herringbone / ridged woodgrain
                    const d: i32 = @intCast(@abs(@mod(xi + yi * 2, 24) - 12));
                    break :blk 70 + d * 12 + ((xi ^ yi) & 15);
                },
                else => blk: {
                    // Multi-scale isotropic cellular / speckled texture
                    const c1 = ((xi * xi + yi * yi) >> 4) & 63;
                    const c2 = (((xi - 64) * (xi - 64) + (yi - 64) * (yi - 64)) >> 5) & 63;
                    break :blk 90 + c1 + c2;
                },
            };

            const val = @min(@max(pat + noise - 16, 0), 255);
            dst[y * WIDTH + x] = @intCast(val);
        }
    }
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var riu2_hist: [lbp.RIU2_BINS]u32 = undefined;

    for (0..3) |cls| {
        const class_id: u32 = @intCast(cls);
        synthesizeTexture(&img_buf, class_id);
        @memset(&code_buf, 0);

        lbp.computeLbpCodesSimd(&img_buf, &code_buf, WIDTH, HEIGHT);
        lbp.buildSpatialHistograms(&code_buf, WIDTH, HEIGHT, CELL_SIZE, &cell_hists, &riu2_hist);
        const stage_score = lbp.chiSquareCascadeScore(&cell_hists, TOTAL_CELLS, @as(f32, @floatFromInt(cls)) * 0.15);

        hasher.update(std.mem.sliceAsBytes(&cell_hists));
        hasher.update(std.mem.sliceAsBytes(&riu2_hist));
        hasher.update(std.mem.asBytes(&stage_score));
    }

    return hasher.final();
}
