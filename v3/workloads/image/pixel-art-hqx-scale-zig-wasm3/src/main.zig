const std = @import("std");
const yuv = @import("yuv.zig");
const scale2x = @import("scale2x.zig");
const hq2x = @import("hq2x.zig");

const W: usize = 96;
const H: usize = 96;
const OUT_W: usize = W * 2;
const OUT_H: usize = H * 2;

var g_src: [W * H]u32 = undefined;
var g_yuv: [W * H]yuv.Yuv = undefined;
var g_scale2x_out: [OUT_W * OUT_H]u32 = undefined;
var g_hq2x_out: [OUT_W * OUT_H]u32 = undefined;

fn packRgba(r: u8, g: u8, b: u8, a: u8) u32 {
    return @as(u32, r) | (@as(u32, g) << 8) | (@as(u32, b) << 16) | (@as(u32, a) << 24);
}

fn generatePixelArtScene() void {
    for (0..H) |y| {
        for (0..W) |x| {
            const xi: i32 = @intCast(x);
            const yi: i32 = @intCast(y);

            // Sky-to-indigo dithered backdrop
            var c = packRgba(
                @intCast(24 + ((y * 70) / H)),
                @intCast(32 + ((y * 90) / H)),
                @intCast(78 + ((y * 110) / H)),
                255,
            );

            // Crisp diagonal pixel-art lines & diamond sprite
            const dx = if (xi >= 48) xi - 48 else 48 - xi;
            const dy = if (yi >= 48) yi - 48 else 48 - yi;
            if (dx + dy <= 28) {
                if (dx + dy >= 25) {
                    c = packRgba(24, 18, 30, 255); // dark outline
                } else if (xi < 48 and yi < 48) {
                    c = packRgba(240, 198, 64, 255); // gold highlight
                } else {
                    c = packRgba(212, 92, 48, 255); // warm amber shadow
                }
            }

            // Diagonal stairs in top-left and bottom-right corners
            if (x < 32 and y < 32) {
                if (x == y or x + 1 == y) {
                    c = packRgba(235, 245, 255, 255);
                } else if ((x ^ y) & 4 != 0) {
                    c = packRgba(44, 148, 122, 255);
                }
            }

            // Shaded pixel sphere in bottom-left
            const sx = xi - 22;
            const sy = yi - 72;
            const r2 = sx * sx + sy * sy;
            if (r2 <= 180) {
                if (r2 >= 145) {
                    c = packRgba(16, 20, 28, 255);
                } else if (sx + sy < -6) {
                    c = packRgba(130, 224, 255, 255);
                } else {
                    c = packRgba(48, 112, 205, 255);
                }
            }

            g_src[y * W + x] = c;
        }
    }
}

export fn benchmark() u64 {
    generatePixelArtScene();
    scale2x.scale2x(&g_src, &g_scale2x_out, W, H);
    hq2x.hq2x(&g_src, &g_yuv, &g_hq2x_out, W, H);

    var h = std.hash.Fnv1a_64.init();
    h.update(std.mem.sliceAsBytes(&g_scale2x_out));
    h.update(std.mem.sliceAsBytes(&g_hq2x_out));
    return h.final();
}
