module main;

import fb;
import raster;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

Framebuffer g_fb;

fn bool verify_golden_lines(ulong* checksum) {
    g_fb.init_luts();
    g_fb.clear(0xFF101218);

    // 1. Bresenham 45-degree and axis-aligned pixel counts
    uint c_horiz = raster::draw_bresenham(&g_fb, 10, 10, 50, 10, 0xFFFFFFFF);
    uint c_diag = raster::draw_bresenham(&g_fb, 10, 20, 40, 50, 0xFF00FF00);
    uint c_oob = raster::draw_bresenham(&g_fb, -20, -20, -5, -1, 0xFFFF0000);
    if (c_horiz != 41 || c_diag != 31 || c_oob != 0) return false;

    // 2. Wu line coverage conservation check (x0=10.25, y0=60.5 -> x1=70.75, y1=82.25)
    ulong wu_cov = raster::draw_xiaolin_wu(&g_fb, 10.25, 60.5, 70.75, 82.25, 0xFFE0B040);
    if (wu_cov == 0) return false;

    // 3. Steep octant reverse direction check
    ulong wu_steep = raster::draw_xiaolin_wu(&g_fb, 140.7, 170.3, 120.2, 20.8, 0xFF40C0FF);
    if (wu_steep == 0) return false;

    *checksum = fnv1a64_u64(*checksum, (ulong)c_horiz + (ulong)c_diag);
    *checksum = fnv1a64_u64(*checksum, wu_cov ^ wu_steep);
    return true;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;
    if (!verify_golden_lines(&checksum)) {
        return 0xDEAD0001;
    }

    g_fb.init_luts();
    ulong rng = 0x123456789ABCDEF0;

    for (uint frame = 0; frame < 6; frame++) {
        g_fb.clear(0xFF0C0E14);

        // Starburst of 48 sub-pixel Xiaolin Wu rays around center
        double cx = 96.0 + (double)(frame & 1) * 0.375;
        double cy = 96.0 + (double)(frame & 2) * 0.125;
        for (uint i = 0; i < 48; i++) {
            // Rational angle approximation via unit circle points (no sin/cos needed)
            int k = (int)i;
            double dx = (double)((k % 12) - 6) * 14.25 + 3.1;
            double dy = (double)(((k * 5) % 13) - 6) * 14.25 - 2.3;
            if (dx == 0.0 && dy == 0.0) dx = 75.5;
            uint r = (uint)(80 + ((i * 37 + frame * 29) & 0x7F));
            uint g = (uint)(90 + ((i * 53 + frame * 17) & 0x7F));
            uint b = (uint)(110 + ((i * 71 + frame * 41) & 0x7F));
            uint col = r | (g << 8) | (b << 16) | (0xFFu << 24);
            ulong cov = raster::draw_xiaolin_wu(&g_fb, cx, cy, cx + dx, cy + dy, col);
            checksum = fnv1a64_u64(checksum, cov);
        }

        // Crisp Bresenham grid & procedural wireframe chords
        for (int g = 16; g < (int)fb::FB_W; g += 32) {
            uint cnt = raster::draw_bresenham(&g_fb, g, 4, g, (int)fb::FB_H - 5, 0xFF304050);
            cnt += raster::draw_bresenham(&g_fb, 4, g, (int)fb::FB_W - 5, g, 0xFF304050);
            checksum = fnv1a64_u64(checksum, (ulong)cnt);
        }

        for (uint s = 0; s < 40; s++) {
            double x0 = (double)((int)(splitmix64(&rng) % 240) - 24) + (double)(splitmix64(&rng) & 15) / 16.0;
            double y0 = (double)((int)(splitmix64(&rng) % 240) - 24) + (double)(splitmix64(&rng) & 15) / 16.0;
            double x1 = (double)((int)(splitmix64(&rng) % 240) - 24) + (double)(splitmix64(&rng) & 15) / 16.0;
            double y1 = (double)((int)(splitmix64(&rng) % 240) - 24) + (double)(splitmix64(&rng) & 15) / 16.0;
            uint col = (uint)(splitmix64(&rng) | 0xFF000000);
            if ((s & 1) == 0) {
                ulong cov = raster::draw_xiaolin_wu(&g_fb, x0, y0, x1, y1, col);
                checksum = fnv1a64_u64(checksum, cov);
            } else {
                uint cnt = raster::draw_bresenham(&g_fb, (int)x0, (int)y0, (int)x1, (int)y1, col);
                checksum = fnv1a64_u64(checksum, (ulong)cnt);
            }
        }

        // Fold entire RGBA framebuffer into checksum
        for (uint p = 0; p < fb::FB_PIXELS; p += 4) {
            ulong w = ((ulong)g_fb.rgba[p] << 32) ^ (ulong)g_fb.rgba[p + 1] ^
                      ((ulong)g_fb.rgba[p + 2] << 16) ^ (ulong)g_fb.rgba[p + 3];
            checksum = fnv1a64_u64(checksum, w);
        }
    }

    return checksum;
}
