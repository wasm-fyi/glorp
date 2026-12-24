const W: usize = 64;
const H: usize = 64;
const PIXELS: usize = W * H;

var img: [PIXELS]u8 = undefined;
var tmp: [PIXELS]u8 = undefined;
var out_img: [PIXELS]u8 = undefined;

export fn benchmark() u32 {
    // Generate synthetic 64x64 8-bit image with stripes and checkerboard texture.
    for (0..H) |y| {
        for (0..W) |x| {
            const v: u32 = ((x * 5 + y * 3) ^ ((x >> 2) * 37) ^ ((y >> 2) * 59)) & 255;
            img[y * W + x] = @intCast(v);
        }
    }

    // 4 separable 5-tap sliding-window box blur passes (radius = 2).
    for (0..4) |_| {
        // Horizontal pass: img -> tmp
        for (0..H) |y| {
            const row = y * W;
            var sum: u32 = @as(u32, img[row]) * 3 + img[row + 1] + img[row + 2];
            for (0..W) |x| {
                tmp[row + x] = @intCast(sum / 5);
                const rem_x: usize = if (x >= 2) x - 2 else 0;
                const add_x: usize = if (x + 3 < W) x + 3 else W - 1;
                sum = sum + img[row + add_x] - img[row + rem_x];
            }
        }

        // Vertical pass: tmp -> out_img
        for (0..W) |x| {
            var sum: u32 = @as(u32, tmp[x]) * 3 + tmp[W + x] + tmp[2 * W + x];
            for (0..H) |y| {
                out_img[y * W + x] = @intCast(sum / 5);
                const rem_y: usize = if (y >= 2) y - 2 else 0;
                const add_y: usize = if (y + 3 < H) y + 3 else H - 1;
                sum = sum + tmp[add_y * W + x] - tmp[rem_y * W + x];
            }
        }

        @memcpy(img[0..PIXELS], out_img[0..PIXELS]);
    }

    var h: u32 = 0x811c9dc5;
    for (0..PIXELS) |i| {
        h = (h *% 16777619) ^ img[i];
    }
    return h;
}
