const std = @import("std");
const comp = @import("compositor.zig");

const WIDTH: usize = 320;
const HEIGHT: usize = 180;
const FRAMES: usize = 8;

var g_base_line: [WIDTH]u32 = undefined;
var g_overlay_line: [WIDTH]u32 = undefined;

fn verifyBlendAlgebra() bool {
    const dst = comp.premultiply(120, 180, 60, 200);
    const opaque_dst = comp.premultiply(120, 180, 60, 255);
    const opaque_src = comp.premultiply(40, 90, 220, 255);
    const trans_src = comp.premultiply(40, 90, 220, 0);
    const white = comp.premultiply(255, 255, 255, 255);
    const black_trans = comp.premultiply(0, 0, 0, 0);

    if (comp.blendPixel(dst, opaque_src, .src_over, 255) != opaque_src) return false;
    if (comp.blendPixel(dst, trans_src, .src_over, 255) != dst) return false;
    if (comp.blendPixel(dst, black_trans, .screen, 255) != dst) return false;
    if (comp.blendPixel(dst, black_trans, .multiply, 255) != dst) return false;
    if (comp.blendPixel(opaque_dst, white, .multiply, 255) != opaque_dst) return false;
    if (comp.div255(255 * 255) != 255 or comp.div255(0) != 0) return false;
    return true;
}

fn synthBaseScanline(y: usize, frame: usize) void {
    const yf: u32 = @intCast((y * 255) / HEIGHT);
    const f_off: u32 = @intCast(frame * 11);
    for (0..WIDTH) |x| {
        const xf: u32 = @intCast((x * 255) / WIDTH);
        const r: u8 = @intCast((30 + ((xf + f_off) & 0xFF) / 2) & 0xFF);
        const g: u8 = @intCast((60 + (yf * 2) / 3) & 0xFF);
        const b: u8 = @intCast((190 - yf / 2 + ((xf ^ yf) & 0x1F)) & 0xFF);
        g_base_line[x] = comp.premultiply(r, g, b, 255);
    }
}

fn synthVignetteScanline(y: usize) void {
    const dy: i32 = @as(i32, @intCast(y)) - @as(i32, @intCast(HEIGHT / 2));
    for (0..WIDTH) |x| {
        const dx: i32 = @as(i32, @intCast(x)) - @as(i32, @intCast(WIDTH / 2));
        const r2: u32 = @intCast(dx * dx + dy * dy);
        const max_r2: u32 = @intCast((WIDTH / 2) * (WIDTH / 2) + (HEIGHT / 2) * (HEIGHT / 2));
        const falloff = 255 - @min(210, (r2 * 210) / max_r2);
        const v: u8 = @intCast(falloff);
        g_overlay_line[x] = comp.premultiply(v, v, v, 255);
    }
}

fn synthBloomScanline(y: usize, frame: usize) void {
    const cy: i32 = @as(i32, @intCast(HEIGHT / 3)) + @as(i32, @intCast(frame * 4));
    const cx: i32 = @as(i32, @intCast(WIDTH / 4)) + @as(i32, @intCast(frame * 18));
    const dy = @as(i32, @intCast(y)) - cy;
    for (0..WIDTH) |x| {
        const dx = @as(i32, @intCast(x)) - cx;
        const d2: u32 = @intCast(dx * dx + dy * dy);
        const glow = if (d2 < 3600) ((3600 - d2) * 200) / 3600 else 0;
        const r: u8 = @intCast(glow);
        const g: u8 = @intCast((glow * 4) / 5);
        const b: u8 = @intCast(glow / 2);
        g_overlay_line[x] = comp.premultiply(r, g, b, @intCast(@min(255, glow + 30)));
    }
}

fn synthLowerThirdScanline(y: usize, frame: usize) void {
    const bar_top = HEIGHT - 44;
    const bar_bot = HEIGHT - 10;
    const prog_x = 30 + ((frame * 34) % (WIDTH - 60));

    for (0..WIDTH) |x| {
        if (y >= bar_top and y < bar_bot and x >= 16 and x < WIDTH - 16) {
            // Soft vertical anti-aliased edge
            var alpha: u8 = 212;
            if (y == bar_top or y + 1 == bar_bot) alpha = 96;
            if (x < prog_x and y >= bar_bot - 6) {
                g_overlay_line[x] = comp.premultiply(245, 165, 35, 240);
            } else {
                const stripe: u8 = if (((x + y) & 7) == 0) 36 else 22;
                g_overlay_line[x] = comp.premultiply(stripe, stripe + 12, stripe + 34, alpha);
            }
        } else {
            g_overlay_line[x] = 0;
        }
    }
}

export fn benchmark() u64 {
    if (!verifyBlendAlgebra()) return 0xDEAD0001;

    var digest = std.hash.Fnv1a_64.init();

    for (0..FRAMES) |frame| {
        for (0..HEIGHT) |y| {
            synthBaseScanline(y, frame);

            // Layer 1: Multiply vignette (80% opacity)
            synthVignetteScanline(y);
            comp.compositeScanline(&g_base_line, &g_overlay_line, .multiply, 204);

            // Layer 2: Screen lens bloom (65% opacity)
            synthBloomScanline(y, frame);
            comp.compositeScanline(&g_base_line, &g_overlay_line, .screen, 166);

            // Layer 3: SrcOver lower-third broadcast graphics
            if (y >= HEIGHT - 44 and y < HEIGHT - 10) {
                synthLowerThirdScanline(y, frame);
                comp.compositeScanline(&g_base_line, &g_overlay_line, .src_over, 255);
            }

            digest.update(std.mem.sliceAsBytes(&g_base_line));
        }
    }

    return digest.final();
}
