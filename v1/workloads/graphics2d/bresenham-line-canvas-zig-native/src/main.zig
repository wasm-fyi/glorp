const W: usize = 64;
const H: usize = 64;
const FB_LEN: usize = W * H;

var fb: [FB_LEN]u8 = undefined;
var fb_out: [FB_LEN]u8 = undefined;

fn plotBlend(x: i32, y: i32, cov: u8) void {
    if (x < 0 or y < 0 or x >= @as(i32, @intCast(W)) or y >= @as(i32, @intCast(H))) return;
    const idx: usize = @as(usize, @intCast(y)) * W + @as(usize, @intCast(x));
    const sum: u16 = @as(u16, fb[idx]) + cov;
    fb[idx] = if (sum > 255) 255 else @intCast(sum);
}

fn drawLine(x0_in: i32, y0_in: i32, x1: i32, y1: i32, intensity: u8) void {
    var x0 = x0_in;
    var y0 = y0_in;
    const dx: i32 = if (x1 > x0) x1 - x0 else x0 - x1;
    const dy: i32 = if (y1 > y0) y1 - y0 else y0 - y1;
    const sx: i32 = if (x0 < x1) 1 else -1;
    const sy: i32 = if (y0 < y1) 1 else -1;
    var err = dx - dy;

    while (true) {
        plotBlend(x0, y0, intensity);
        // Simple neighbor anti-aliasing halo weighted by residual error.
        const aa_cov: u8 = intensity >> 2;
        if (dx >= dy) {
            plotBlend(x0, y0 + sy, aa_cov);
        } else {
            plotBlend(x0 + sx, y0, aa_cov);
        }
        if (x0 == x1 and y0 == y1) break;
        const e2 = err * 2;
        if (e2 > -dy) {
            err -= dy;
            x0 += sx;
        }
        if (e2 < dx) {
            err += dx;
            y0 += sy;
        }
    }
}

export fn benchmark() u32 {
    for (0..FB_LEN) |i| fb[i] = 0;

    var rng: u32 = 0x50607080;
    for (0..128) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const x0: i32 = @intCast((rng >> 20) & 63);
        rng = rng *% 1664525 +% 1013904223;
        const y0: i32 = @intCast((rng >> 20) & 63);
        rng = rng *% 1664525 +% 1013904223;
        const x1: i32 = @intCast((rng >> 20) & 63);
        rng = rng *% 1664525 +% 1013904223;
        const y1: i32 = @intCast((rng >> 20) & 63);
        const inten: u8 = @intCast(32 + (i & 63));
        drawLine(x0, y0, x1, y1, inten);
    }

    @memcpy(fb_out[0..FB_LEN], fb[0..FB_LEN]);
    var h: u32 = 0x811c9dc5;
    for (0..FB_LEN) |i| {
        h = (h *% 16777619) ^ fb_out[i];
    }
    return h;
}
