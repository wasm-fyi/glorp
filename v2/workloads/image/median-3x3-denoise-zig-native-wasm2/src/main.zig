const W: usize = 48;
const H: usize = 48;
const PIXELS: usize = W * H;

var img: [PIXELS]u8 = undefined;
var out_img: [PIXELS]u8 = undefined;

fn sortPair(a: *u8, b: *u8) void {
    if (a.* > b.*) {
        const t = a.*;
        a.* = b.*;
        b.* = t;
    }
}

// Optimal 9-element median sorting network (returns element at index 4).
fn median9(w: *[9]u8) u8 {
    sortPair(&w[1], &w[2]);
    sortPair(&w[4], &w[5]);
    sortPair(&w[7], &w[8]);
    sortPair(&w[0], &w[1]);
    sortPair(&w[3], &w[4]);
    sortPair(&w[6], &w[7]);
    sortPair(&w[1], &w[2]);
    sortPair(&w[4], &w[5]);
    sortPair(&w[7], &w[8]);
    sortPair(&w[0], &w[3]);
    sortPair(&w[5], &w[8]);
    sortPair(&w[4], &w[7]);
    sortPair(&w[3], &w[6]);
    sortPair(&w[1], &w[4]);
    sortPair(&w[2], &w[5]);
    sortPair(&w[4], &w[7]);
    sortPair(&w[4], &w[2]);
    sortPair(&w[6], &w[4]);
    sortPair(&w[4], &w[2]);
    return w[4];
}

export fn benchmark() u32 {
    var rng: u32 = 0x61728394;
    // Generate smooth 48x48 gradient corrupted with deterministic salt-and-pepper noise.
    for (0..H) |y| {
        for (0..W) |x| {
            rng = rng *% 1664525 +% 1013904223;
            const r = rng >> 24;
            const base: u8 = @intCast(((x * 3 + y * 2) & 255));
            const px: u8 = if (r < 20) 0 else if (r > 235) 255 else base;
            img[y * W + x] = px;
        }
    }

    // 2 passes of 3x3 median denoising.
    for (0..2) |_| {
        @memcpy(out_img[0..PIXELS], img[0..PIXELS]);
        for (1..H - 1) |y| {
            const row = y * W;
            for (1..W - 1) |x| {
                const idx = row + x;
                var win = [9]u8{
                    img[idx - W - 1], img[idx - W], img[idx - W + 1],
                    img[idx - 1],     img[idx],     img[idx + 1],
                    img[idx + W - 1], img[idx + W], img[idx + W + 1],
                };
                out_img[idx] = median9(&win);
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
