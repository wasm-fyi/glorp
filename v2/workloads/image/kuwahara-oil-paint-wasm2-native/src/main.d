module main;

import integral;
import kuwahara;

extern(C) @nogc nothrow:

private IntegralPlanes g_sat;
private ubyte[MAX_IMG_W * MAX_IMG_H * 3] g_buf_a;
private ubyte[MAX_IMG_W * MAX_IMG_H * 3] g_buf_b;

private ulong fnv1a64_u8(ulong h, ubyte b) {
    return (h ^ cast(ulong)b) * 1099511628211UL;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private bool verify_kat() {
    // 1. Sharp step edge at x = 32 on 64x64 image:
    //    Left half (x < 32): constant (20, 40, 200) -> 0 variance
    //    Right half (x >= 32): constant (220, 180, 30) -> 0 variance
    //    Kuwahara radius=4 must preserve exact crisp step edge with zero blurring!
    enum int kw = 64;
    enum int kh = 64;
    for (int y = 0; y < kh; y++) {
        for (int x = 0; x < kw; x++) {
            int off = (y * kw + x) * 3;
            if (x < 32) {
                g_buf_a[off] = 20;
                g_buf_a[off + 1] = 40;
                g_buf_a[off + 2] = 200;
            } else {
                g_buf_a[off] = 220;
                g_buf_a[off + 1] = 180;
                g_buf_a[off + 2] = 30;
            }
        }
    }

    kuwahara_filter(&g_buf_a[0], &g_buf_b[0], &g_sat, kw, kh, 4);

    // At x = 31 (just left of step), NW/SW lie strictly inside left half (var=0), NE/SE straddle edge (var>0)
    int off_l = (32 * kw + 31) * 3;
    if (g_buf_b[off_l] != 20 || g_buf_b[off_l + 1] != 40 || g_buf_b[off_l + 2] != 200) {
        return false;
    }
    // At x = 32 (just right of step), NE/SE lie strictly inside right half (var=0), NW/SW straddle edge (var>0)
    int off_r = (32 * kw + 32) * 3;
    if (g_buf_b[off_r] != 220 || g_buf_b[off_r + 1] != 180 || g_buf_b[off_r + 2] != 30) {
        return false;
    }
    return true;
}

private void synthesize_painterly_scene(int w, int h, uint round) {
    ulong rng = 0x517CC1B727220A95UL ^ (cast(ulong)round * 0x9E3779B97F4A7C15UL);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int noise = cast(int)(splitmix64(&rng) & 31) - 16;
            int dx1 = x - (30 + cast(int)(round * 5));
            int dy1 = y - 34;
            int dx2 = x - 64;
            int dy2 = y - (58 - cast(int)(round * 3));

            int r, g, b;
            if (dx1 * dx1 + dy1 * dy1 < 420) {
                r = 215 + (x / 4) + noise;
                g = 90 + (y / 3) + noise;
                b = 55 + noise;
            } else if (dx2 * dx2 + dy2 * dy2 < 625) {
                r = 45 + noise;
                g = 155 + ((x ^ y) & 15) + noise;
                b = 205 + noise;
            } else if (((x + y + cast(int)round * 7) / 16) % 2 == 0) {
                r = 165 + (y / 2) + noise;
                g = 185 + noise;
                b = 110 + (x / 3) + noise;
            } else {
                r = 35 + (x / 2) + noise;
                g = 50 + (y / 2) + noise;
                b = 85 + noise;
            }

            if (r < 0) r = 0; if (r > 255) r = 255;
            if (g < 0) g = 0; if (g > 255) g = 255;
            if (b < 0) b = 0; if (b > 255) b = 255;

            int off = (y * w + x) * 3;
            g_buf_a[off] = cast(ubyte)r;
            g_buf_a[off + 1] = cast(ubyte)g;
            g_buf_a[off + 2] = cast(ubyte)b;
        }
    }
}

ulong benchmark() {
    if (!verify_kat()) {
        return 0xDEAD0001UL;
    }

    immutable int[4] radii = [2, 3, 4, 5];
    ulong hash = 14695981039346656037UL;

    for (uint round = 0; round < 6; round++) {
        int rad = radii[round & 3];
        synthesize_painterly_scene(MAX_IMG_W, MAX_IMG_H, round);
        // Two-pass oil-paint smoothing (g_buf_a -> g_buf_b -> g_buf_a)
        kuwahara_filter(&g_buf_a[0], &g_buf_b[0], &g_sat, MAX_IMG_W, MAX_IMG_H, rad);
        kuwahara_filter(&g_buf_b[0], &g_buf_a[0], &g_sat, MAX_IMG_W, MAX_IMG_H, rad);

        enum int total = MAX_IMG_W * MAX_IMG_H * 3;
        for (int i = 0; i < total; i++) {
            hash = fnv1a64_u8(hash, g_buf_a[i]);
        }
    }

    return hash;
}
