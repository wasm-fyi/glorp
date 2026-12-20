/// AdvanceMAME EPX / Scale2x edge-preserving 2x pixel-art scaler.
pub fn scale2x(src: []const u32, dst: []u32, w: usize, h: usize) void {
    const out_w = w * 2;
    for (0..h) |y| {
        const y_prev = if (y == 0) 0 else y - 1;
        const y_next = if (y + 1 >= h) h - 1 else y + 1;
        for (0..w) |x| {
            const x_prev = if (x == 0) 0 else x - 1;
            const x_next = if (x + 1 >= w) w - 1 else x + 1;

            const b = src[y_prev * w + x];
            const d = src[y * w + x_prev];
            const e = src[y * w + x];
            const f = src[y * w + x_next];
            const h_px = src[y_next * w + x];

            var e0 = e;
            var e1 = e;
            var e2 = e;
            var e3 = e;

            if (b != h_px and d != f) {
                if (d == b) e0 = d;
                if (b == f) e1 = f;
                if (d == h_px) e2 = d;
                if (h_px == f) e3 = f;
            }

            const ox = x * 2;
            const oy = y * 2;
            dst[oy * out_w + ox] = e0;
            dst[oy * out_w + ox + 1] = e1;
            dst[(oy + 1) * out_w + ox] = e2;
            dst[(oy + 1) * out_w + ox + 1] = e3;
        }
    }
}
