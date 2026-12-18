const std = @import("std");
const types = @import("png_types.zig");
const codec = @import("png_codec.zig");

const IMG_W: u32 = 64;
const IMG_H: u32 = 64;

var g_ws: codec.Workspace = undefined;
var g_src_pixels: [IMG_W * IMG_H * 4]u8 = undefined;
var g_png_buf: [65536]u8 = undefined;
var g_decoded_rgba: [IMG_W * IMG_H * 4]u8 = undefined;

fn hashStatsAndPixels(h: *std.hash.Fnv1a_64, stats: codec.DecodeStats, rgba: []const u8) void {
    h.update(std.mem.asBytes(&stats.width));
    h.update(std.mem.asBytes(&stats.height));
    h.update(std.mem.asBytes(&stats.idat_chunks));
    for (stats.filter_counts) |fc| h.update(std.mem.asBytes(&fc));
    h.update(rgba);
}

export fn benchmark() u64 {
    var h = std.hash.Fnv1a_64.init();

    // Case 1: 64x64 RGBA8 (multi-IDAT, adaptive Sub/Up/Avg/Paeth filters)
    {
        for (0..IMG_H) |y| {
            for (0..IMG_W) |x| {
                const off = (y * IMG_W + x) * 4;
                g_src_pixels[off + 0] = @intCast((x * 4 + y * 2) & 0xFF);
                g_src_pixels[off + 1] = @intCast((y * 4 + (x ^ y)) & 0xFF);
                g_src_pixels[off + 2] = @intCast(((x * x + y * y) >> 4) & 0xFF);
                g_src_pixels[off + 3] = @intCast(180 + ((x + y) & 0x3F));
            }
        }
        const png_len = codec.encodePng(&g_ws, g_src_pixels[0 .. IMG_W * IMG_H * 4], IMG_W, IMG_H, 8, .rgba, .none, null, null, &g_png_buf) catch return 1;
        const stats = codec.decodePngToRgba8(&g_ws, g_png_buf[0..png_len], &g_decoded_rgba) catch return 2;
        if (!std.mem.eql(u8, g_src_pixels[0 .. IMG_W * IMG_H * 4], g_decoded_rgba[0 .. IMG_W * IMG_H * 4])) return 3;
        hashStatsAndPixels(&h, stats, g_decoded_rgba[0 .. IMG_W * IMG_H * 4]);
    }

    // Case 2: 64x64 RGB8 Adam7 interlaced
    {
        for (0..IMG_H) |y| {
            for (0..IMG_W) |x| {
                const off = (y * IMG_W + x) * 3;
                g_src_pixels[off + 0] = @intCast((x * 3 + 17) & 0xFF);
                g_src_pixels[off + 1] = @intCast((y * 5 + 31) & 0xFF);
                g_src_pixels[off + 2] = @intCast(((x + y) * 2) & 0xFF);
            }
        }
        const png_len = codec.encodePng(&g_ws, g_src_pixels[0 .. IMG_W * IMG_H * 3], IMG_W, IMG_H, 8, .rgb, .adam7, null, null, &g_png_buf) catch return 4;
        const stats = codec.decodePngToRgba8(&g_ws, g_png_buf[0..png_len], &g_decoded_rgba) catch return 5;
        hashStatsAndPixels(&h, stats, g_decoded_rgba[0 .. IMG_W * IMG_H * 4]);
    }

    // Case 3: 64x64 Indexed 8-bit with PLTE + tRNS transparency
    {
        var pal: [256 * 3]u8 = undefined;
        var trns: [64]u8 = undefined;
        for (0..256) |i| {
            pal[i * 3 + 0] = @intCast((i * 5) & 0xFF);
            pal[i * 3 + 1] = @intCast((i * 11 + 40) & 0xFF);
            pal[i * 3 + 2] = @intCast((255 - i) & 0xFF);
        }
        for (0..64) |i| trns[i] = @intCast(i * 4);
        for (0..IMG_H) |y| {
            for (0..IMG_W) |x| {
                g_src_pixels[y * IMG_W + x] = @intCast(((x ^ y) + (y * 3)) & 0xFF);
            }
        }
        const png_len = codec.encodePng(&g_ws, g_src_pixels[0 .. IMG_W * IMG_H], IMG_W, IMG_H, 8, .indexed, .none, &pal, &trns, &g_png_buf) catch return 6;
        const stats = codec.decodePngToRgba8(&g_ws, g_png_buf[0..png_len], &g_decoded_rgba) catch return 7;
        hashStatsAndPixels(&h, stats, g_decoded_rgba[0 .. IMG_W * IMG_H * 4]);
    }

    // Case 4: 64x64 Grayscale + Alpha 8-bit
    {
        for (0..IMG_H) |y| {
            for (0..IMG_W) |x| {
                const off = (y * IMG_W + x) * 2;
                g_src_pixels[off + 0] = @intCast(((x * 7) ^ (y * 13)) & 0xFF);
                g_src_pixels[off + 1] = @intCast(128 + ((x + y) & 0x7F));
            }
        }
        const png_len = codec.encodePng(&g_ws, g_src_pixels[0 .. IMG_W * IMG_H * 2], IMG_W, IMG_H, 8, .grayscale_alpha, .none, null, null, &g_png_buf) catch return 8;
        const stats = codec.decodePngToRgba8(&g_ws, g_png_buf[0..png_len], &g_decoded_rgba) catch return 9;
        hashStatsAndPixels(&h, stats, g_decoded_rgba[0 .. IMG_W * IMG_H * 4]);
    }

    return h.final();
}
