const W: usize = 48;
const H: usize = 48;
const PIXELS: usize = W * H;
const CIRCLES: usize = 8;

var tile: [PIXELS]i32 = undefined;
var tile_out: [PIXELS]i32 = undefined;
var cx: [CIRCLES]i32 = undefined;
var cy: [CIRCLES]i32 = undefined;
var cr: [CIRCLES]i32 = undefined;

fn isqrt(v: u32) i32 {
    var x = v;
    var r: u32 = 0;
    var bit: u32 = 1 << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return @intCast(r);
}

// Polynomial smooth minimum in fixed-point (scale 256), smoothing radius k = 512.
fn smin(a: i32, b: i32) i32 {
    const k: i32 = 512;
    const diff = if (a > b) a - b else b - a;
    const h = if (k > diff) k - diff else 0;
    const m = if (a < b) a else b;
    return m - @divTrunc(h * h, k * 4);
}

export fn benchmark() u32 {
    for (0..CIRCLES) |c| {
        cx[c] = @intCast((8 + ((c * 13) % 32)) * 256);
        cy[c] = @intCast((8 + ((c * 19 + 5) % 32)) * 256);
        cr[c] = @intCast((6 + (c % 5) * 2) * 256);
    }

    for (0..H) |y| {
        const py: i32 = @intCast(y * 256);
        for (0..W) |x| {
            const px: i32 = @intCast(x * 256);
            var d: i32 = 1000000;
            for (0..CIRCLES) |c| {
                const dx = (px - cx[c]) >> 4;
                const dy = (py - cy[c]) >> 4;
                const dist = isqrt(@intCast(dx * dx + dy * dy)) * 16 - cr[c];
                d = if (c == 0) dist else smin(d, dist);
            }
            tile[y * W + x] = d;
        }
    }

    @memcpy(tile_out[0..PIXELS], tile[0..PIXELS]);
    var h: u32 = 0x811c9dc5;
    for (0..PIXELS) |i| {
        h = (h *% 16777619) ^ @as(u32, @bitCast(tile_out[i]));
    }
    return h;
}
