int clamp8(int v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return v;
}

extern int benchmark() {
    char *y_plane = (char *)1024;
    char *u_plane = (char *)8192;
    char *v_plane = (char *)10240;
    char *rgb = (char *)16384;
    int w = 64;
    int h = 64;
    int cw = 32;
    int x;
    int y;
    int frame;
    int acc = -2128831035;

    for (frame = 0; frame < 4; frame++) {
        for (y = 0; y < h; y++) {
            for (x = 0; x < w; x++) {
                y_plane[y * w + x] = (char)(16 + ((x * 3 + y * 5 + frame * 19) % 219));
            }
        }
        for (y = 0; y < 32; y++) {
            for (x = 0; x < cw; x++) {
                u_plane[y * cw + x] = (char)(64 + ((x * 7 + y * 3 + frame * 11) & 127));
                v_plane[y * cw + x] = (char)(64 + ((x * 5 + y * 9 + frame * 13) & 127));
            }
        }

        for (y = 0; y < h; y++) {
            int cy = (y >> 1) * cw;
            for (x = 0; x < w; x++) {
                int yv = (y_plane[y * w + x] & 255) - 16;
                int uv = (u_plane[cy + (x >> 1)] & 255) - 128;
                int vv = (v_plane[cy + (x >> 1)] & 255) - 128;
                int c = 298 * yv;
                int r = clamp8((c + 409 * vv + 128) >> 8);
                int g = clamp8((c - 100 * uv - 208 * vv + 128) >> 8);
                int b = clamp8((c + 516 * uv + 128) >> 8);
                int dst = (y * w + x) * 3;
                rgb[dst] = (char)r;
                rgb[dst + 1] = (char)g;
                rgb[dst + 2] = (char)b;
            }
        }

        for (x = 0; x < w * h * 3; x += 12) {
            int p = ((rgb[x] & 255) << 16) | ((rgb[x + 1] & 255) << 8) | (rgb[x + 2] & 255);
            acc = (acc ^ p) * 16777619;
        }
    }
    return acc;
}
